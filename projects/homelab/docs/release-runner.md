# Release runner

One persistent GitHub Actions runner on the MacBook itself builds
`Virtual-Outfit-Vault/vov`'s Staging app for TestFlight: label
`vov-macos-release`, user `_vovrelease`. It signs and uploads, so it holds what
the [host runners](host-runners.md) must never hold: the age key of vov's
`ios-build` sops tier (the App Store Connect API key and the iOS app's
Cloudflare Access service token). Only main's reviewed code reaches it; pull
requests never do.
[modules/release-runner.nix](../modules/release-runner.nix) declares it and
`hosts/homelab-macbook.nix` configures it.

## Only main reaches it

Three guards, each enough on its own for a pull request:

- **Its own label and user.** No host runner has `vov-macos-release`, and
  `_vovrelease` (UID 454) is not `_hostrunner`: a pull request's job on a host
  runner cannot read this user's files, keychain or secrets. The
  `release-runner` flake check fails if a host runner gets its label or slot, or
  if `_hostrunner` can read any of its secrets.
- **An organization runner group, `vov-testflight`.** The runner joins it, not
  the repository's default runners. GitHub sends the group's runners only jobs
  of `Virtual-Outfit-Vault/vov` (`visibility: selected`, no public
  repositories) whose workflow is `.github/workflows/testflight.yml` or
  `.github/workflows/ios-build.yml` on `refs/heads/main` (`restricted_to_workflows`). A workflow in a pull request
  that asks for the label stays queued. Workflow restrictions need GitHub
  Enterprise (or Team for public repositories); the organization's Enterprise
  plan is a trial until 2026-12-31, and on Team GitHub drops the restriction
  without notice, so the hook below is the guard that lasts.
