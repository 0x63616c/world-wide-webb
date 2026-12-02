# Host runners

Two persistent GitHub Actions runners run on the MacBook itself, not in Tart
guests, for one repository: `Virtual-Outfit-Vault/vov`, label `vov-macos`. They
run vov's iOS check, which needs Xcode, the iOS Simulator and Nix on a Mac. A
Tart guest would need all three in a pinned image; the host already has them.
[modules/host-runners.nix](../modules/host-runners.nix) declares them and
`hosts/homelab-macbook.nix` configures them.

## Isolation

- Jobs run as `_hostrunner` (UID 453): hidden, no login shell, not an
  administrator (the managed-user activation check refuses one), home
  `/var/lib/_hostrunner`. It cannot read the host's age key, the Tart
  controller's App key or its keychain password, or another account's files.
- The only secrets it can read are the two halves of vov's read-only key for its
  `vov-build-inputs` bucket, which the iOS build downloads a model from. No
  signing identity, App Store Connect key, sops identity or deploy credential is
  present. The `host-runners` flake check fails if another secret becomes
  readable by this user.
- The runners are persistent, so a job's files stay for the next one (vov
  relies on this for warm build caches). vov is private and only its
  collaborators' pull requests run; anything that would need a stronger boundary
  belongs in a Tart guest instead.

## Registration

Each runner is a root launchd daemon, `org.nixos.homelab-host-runner-<name>`. It
installs the pinned runner archive from [packages/runner.nix](../packages/runner.nix)
into `/var/lib/_hostrunner/<name>` and, while the directory holds no
registration, asks `homelab-runner registration-token` for a one-hour token. That
command signs in as vov's `vov-ci` GitHub App, whose key is in
`secrets/homelab-macbook-host-runners.sops.yaml` (root, 0400), and asks only for
administration access to the one repository. The token reaches `config.sh`
through the environment, never an argument. Then the daemon starts the runner as
`_hostrunner` inside that user's launchd domain (`launchctl asuser`), which the
Simulator service needs.

Each runner has a fixed `VOV_SLOT` (1 and 2), so the two jobs use different vov
dev slots: their own Simulator devices and ports.

A change to the archive pin, the repository or the labels reinstalls the runner
and registers it again under the same name (`--replace`); the work directory and
its caches stay. The runners never update themselves (`--disableupdate`): bump
the shared pin as for the Tart guests.

## Operations

- Logs: `log show --last 1h --predicate 'senderImagePath CONTAINS "logger"' | grep homelab-host-runner`
  for the daemons; each runner's own `_diag` under its directory.
- Online check: `gh api repos/Virtual-Outfit-Vault/vov/actions/runners`.
- If GitHub removed a runner (14 days offline), delete `.runner` in its
  directory as root and kickstart its daemon; it registers again.
- To retire them, set `homelab.hostRunners.enable = false` and delete the
  registrations from the repository's runner settings.

The Tart controller keeps one macOS guest and half the host (6 CPUs, 12 GiB) so
both pools fit on the 12-core, 32 GB MacBook. The host runners' work directories
(checkouts, Rust and Xcode build output, about 10 GiB each) and vov's Nix dev
shell count against the Tart controller's 140 GiB admission reserve; watch free
space after the first weeks.
