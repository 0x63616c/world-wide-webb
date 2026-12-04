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
- Jobs reach the internet (GitHub, the Nix caches, Apple), not the network around
  the MacBook. A `pf` anchor, `com.apple/400.homelab-hostrunner`, refuses the
  runner user's TCP and UDP to 10/8, 172.16/12, 192.168/16, 100.64/10 (the
  tailnet), 169.254/16, fc00::/7 (with Tailscale's IPv6) and fe80::/10, and its
  TCP to any localhost service another account owns, such as the `coding`
  account's dev servers or the host's own LAN and tailnet addresses. Its own dev
  stack on localhost keeps working; that pass keeps no pf state, so a busy job
  never fills the state table the whole host shares. DNS (port 53) stays open
  only to the resolvers `homelab.hostRunners.resolvers` declares (the router and
  Tailscale's MagicDNS), for tools that query one directly; lookups through the
  system resolver come from `mDNSResponder`, not the runner user. Every rule
  matches only that user's sockets, so the rest of the host is untouched.
  `org.nixos.homelab-hostrunner-egress` loads the anchor under the stock
  `/etc/pf.conf`'s `com.apple/*` anchor point at boot, on each change and every
  minute after, and holds its own pf enable reference, so a flushed anchor or a
  disabled pf is put back within a minute. If no main ruleset is loaded yet
  (`com.apple.pfctl` loads `/etc/pf.conf` at boot, maybe after it), it loads
  `/etc/pf.conf` itself; a ruleset someone else loaded is never replaced. A
  runner starts only after the rules are in force, and waits (logging why) until
  they are; failures go to the system log under `homelab-hostrunner-egress`.
  Check the rules as root with `pfctl -a com.apple/400.homelab-hostrunner -s rules`
  and `pfctl -s info`. The MacBook's Tailscale ACL still applies to everything
  else on it. Known gaps:
  - ICMP and localhost UDP are not filtered: pf can't tell whose socket an ICMP
    packet belongs to, or a UDP reply from a request.
  - The LAN hands out only a ULA IPv6 prefix today (inside fc00::/7). If the
    router starts handing out a global IPv6 prefix, the LAN's hosts become
    reachable over it: the repository declares no such prefix to block.
  - Jobs still reach the LAN and the tailnet through the Nix daemon, by design.
    Builds and fetches a job asks for run as root or `_nixbld*`, not the runner
    user, and can use substituters and fixed-output fetches on private addresses.
- The runners are persistent and share the user, so a job's files stay for the
  next one (vov relies on this for warm build caches), and a job can read the
  runners' credentials and change what later jobs, including `main`'s, start
  from. vov is private and only its collaborators' pull requests run; anything
  that would need a stronger boundary belongs in a Tart guest instead. vov's
  signed TestFlight builds run on the [release runner](release-runner.md) as
  another user, so no pull request reaches the signing key.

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
