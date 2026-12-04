{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.releaseRunner;
  program = import ../lib/actions-runner-program.nix { inherit pkgs; };
  prune = import ../lib/host-runner-prune.nix { inherit pkgs; };
  user = "_vovrelease";
  uid = 454;
  home = "/var/lib/${user}";
  # The real path, not the /var symlink, as for the host runners
  # (docs/host-runners.md#registration).
  stateDirectory = "/private/var/lib/homelab-release-runner";
  dir = "${stateDirectory}/${cfg.name}";
  owner = builtins.head (lib.splitString "/" cfg.repository);
  path = lib.concatStringsSep ":" [
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];
  label = "org.nixos.homelab-release-runner";
  labels = lib.concatStringsSep "," cfg.labels;
  # What the runner was registered as. A runner whose record differs, or that
  # has none, waits for root to register it again.
  registration = "${owner} ${cfg.runnerGroup} ${cfg.name} ${labels}";
  fileSecret = name: "release-runner-file-${name}";
  fileEnvironment = lib.mapAttrsToList (
    variable: name: "${variable}=${config.sops.secrets.${fileSecret name}.path}"
  ) cfg.secretFiles;

  # Runs as the runner user before every job: makes the user's signing keychain
  # once, with a random password only that user can read, then unlocks it and
  # makes it the user's default and only keychain, never locking on a timeout
  # or on sleep. Xcode's automatic signing keeps the development certificate it
  # makes with the App Store Connect key there, and codesign reads it unattended.
  # Every command that carries the password reads it on stdin (security -i, fed
  # by the shell's own printf), never from its arguments, which other accounts'
  # processes can list, and their output goes nowhere. security -i exits with its
  # last command's status, so each gets its own.
  keychain =
    { security }:
    pkgs.writeShellScript "homelab-release-runner-keychain" ''
      set -euo pipefail
      umask 077
      keychain="$HOME/Library/Keychains/vov-release.keychain-db"
      secret="$HOME/.vov-release-keychain-password"
      if [ ! -s "$secret" ]; then
        /usr/bin/openssl rand -hex 32 >"$secret.new"
        /bin/mv -f "$secret.new" "$secret"
      fi
      password="$(cat "$secret")"
      if [ ! -e "$keychain" ]; then
        /bin/mkdir -p "$HOME/Library/Keychains"
        if ! printf 'create-keychain -p %s %s\n' "$password" "$keychain" | ${security} -i >/dev/null 2>&1; then
          echo "::error::could not create $keychain"
          exit 1
        fi
      fi
      if ! printf 'unlock-keychain -p %s %s\n' "$password" "$keychain" | ${security} -i >/dev/null 2>&1; then
        echo "::error::could not unlock $keychain (homelab docs/release-runner.md)"
        exit 1
      fi
      ${security} set-keychain-settings "$keychain"
      ${security} list-keychains -d user -s "$keychain"
      ${security} default-keychain -d user -s "$keychain"
      # Lets codesign use the keys Xcode added without a dialog. Before the first
      # certificate exists there is no key to change, which security reports as
      # a failure.
      if ! printf 'set-key-partition-list -S apple-tool:,apple:,codesign: -s -k %s %s\n' "$password" "$keychain" \
        | ${security} -i >/dev/null 2>&1; then
        echo "no signing key in the keychain yet"
      fi
    '';

  # The runner's job-started hook (ACTIONS_RUNNER_HOOK_JOB_STARTED): runs before
  # any step and fails the job unless it is one of the allowed events on the
  # allowed ref of the one repository, in one of the allowed workflows at that ref.
  # GITHUB_WORKFLOW_REF names the workflow the run started from, a caller's for
  # a reusable workflow, so the workflow called from any other is refused too.
  # GITHUB_* come from GitHub's job message; a workflow cannot set them. It also
  # refuses to run while the user's home, which holds the keychain and its
  # password, is open to anyone else. Then it readies the keychain. Its name
  # ends in .sh: the runner refuses a hook whose path does not end in .sh, .ps1
  # or .js.
  workflowRefs = map (workflow: "${cfg.repository}/${workflow}@${cfg.ref}") cfg.workflows;
  jobStarted =
    { security }:
    pkgs.writeShellScript "homelab-release-runner-job-started.sh" ''
      set -euo pipefail
      allowed() {
        [ "''${GITHUB_REPOSITORY:-}" = ${lib.escapeShellArg cfg.repository} ] || return 1
        [ "''${GITHUB_REF:-}" = ${lib.escapeShellArg cfg.ref} ] || return 1
        case "''${GITHUB_WORKFLOW_REF:-}" in
          ${lib.concatMapStringsSep " | " lib.escapeShellArg workflowRefs}) ;;
          *) return 1 ;;
        esac
        case "''${GITHUB_EVENT_NAME:-}" in
          ${lib.concatStringsSep " | " cfg.events}) return 0 ;;
        esac
        return 1
      }
      if ! allowed; then
        echo "::error::this runner takes only ${lib.concatStringsSep " and " cfg.events} of ${lib.concatStringsSep " or " workflowRefs}, not ''${GITHUB_EVENT_NAME:-?} of ''${GITHUB_WORKFLOW_REF:-?} on ''${GITHUB_REF:-?} of ''${GITHUB_REPOSITORY:-?} (homelab docs/release-runner.md)"
        exit 1
      fi
      if [ "$(/usr/bin/stat -f %Lp "$HOME")" != 700 ]; then
        echo "::error::$HOME must be mode 0700, as it holds the signing keychain (homelab docs/release-runner.md)"
        exit 1
      fi
      exec ${keychain { inherit security; }}
    '';
  jobStartedScript = jobStarted { security = "/usr/bin/security"; };

  # Shared by the daemon and the register command, as root, touching only
  # root-owned paths. The two directories the runner user owns, _diag and work,
  # are created inside a directory that user cannot change, and root never
  # touches them again.
  common = pkgs.writeText "homelab-release-runner-common.sh" ''
    state=${stateDirectory}
    dir=${dir}
    program=${program}

    registered() {
      [ -s "$dir/.runner" ] && [ "$(cat "$dir/registration" 2>/dev/null)" = ${lib.escapeShellArg registration} ]
    }

    install_program() {
      local target="$1" entry
      for entry in "$program"/*; do
        /bin/rm -rf "''${target:?}/''${entry##*/}"
      done
      /bin/cp -R "$program"/ "$target"/
    }

    prepare() {
      local owned
      /usr/bin/install -d -m 0755 -o root -g wheel "$state" "$dir"
      if [ "$(cat "$dir/.program" 2>/dev/null)" != "$program" ]; then
        install_program "$dir"
        printf '%s\n' "$program" >"$dir/.program"
        echo "installed $program"
      fi
      for owned in _diag work; do
        if [ ! -d "$dir/$owned" ]; then
          /usr/bin/install -d -m 0700 -o ${user} -g ${user} "$dir/$owned"
        fi
      done
    }
  '';

  # Runs as the runner user inside its own launchd user domain, which the
  # Simulator service needs.
  job = pkgs.writeShellScript "homelab-release-runner-job" ''
    set -euo pipefail
    TMPDIR="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
    export TMPDIR
    cd ${dir}/work
    exec ${dir}/bin/Runner.Listener run
  '';

  start = pkgs.writeShellScript "homelab-release-runner" ''
    set -euo pipefail
    umask 022
    exec > >(/usr/bin/logger -t homelab-release-runner) 2>&1
    source ${common}
    /usr/bin/install -d -m 0755 -o root -g wheel "$state" "$dir"
    # The user's home holds the signing keychain and its password: its own, and
    # closed to every other account, whatever made it.
    until [ -d ${home} ]; do
      echo "${home} does not exist; run sudo createhomedir -cu ${user} (docs/release-runner.md)"
      /bin/sleep 60
    done
    /usr/sbin/chown ${user}:${user} ${home}
    /bin/chmod 0700 ${home}
    if ! registered; then
      echo "${cfg.name} is not registered; run homelab-release-runner-register as root (docs/release-runner.md)"
      until registered; do
        /bin/sleep 60
      done
    fi
    prepare
    exec /bin/launchctl asuser ${toString uid} /usr/bin/sudo -u ${user} /usr/bin/env -i \
      HOME=${home} USER=${user} LOGNAME=${user} PATH=${path} LANG=en_US.UTF-8 \
      ACTIONS_RUNNER_HOOK_JOB_STARTED=${jobStartedScript} \
      ${
        lib.escapeShellArgs (
          lib.mapAttrsToList (key: value: "${key}=${value}") cfg.environment ++ fileEnvironment
        )
      } \
      ${job}
  '';

  # Registers the runner in its organization's runner group with a registration
  # token read from stdin. config.sh runs as root in a root-only copy of the
  # program, so the token never reaches anything the runner user can change;
  # only the registration it writes is moved into place.
  register = pkgs.writeShellScriptBin "homelab-release-runner-register" ''
    set -euo pipefail
    umask 022
    source ${common}
    if [ "$(/usr/bin/id -u)" != 0 ]; then
      echo "homelab-release-runner-register: run it as root" >&2
      exit 1
    fi
    if [ -t 0 ]; then
      read -rsp "registration token for ${owner}: " token
      echo
    else
      IFS= read -r token || true
    fi
    if [ -z "$token" ]; then
      echo "homelab-release-runner-register: no registration token on stdin" >&2
      exit 2
    fi
    staging="$state/.registering"
    /bin/rm -f "$dir/registration"
    /bin/launchctl kickstart -k "system/${label}" >/dev/null 2>&1 || true
    prepare
    /bin/rm -rf "$staging"
    /usr/bin/install -d -m 0700 -o root -g wheel "$staging"
    install_program "$staging"
    (
      cd "$staging"
      export HOME=/var/root PATH=${path} LANG=en_US.UTF-8 RUNNER_ALLOW_RUNASROOT=1
      export ACTIONS_RUNNER_INPUT_TOKEN="$token"
      ./config.sh --unattended --replace --disableupdate --no-default-labels \
        --url https://github.com/${owner} --runnergroup ${lib.escapeShellArg cfg.runnerGroup} \
        --name ${cfg.name} --labels ${labels} --work "$dir/work"
    )
    for file in .runner .credentials .credentials_rsaparams .env .path; do
      /usr/sbin/chown root:${user} "$staging/$file"
      /bin/chmod 0440 "$staging/$file"
      /bin/mv -f "$staging/$file" "$dir/$file"
    done
    /bin/rm -rf "$staging"
    printf '%s\n' ${lib.escapeShellArg registration} >"$dir/registration"
    /bin/launchctl kickstart -k "system/${label}" >/dev/null 2>&1 || true
    echo "registered ${cfg.name}"
  '';

  reservedVariables = [
    "HOME"
    "USER"
    "LOGNAME"
    "PATH"
    "LANG"
    "TMPDIR"
    "ACTIONS_RUNNER_HOOK_JOB_STARTED"
  ];
  variables = builtins.attrNames cfg.environment ++ builtins.attrNames cfg.secretFiles;
