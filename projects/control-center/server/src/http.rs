use crate::{
    AppState,
    features::{
        alarms, booth, climate, diagnostics, host, lights, mac_media, notifications, profiles,
        releases, settings, sound, tesla, wall_switches, weather,
    },
};
use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, Request, State},
    http::{StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use serde_json::{Value, json};
use subtle::ConstantTimeEq;

#[derive(Debug, thiserror::Error)]
#[error("{message}")]
pub struct ApiError {
    pub status: StatusCode,
    pub message: &'static str,
}
impl ApiError {
    pub fn bad(message: &'static str) -> Self {
        Self {
            status: StatusCode::BAD_REQUEST,
            message,
        }
    }
    pub fn not_found() -> Self {
        Self {
            status: StatusCode::NOT_FOUND,
            message: "Not found",
        }
    }
}
impl From<sqlx::Error> for ApiError {
    fn from(error: sqlx::Error) -> Self {
        // Do not log bind values, SQL or row contents.
        // SQLite's numeric extended error code distinguishes corruption, I/O and locking
        // failures without exposing SQL, bound values, paths or database contents.
        let code = error.as_database_error().and_then(|e| e.code());
        tracing::error!(
            kind = "database",
            sqlite_code = code.as_deref(),
            "database operation failed"
        );
        if error
            .as_database_error()
            .is_some_and(|e| e.is_unique_violation())
        {
            Self {
                status: StatusCode::CONFLICT,
                message: "Conflicting state",
            }
        } else {
            Self {
                status: StatusCode::SERVICE_UNAVAILABLE,
                message: "Storage unavailable",
            }
        }
    }
}
impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({"error": self.message}))).into_response()
    }
}
pub type Result<T> = std::result::Result<T, ApiError>;

pub fn router(state: AppState) -> Router {
    let api = Router::new()
        .route("/api/v1/health", get(health))
        .route(
            "/api/v1/diagnostics",
            get(diagnostics::list).post(diagnostics::submit),
        )
        .route("/api/v1/diagnostics/status", get(diagnostics::status))
        .route("/api/v1/host/status", get(host::status))
        .route("/api/v1/host/logs", get(host::sources))
        .route("/api/v1/host/logs/{source}", get(host::logs))
        .route(
            "/api/v1/diagnostics/events",
            get(diagnostics::events).post(diagnostics::submit_events),
        )
        .route("/api/v1/settings/pin/verify", post(settings::verify))
        .route(
            "/api/v1/settings/pin",
            axum::routing::patch(settings::change_pin),
        )
        .route("/api/v1/alarms", get(alarms::get).post(alarms::create))
        .route("/api/v1/alarms/action", post(alarms::action))
        .route(
            "/api/v1/alarms/{id}",
            axum::routing::patch(alarms::update).delete(alarms::remove),
        )
        .route("/api/v1/tesla", get(tesla::get))
        .route("/api/v1/tesla/history", get(tesla::history))
        .route("/api/v1/tesla/commands", post(tesla::command))
        .route("/api/v1/sound", get(sound::get).post(sound::command))
        .route("/api/v1/sound/mac-media", post(mac_media::poll))
        .route(
            "/api/v1/sound/calibration",
            post(sound::calibrate).delete(sound::clear),
        )
        .route("/api/v1/controls", get(lights::get).post(lights::command))
        .route(
            "/api/v1/switches",
            get(wall_switches::get).patch(wall_switches::update),
        )
        .route("/api/v1/climate", get(climate::get).patch(climate::command))
        .route(
            "/api/v1/releases/latest",
            get(releases::latest).post(releases::publish),
        )
        .route("/api/v1/weather/now", get(weather::current))
        .route("/api/v1/weather/hourly", get(weather::hourly))
        .route("/api/v1/weather/daily", get(weather::daily))
        .route("/api/v1/wifi/guest", get(wifi))
        .route(
            "/api/v1/settings",
            get(settings::get).patch(settings::update),
        )
        .route(
            "/api/v1/notifications",
            get(notifications::list).post(notifications::create),
        )
        .route("/api/v1/notifications/read", post(notifications::read))
        .route(
            "/api/v1/notifications/dismiss",
            post(notifications::dismiss),
        )
        .route(
            "/api/v1/notifications/dismiss-all",
            post(notifications::dismiss_all),
        )
        .route("/api/v1/notifications/stream", get(notifications::stream))
        .route("/api/v1/booth", get(booth::list))
        .route("/api/v1/booth/hide", post(booth::hide))
        .route("/api/v1/booth/{id}", axum::routing::delete(booth::remove))
        .route(
            "/api/v1/booth/{id}/filter",
            axum::routing::delete(booth::clear_filter),
        )
        .layer(DefaultBodyLimit::max(32768));
    let profile_api = Router::new()
        .route(
            "/api/v1/profiles",
            get(profiles::list).post(profiles::create),
        )
        .route(
            "/api/v1/profiles/{id}",
            axum::routing::patch(profiles::update).delete(profiles::remove),
        )
        .layer(DefaultBodyLimit::max(512 * 1024));
    let media = Router::new()
        .route("/media/sonos/{room}/artwork", get(sound::artwork))
        .route("/media/booth-photo", post(booth::upload))
        .route("/media/booth-photos/{*path}", get(booth::download))
        .layer(DefaultBodyLimit::max(20 * 1024 * 1024));
    Router::new()
        .merge(
            api.merge(profile_api)
                .merge(media)
                .route_layer(middleware::from_fn_with_state(
                    state.clone(),
                    restrict_release,
                )),
        )
        .route("/up", get(|| async { StatusCode::NO_CONTENT }))
        .route("/healthz", get(health))
        .with_state(state)
}
async fn restrict_release(State(state): State<AppState>, request: Request, next: Next) -> Response {
    let supplied = request
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .unwrap_or("");
    // Native installations cannot publish release metadata. The automation
    // token is provisioned separately and never distributed to clients.
    let publishing = request.method() == axum::http::Method::POST
        && request.uri().path() == "/api/v1/releases/latest";
    if publishing {
        let expected = state.config.release_token.as_deref().unwrap_or("");
        if expected.len() < 32 || !bool::from(supplied.as_bytes().ct_eq(expected.as_bytes())) {
            return (
                StatusCode::UNAUTHORIZED,
                Json(json!({"error":"Unauthorized"})),
            )
                .into_response();
        }
    }
    let mut response = next.run(request).await;
    response
        .headers_mut()
        .insert(header::CACHE_CONTROL, "no-store".parse().unwrap());
    response
}
async fn health(State(state): State<AppState>) -> Result<Json<Value>> {
    sqlx::query("SELECT value FROM notification_revision WHERE id=1")
        .execute(&state.db)
        .await?;
    if !crate::runtime::workers_ready(&state.workers) {
        return Err(ApiError {
            status: StatusCode::SERVICE_UNAVAILABLE,
            message: "Workers unavailable",
        });
    }
    Ok(Json(
        json!({"status":"ok","timestamp":chrono::Utc::now().timestamp_millis(),"database":"ok","cycles":{"enabled":state.config.workers_enabled}, "workers":state.workers.read().expect("worker lock").clone(), "backend":"rust", "build": option_env!("BUILD_HASH").unwrap_or("local")}),
    ))
}

async fn wifi(State(s): State<AppState>) -> Result<Json<Value>> {
    Ok(Json(
        json!({"qr":s.config.wifi_qr.as_deref().unwrap_or("")}),
    ))
}
