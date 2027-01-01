# World Wide Webb

Native SwiftUI home control for iPad and iPhone/Duo, with a Rust backend, SQLite and OpenTofu.
The dashboard opens with the 24-hour Stack clock. Tap it to switch between 12 and 24 hours.
Select a date to see its forecast or drag across today’s temperature curve for hourly readings.
Tap the room name for individual lamps or White & color to change the tone.
The master speaker slider preserves the balance of Desk, Bathroom, Bedroom and Kitchen.
TV stays separate. Room lighting edits preserve individually switched-off lamps unless
the whole room is off. Read, Relax, Movie and Night activate all eight lamps.

Start with [CODEBASE_OVERVIEW.md](CODEBASE_OVERVIEW.md) for source locations and
[the root agent instructions](../../CLAUDE.md) for workflow rules. Migration status is recorded in
[the progress tracker](docs/plans/native-rust-progress.md) and [delivery issue #941](https://github.com/0x63616c/world-wide-webb/issues/941).

Install the pinned Rust toolchain, OpenTofu, Xcode 27.2, XcodeGen and standalone Lefthook.
`bash tools/setup` fetches Rust dependencies. `bash tools/check dependencies` downloads the checksum-verified,
pinned cargo-deny binary on first use and checks advisories, licenses and sources. `bash tools/check` runs maintained-stack checks;
`bash tools/test_apple.sh` builds and tests the production iPad app.

Build the service with `cargo build --locked -p www-server`. For local experiments, use an isolated data
directory; set `WORKER_CYCLES=off` to avoid physical-device actions.
The app connects automatically over private Tailscale HTTPS. Devices must be connected to the Tailnet;
no app login or credentials are required. The server container is published on loopback only.

Deployment and backups are owned by Homelab; see
[release ownership](../homelab/docs/releases.md). User data, media and encrypted infrastructure
state live outside Git and outside container images. Preserve existing IDs, SQLite WAL data,
Photo Booth media, historical archives and independently owned home services during changes.
Git retains the removed web/Expo/TypeScript/Pulumi history.

The canvas follows the live navigation-content bounds as the window resizes. Backgrounds
extend to the display edges; controls retain directional safe-area insets. Presentation
density and grid columns follow available width, and system concentric shapes follow
the actual display corners. Layout never forces an orientation or a physical screen size.

The dashboard replaces the app grid and Settings. The panel retains existing preferences,
server profiles and media. Native alarm and notification destinations return to the dashboard.
