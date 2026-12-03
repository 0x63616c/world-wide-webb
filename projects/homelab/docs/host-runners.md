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
- Root never acts on a path that user can change. Each runner lives in
  `/private/var/lib/homelab-host-runners/<name>`, owned by root: the runner program
  (a copy of the pinned release, replaced only by root), its registration
  (`.runner`, `.credentials`, `.credentials_rsaparams`, root-owned and only
  readable by the user) and `registration`, root's record of what it was
  registered as. The user owns only `_diag` (the runner's logs) and `work`
  (checkouts and build output) inside it, which root creates once and never
  touches again. So a job cannot change the runner, and cannot make root
  register it again.
- No GitHub credential is on the host: the runners are registered by hand
  (below), so nothing here can mint a registration token.
- The only secret the user can read is vov's read-only key for its
  `vov-build-inputs` bucket, which the iOS build downloads a model from: a TOML
  file whose path the jobs get as `BUILD_INPUTS_R2_READ_CREDENTIALS_FILE`, so the
  key itself is never in a job's environment or log. No signing identity, App
  Store Connect key, sops identity or deploy credential is present. The
  `host-runners` flake check fails if another declared secret becomes readable
  by this user (owned by it or its group, or readable by any group or everyone
  through its mode alone), or if the runners' secrets file holds any key but the
  declared files.
- Jobs share the MacBook's network. Unlike the Tart guests, which reach the
  network only through Softnet, a job can reach the tailnet as far as the
  MacBook's Tailscale ACL allows (the Mac mini's services, Control Center, Home
  Assistant), the home LAN, and anything listening on the MacBook's localhost,
  such as the `coding` account's dev servers. Nothing blocks this yet. The
  recommended next step is a `pf` rule for `user _hostrunner` and a narrower
  Tailscale ACL for the MacBook, applied with someone at the machine: a wrong
  rule can cut the host off.
- The runners are persistent and share the user, so a job's files stay for the
  next one (vov relies on this for warm build caches), and a job can read the
  runners' credentials and change what later jobs, including `main`'s, start
  from. vov is private and only its collaborators' pull requests run; anything
  that would need a stronger boundary belongs in a Tart guest instead.

## Registration

The `_hostrunner` account must exist first. Comin cannot create an account (macOS
allows that only from a desktop session or with Full Disk Access), so the update that
adds it stops and prints the commands; on homelab-macbook they are:

```sh
sudo dscl . -create /Groups/_hostrunner PrimaryGroupID 453
sudo sysadminctl -addUser _hostrunner -UID 453 -GID 453 -home /var/lib/_hostrunner -shell /usr/bin/false
sudo dscl . -create /Users/_hostrunner IsHidden 1
sudo createhomedir -cu _hostrunner
```

Run them once in Terminal on the Mac's desktop, then retry the update with
`sudo launchctl kickstart -k system/org.nixos.comin` ([updates](updates.md#when-activation-fails)).

Each runner is a root launchd daemon, `org.nixos.homelab-host-runner-<name>`. It
copies the pinned runner release from [packages/runner.nix](../packages/runner.nix)
into the runner's directory when the pin changes, then starts the runner as
`_hostrunner` inside that user's launchd domain (`launchctl asuser`), which the
Simulator service needs. A runner that is not registered, or whose repository,
name or labels changed since, waits and logs that it needs registering.

Register them as root with a registration token from someone who administers
vov. A token lasts an hour and registers both. Mint one anywhere `gh` is signed
in:

```sh
gh api -X POST repos/Virtual-Outfit-Vault/vov/actions/runners/registration-token --jq .token
```

then, on the MacBook, paste it at the hidden prompt of:

```sh
sudo /run/current-system/sw/bin/homelab-host-runners-register
```

It also reads the token from stdin when that isn't a terminal. With no
arguments it registers every runner that isn't registered; naming runners
registers those again (`--replace`), for example after GitHub removed one that
was offline for 14 days. `config.sh` runs
as root in a root-only copy of the program, and only the registration it writes
is moved into the runner's directory.

The runners' directory is the real `/private/var` path, not the `/var` symlink.
actions/checkout gives git its token through an `includeIf` on the checkout's
`gitdir`, written from the work folder's path; git matches it against the real
path, so under `/var` the token is never used and the fetch fails asking for a
username. Each start points an older registration's work folder
(`workFolder` in `.runner`) at the real path, so no runner needs registering
again.

Each runner has a fixed `VOV_SLOT` (1 and 2), so the two jobs use different vov
dev slots: their own Simulator devices and ports.

A change to the release pin replaces the program and keeps the registration.
The runners never update themselves (`--disableupdate`): bump the shared pin as
for the Tart guests, within 30 days of a new release, after which GitHub stops
sending jobs to an older runner.

## Disk

A launchd daemon, `org.nixos.homelab-host-runners-prune`, runs daily and at
load as `_hostrunner` (launchd drops to that user; root runs nothing). It prunes
every runner's logs older than 14 days and vov's build-input cache
(`~/.cache/vov/build-inputs`) entries untouched for 30 days that no runner's
checkout names, under that cache's lock; while a fetch holds the lock it leaves
the cache for the next day. It never touches the checkouts or build output. The work
directories (checkouts, Rust and Xcode build output, about 10 GiB each) and vov's
Nix dev shell count against the Tart controller's 140 GiB admission reserve;
watch free space after the first weeks.

## Operations

- Logs: `log show --last 1h --predicate 'senderImagePath CONTAINS "logger"' | grep homelab-host-runner`
  for the daemons, pruning included; each runner's own `_diag` under its directory.
- Online check: `gh api repos/Virtual-Outfit-Vault/vov/actions/runners`.
- To retire them, set `homelab.hostRunners.enable = false` and delete the
  registrations from the repository's runner settings.

The Tart controller keeps one macOS guest and half the host (6 CPUs, 12 GiB) so
both pools fit on the 12-core, 32 GB MacBook.
