# World Wide Webb

Native SwiftUI home control for iPad and iPhone/Duo, with a Rust backend, SQLite and OpenTofu.
The Stack clock uses 12-hour time without AM or PM. Tap it for the Los Angeles skyline and timeline.
Drag the timeline to explore today and tap Live to return. Only available forecast hours show temperatures.
Select a date for its forecast or drag across today’s temperature curve for hourly readings.

Drag from anywhere on a level to adjust it relative to its current value. Release to apply.
Tap Sonos to expand the mixer. Master volume preserves the balance of Desk, Bathroom,
Bedroom and Kitchen. TV stays separate.

Tap − or + to change the temperature by 1°F. Tap the middle of the tile for Cool, Heat, Off and fan controls.

Individual lamps opens all eight switches, scenes, white presets and color controls. The dashboard
dial adjusts active lamps. A room edit keeps switched-off lamps off unless the whole room is off.
Hold a scene to preview, or tap Read, Relax, Movie or Night to activate all eight lamps.
After All lights off, Restore turns the previously lit devices back on using their retained settings.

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
