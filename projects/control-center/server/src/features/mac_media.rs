use crate::{
    AppState,
    http::{ApiError, Result},
};
use axum::{Json, extract::State, http::StatusCode, response::IntoResponse};
use serde::{Deserialize, Serialize};
use std::{sync::Mutex, time::Duration};
use tokio::sync::oneshot;
use uuid::Uuid;

const COMMAND_TIMEOUT: Duration = Duration::from_secs(3);

#[derive(Default)]
pub struct MacMedia(Mutex<Connection>);

#[derive(Default)]
struct Connection {
    listener: Option<oneshot::Sender<PlayPause>>,
    pending: Option<(Uuid, oneshot::Sender<bool>)>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct PlayPause {
    id: String,
    expires_at: i64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Poll {
    receipt: Option<Receipt>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Receipt {
    id: String,
    posted: bool,
}

fn unavailable() -> ApiError {
    ApiError {
        status: StatusCode::FAILED_DEPENDENCY,
        message: "Mac media helper unavailable",
    }
}

impl MacMedia {
    pub async fn play_pause(&self) -> Result<()> {
        let receipt = {
            let mut connection = self.0.lock().expect("Mac media connection");
            if connection
                .pending
                .as_ref()
                .is_some_and(|(_, receipt)| !receipt.is_closed())
            {
                return Err(ApiError {
                    status: StatusCode::CONFLICT,
                    message: "Mac Play/Pause is already in progress",
                });
            }
            let listener = connection.listener.take().ok_or_else(unavailable)?;
            let id = Uuid::new_v4();
            listener
                .send(PlayPause {
                    id: id.to_string(),
                    expires_at: chrono::Utc::now().timestamp_millis()
                        + COMMAND_TIMEOUT.as_millis() as i64,
                })
                .map_err(|_| unavailable())?;
            let (sender, receiver) = oneshot::channel();
            connection.pending = Some((id, sender));
            receiver
        };
        match tokio::time::timeout(COMMAND_TIMEOUT, receipt).await {
            Ok(Ok(true)) => Ok(()),
            Ok(Ok(false)) => Err(ApiError {
                status: StatusCode::FAILED_DEPENDENCY,
                message: "Mac did not send the Play/Pause key",
            }),
            _ => Err(unavailable()),
        }
    }
}

/// The helper connects out to the same private tailnet API as the panel.
/// Each poll can acknowledge the previous press and wait for exactly one new press.
pub async fn poll(State(s): State<AppState>, Json(input): Json<Poll>) -> Result<impl IntoResponse> {
    let (listener, command) = oneshot::channel();
    {
        let mut connection = s.mac_media.0.lock().expect("Mac media connection");
        if connection
            .listener
            .as_ref()
            .is_some_and(|listener| !listener.is_closed())
        {
            return Err(ApiError {
                status: StatusCode::CONFLICT,
                message: "A Mac media helper is already connected",
            });
        }
        connection.listener = Some(listener);
        if let Some(receipt) = input.receipt
            && let Ok(id) = Uuid::parse_str(&receipt.id)
            && connection
                .pending
                .as_ref()
                .is_some_and(|(pending_id, _)| *pending_id == id)
            && let Some((_, sender)) = connection.pending.take()
        {
            let _ = sender.send(receipt.posted);
        }
    }
    match tokio::time::timeout(Duration::from_secs(20), command).await {
        Ok(Ok(press)) => Ok(Json(press).into_response()),
        _ => Ok(StatusCode::NO_CONTENT.into_response()),
    }
}