- **A job-started hook** (`ACTIONS_RUNNER_HOOK_JOB_STARTED`). Before any step
  of every job, as the runner user, it fails the job unless
  `GITHUB_REPOSITORY` is `Virtual-Outfit-Vault/vov`, `GITHUB_REF` is
  `refs/heads/main`, `GITHUB_EVENT_NAME` is `push`, `schedule` or
  `workflow_dispatch`, and `GITHUB_WORKFLOW_REF` is
  `Virtual-Outfit-Vault/vov/.github/workflows/testflight.yml@refs/heads/main`
  (the Staging build on every merge to main, vov TCKT-451) or
  `Virtual-Outfit-Vault/vov/.github/workflows/ios-build.yml@refs/heads/main`
  (the production app's hand-started Build, vov TCKT-358).
  Those come from GitHub's job message, which a workflow cannot set. A push's
  `GITHUB_REF` is the branch or tag pushed, so only a push to main passes. So
  `pull_request`, `pull_request_target` (whose ref is main but whose event is
  not allowed), a push to any other branch or a tag, a dispatch of another
  branch, any other workflow on main, and either workflow called as a reusable
  workflow from another (its jobs carry the caller's `GITHUB_WORKFLOW_REF`) all
  fail at "Set up runner" with an error naming this page. The flake check runs
  the hook against each of them. The events are the runner's, not each
  workflow's: `ios-build.yml` runs only by hand because it has no other
  trigger, and giving it one is a reviewed change on main.
  This pin is what keeps the runner to its two workflows once the group's
  restriction goes with the Enterprise trial.

The group is not in code: it was made through GitHub's API on 2026-12-03, as
the `vov-admin` GitHub App that applies vov's `infra/live/shared/github` has no
organization **Self-hosted runners** permission. Once an owner grants that
permission, the group becomes a resource of that unit with an import block.
GitHub refuses a workflow restriction naming a file that isn't on the ref yet,
so until vov's `testflight.yml` lands (vov #359) the group names
`ios.yml@refs/heads/main`, which never asks for this label. **Each workflow
landing in vov has one more step**, by an owner, right after it lands: point
the group at the workflows on main, then read it back. Once `testflight.yml`
(vov #359) and `ios-build.yml` (vov TCKT-358) are both on main the group lists
both; the call replaces the list, so it always names every one (before
TCKT-358 lands, drop the `ios-build.yml` line).

```sh
gh api -X PATCH orgs/Virtual-Outfit-Vault/actions/runner-groups/4 --input - <<'EOF'
{"restricted_to_workflows": true,
 "selected_workflows": ["Virtual-Outfit-Vault/vov/.github/workflows/testflight.yml@refs/heads/main",
                        "Virtual-Outfit-Vault/vov/.github/workflows/ios-build.yml@refs/heads/main"]}
EOF
gh api orgs/Virtual-Outfit-Vault/actions/runner-groups/4 --jq '.selected_workflows'
```

## Isolation

- `_vovrelease`: hidden, no login shell, not an administrator (the managed-user
  activation check refuses one), home `/var/lib/_vovrelease`. The home holds the
  signing keychain and its password, so it is the user's own and closed to
  everyone else: the root daemon sets it to 0700, owned by `_vovrelease`, each
  time before it starts the runner, whatever made it, and the job-started hook
  fails any job while it is anything else.
- As for the host runners, root never acts on a path that user can change: the
  runner program and its registration live in
  `/private/var/lib/homelab-release-runner/<name>`, owned by root, and the user
  owns only `_diag` and `work` inside it.
- No GitHub credential is on the host: it is registered by hand (below).
- Its jobs read two files and see only their paths:
  - `SOPS_AGE_KEY_FILE`: the private key of vov's `ios-build` tier, so the
    build decrypts the App Store Connect key and the Access token from vov's
    repository. It opens no other tier: vov's `app-staging`, `app-production`,
    `access`, `tools` and `ci` tiers don't name it.
  - `BUILD_INPUTS_R2_READ_CREDENTIALS_FILE`: the read-only key for vov's
    `vov-build-inputs` bucket, as the host runners have.

  Both are in
  [secrets/homelab-macbook-release-runner.sops.yaml](../secrets/homelab-macbook-release-runner.sops.yaml),
  mode 0400 for `_vovrelease`. The flake check fails if this user can read any
  other declared secret, or if the file holds any other key.
- **Signing.** vov's build signs with Xcode's automatic signing and the App
  Store Connect API key (`-allowProvisioningUpdates`): Xcode makes a
  development certificate through the API and keeps it in the user's default
  keychain, and the export's distribution signing happens in Apple's cloud
  (`destination: upload`). A launchd job has no login keychain that unlocks
  itself, so the hook also makes the user one, `vov-release.keychain-db`, with a
  random password in `~/.vov-release-keychain-password` (0600), unlocks it
  before every job and makes it the user's default and only keychain, with no
  lock timeout. The password reaches `security` only on stdin, never in an
  argument list another account could read. After the first build added a key,
  the next job's hook lets `codesign` use it without a dialog
  (`set-key-partition-list`); until then it logs "no signing key in the
  keychain yet". If the very first signed build stops on a keychain prompt,
  re-run it: the key's partition list is set by then. `security`'s output goes
  to `/dev/null` for every command carrying the password; a keychain that won't
  unlock fails the job.
- **The keychain stays unlocked** while the Mac is up, with no timeout, so any
  `_vovrelease` process can sign without asking. That is accepted because the
  only processes of that user are this runner and its jobs, which the guards
  above keep to main's `testflight` workflow; no other account can read the
  keychain or its password, and the key in it is a development certificate
  Xcode can revoke and make again (distribution is signed in Apple's cloud).
- It has no `pf` egress anchor: unlike the host runners it runs only code that
  was reviewed onto main, the same code `main`'s deploys run. The host runners'
  anchor ([host-runners.md](host-runners.md)) also covers this user's
  localhost: it drops loopback TCP between `_hostrunner`'s sockets and any other
  account's both ways, so a pull request's job can neither reach this runner's
  dev stack nor answer its connections from a port it bound first (vov's
  `vov dev up` then reads the port as held and refuses to start).
- `VOV_SLOT=3`, so its dev stack (vov's live suite runs before each build) has
  its own ports, database and Simulator device, apart from the host runners'
  slots 1 and 2.

## Registration

The `_vovrelease` account must exist first. Comin cannot create an account, so the
update that adds it stops and prints the commands; on homelab-macbook they are:

```sh
sudo dscl . -create /Groups/_vovrelease PrimaryGroupID 454
sudo sysadminctl -addUser _vovrelease -UID 454 -GID 454 -home /var/lib/_vovrelease -shell /usr/bin/false
sudo dscl . -create /Users/_vovrelease IsHidden 1
sudo createhomedir -cu _vovrelease
```

Run them once in Terminal on the Mac's desktop, then retry the update with
`sudo launchctl kickstart -k system/org.nixos.comin` ([updates](updates.md#when-activation-fails)).

`org.nixos.homelab-release-runner` is a root launchd daemon that copies the pinned
runner release, then starts the runner as `_vovrelease` inside that user's
launchd domain (`launchctl asuser`), which the Simulator and the keychain need.
Until it is registered it waits and logs that it needs registering.

Register it as root with an organization registration token from an owner of
`Virtual-Outfit-Vault` (it lasts an hour):

```sh
gh api -X POST orgs/Virtual-Outfit-Vault/actions/runners/registration-token --jq .token
```

then, on the MacBook, paste it at the hidden prompt of:

```sh
sudo /run/current-system/sw/bin/homelab-release-runner-register
```

It registers in the `vov-testflight` group with only the `vov-macos-release`
label (`--no-default-labels`), and also reads the token from stdin. Run it again
after GitHub removed the runner for being offline 14 days. It never updates
itself; it shares the host runners' pin in [packages/runner.nix](../packages/runner.nix).

## Disk and memory

`org.nixos.homelab-release-runner-prune` prunes its logs and vov's build-input
cache daily as `_vovrelease`, with the host runners' prune script. Its work
directory (a checkout, Rust and Xcode build output) and its Simulator count
against the Tart controller's admission reserve. A build runs at most every
three hours, but it can overlap a Tart guest and both host runners' iOS checks
on the 32 GB MacBook: watch memory pressure during the first builds.

## Operations

- Logs: `log show --last 1h --predicate 'senderImagePath CONTAINS "logger"' | grep homelab-release-runner`;
  the runner's own `_diag` under its directory.
- Online check: `gh api orgs/Virtual-Outfit-Vault/actions/runner-groups/4/runners`.
- To retire it, set `homelab.releaseRunner.enable = false` and delete it from the
  organization's runner settings.