in
{
  options.homelab.releaseRunner = {
    enable = lib.mkEnableOption "one persistent GitHub Actions runner on the host for a repository's release builds, which only that repository's default branch reaches";
    name = lib.mkOption {
      type = lib.types.strMatching "[a-z0-9-]+";
      description = "The runner's registered name.";
    };
    repository = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+";
      description = "owner/name of the one repository whose jobs the runner takes. It is registered in the owner organization's runnerGroup.";
    };
    runnerGroup = lib.mkOption {
      type = lib.types.strMatching "[a-z0-9-]+";
      description = "The organization runner group it joins, which GitHub limits to the repository and its release workflows on ref.";
    };
    labels = lib.mkOption {
      type = lib.types.nonEmptyListOf (lib.types.strMatching "[a-z0-9-]+");
      description = "The runner's only labels: GitHub's default labels are not added.";
    };
    ref = lib.mkOption {
      type = lib.types.strMatching "refs/heads/[A-Za-z0-9_./-]+";
      description = "The only ref whose jobs the job-started hook lets run.";
    };
    workflows = lib.mkOption {
      type = lib.types.nonEmptyListOf (
        lib.types.strMatching "\\.github/workflows/[A-Za-z0-9_.-]+\\.ya?ml"
      );
      description = "The only workflow files of the repository whose jobs the job-started hook lets run, as they are at ref (GITHUB_WORKFLOW_REF).";
    };
    events = lib.mkOption {
      type = lib.types.nonEmptyListOf (
        lib.types.enum [
          "push"
          "schedule"
          "workflow_dispatch"
        ]
      );
      description = "The only events whose jobs the job-started hook lets run.";
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Plain, non-secret variables for its jobs, such as a fixed slot.";
    };
    secretFiles = lib.mkOption {
      type = lib.types.attrsOf (lib.types.strMatching "[a-z0-9-]+");
      default = { };
      description = "Variables naming a file only the runner user can read, each mapped to its key under release-runner/files/ in secretsFile. Jobs see only the path.";
    };
    secretsFile = lib.mkOption {
      type = lib.types.path;
      description = "SOPS file holding release-runner/files/<name>.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.all (
          name: builtins.match "[A-Z][A-Z0-9_]*" name != null && !(builtins.elem name reservedVariables)
        ) variables;
        message = "Release runner variable names are upper-case and never HOME, USER, LOGNAME, PATH, LANG, TMPDIR or ACTIONS_RUNNER_HOOK_JOB_STARTED.";
      }
    ];
    environment.systemPackages = [ register ];
    sops.secrets = lib.mapAttrs' (
      _: name:
      lib.nameValuePair (fileSecret name) {
        key = "release-runner/files/${name}";
        sopsFile = cfg.secretsFile;
        owner = user;
        group = user;
        mode = "0400";
      }
    ) cfg.secretFiles;
    launchd.daemons = {
      homelab-release-runner = {
        command = lib.escapeShellArgs [ "${start}" ];
        serviceConfig = {
          EnvironmentVariables = {
            HOME = "/var/root";
            PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
          };
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 30;
          Umask = 18;
          StandardOutPath = "/dev/null";
          StandardErrorPath = "/dev/null";
        };
      };
      # Prunes its logs and build-input cache daily and at load, as the host
      # runners' does; launchd starts it as the runner user, never as root.
      homelab-release-runner-prune = {
        command = lib.escapeShellArgs [
          "${pkgs.writeShellScript "homelab-release-runner-prune-logged" ''
            exec > >(/usr/bin/logger -t homelab-release-runner-prune) 2>&1
            exec ${prune} ${stateDirectory} "$HOME/.cache/vov/build-inputs"
          ''}"
        ];
        serviceConfig = {
          UserName = user;
          GroupName = user;
          EnvironmentVariables = {
            HOME = home;
            PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
          };
          RunAtLoad = true;
          StartInterval = 86400;
          ProcessType = "Background";
          LowPriorityIO = true;
          Umask = 63;
          StandardOutPath = "/dev/null";
          StandardErrorPath = "/dev/null";
        };
      };
    };
    system.build.releaseRunnerJobStarted = jobStarted;
    system.build.releaseRunnerStart = start;
  };
}
