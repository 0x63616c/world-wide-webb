{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.hostRunners;
  runnerPackage = import ../packages/runner.nix { inherit pkgs; };
  # The official runner, unpacked read-only. Each runner runs a root-owned copy:
  # the runner keeps its registration beside its own binaries and resolves
  # symlinks to them, so it cannot run from the store itself.
  program = pkgs.runCommand "actions-runner-${runnerPackage.runnerVersion}" { } ''
    mkdir "$out"
    tar -xzf ${runnerPackage.runnerArchive} -C "$out"
  '';
  user = "_hostrunner";
  uid = 453;
  home = "/var/lib/${user}";
  # The real path: /var is a symlink to /private/var. actions/checkout hands git
  # its token through an includeIf on the checkout's gitdir, written from this
  # path; git compares it with the real gitdir, so a /var path never matches.
  stateDirectory = "/private/var/lib/homelab-host-runners";
  # Points a registration's work folder at the runner's work directory, keeping
  # the file's owner and mode. Registrations made under /var keep working. The
  # new file reaches the disk before it replaces the old one, and the rename
  # before this returns: a power cut leaves one whole registration, never an
  # empty one the runner would wait on until someone registers it again.
  placeWorkFolder = pkgs.writeText "homelab-host-runner-work-folder.py" ''
    import json, os, sys

    path, work = sys.argv[1:]
    with open(path, encoding="utf-8-sig") as source:
        settings = json.load(source)
    if settings.get("workFolder") != work:
        settings["workFolder"] = work
        info = os.stat(path)
        directory = os.path.dirname(path)
        temporary = os.path.join(directory, ".runner.new")
        descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
        try:
            with os.fdopen(descriptor, "w") as target:
                json.dump(settings, target, indent=2)
                target.flush()
                os.fchown(target.fileno(), info.st_uid, info.st_gid)
                os.fchmod(target.fileno(), info.st_mode & 0o7777)
                os.fsync(target.fileno())
            os.replace(temporary, path)
        finally:
            if os.path.lexists(temporary):
                os.unlink(temporary)
        parent = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(parent)
        finally:
            os.close(parent)
        print(f"work folder is {work}")
  '';
  path = lib.concatStringsSep ":" [
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];
  label = name: "org.nixos.homelab-host-runner-${name}";
  labels = lib.concatStringsSep "," cfg.labels;
  # What a runner was registered as. A runner whose record differs, or that has
  # none, waits for root to register it again.
  registration = name: "${cfg.repository} ${name} ${labels}";
  fileSecret = name: "host-runner-file-${name}";
  fileEnvironment = lib.mapAttrsToList (
    variable: name: "${variable}=${config.sops.secrets.${fileSecret name}.path}"
  ) cfg.secretFiles;

  # pf keeps jobs to the internet: no LAN, tailnet or link-local address, and no
  # other account's localhost TCP service. The rules live in an anchor under
  # macOS's own "com.apple/*" anchor point in the stock /etc/pf.conf, which is not
  # edited. Only packets of sockets owned by the runner user match: the rest of
  # the host never sees these rules. DNS stays open to the declared resolvers
  # only, for tools that query one directly. On loopback, pf sees one socket per
  # packet, so the client's outgoing SYN is tagged and dropped on its way in
  # unless the runner user owns the listening socket: its own dev stack keeps
  # working. The loopback pass keeps no state, so a job's localhost connections
  # never fill pf's state table, which the whole host shares.
  egressAnchor = "com.apple/400.homelab-hostrunner";
  egressRules = pkgs.writeText "homelab-hostrunner-egress.pf" ''
    table <homelab_hostrunner_private> const { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16, fc00::/7, fe80::/10 }
    table <homelab_hostrunner_resolvers> const { ${lib.concatStringsSep ", " cfg.resolvers} }
    pass out quick proto { tcp, udp } to <homelab_hostrunner_resolvers> port 53 user ${toString uid}
    block return out quick proto { tcp, udp } to <homelab_hostrunner_private> user ${toString uid}
    pass out quick on lo0 proto tcp all user ${toString uid} no state tag HOMELAB_HOSTRUNNER
    block return in quick on lo0 proto tcp all user != ${toString uid} tagged HOMELAB_HOSTRUNNER
  '';
  # load: install the rules and hold a pf enable reference of our own (pf is off
  # unless something enables it, and stays on while any reference is held; the
  # token file lives in /var/run, which boot clears). With no main ruleset loaded
  # (com.apple.pfctl loads /etc/pf.conf at boot, maybe after this runs), it loads
  # /etc/pf.conf itself, so the anchor point exists; a ruleset someone else loaded
  # is never replaced. verify: the rules are in force. The runners start only
  # after verify passes, and the daemon runs load every minute, so a flushed
  # anchor or a disabled pf is put back.
  egress =
    {
      pfctl,
      tokenFile,
      pfConf,
    }:
    pkgs.writeShellScript "homelab-hostrunner-egress" ''
      set -euo pipefail
      if [ "$1" = load ]; then
        if [ -z "$(${pfctl} -s rules 2>/dev/null)" ]; then
          ${pfctl} -q -f ${pfConf}
        fi
        ${pfctl} -q -a ${egressAnchor} -f ${egressRules}
        if [[ "$(${pfctl} -s info 2>/dev/null)" != *"Status: Enabled"* ]] || [ ! -s ${tokenFile} ]; then
          token=$(${pfctl} -E 2>&1)
          printf '%s\n' "${"$"}{token##*Token : }" >${tokenFile}
        fi
      fi
      [[ "$(${pfctl} -s info 2>/dev/null)" == *"Status: Enabled"* ]] || { echo "pf is not enabled"; exit 1; }
      [[ "$(${pfctl} -s rules 2>/dev/null)" == *'anchor "com.apple/*"'* ]] || { echo "/etc/pf.conf has no com.apple anchor point"; exit 1; }
      [[ "$(${pfctl} -a ${egressAnchor} -s rules 2>/dev/null)" == *"user != ${toString uid} tagged HOMELAB_HOSTRUNNER"* ]] || { echo "the ${egressAnchor} rules are not loaded"; exit 1; }
    '';
  egressScript = egress {
    pfctl = "/sbin/pfctl";
    tokenFile = "/var/run/homelab-hostrunner-egress.token";
    pfConf = "/etc/pf.conf";
  };

  # Shared by the daemons and the register command. All of it runs as root and
  # touches only root-owned paths: the state directory, each runner's directory
  # in it, the program copied there and its registration. The two directories
  # the runner user owns, _diag and work, are created inside a directory that
  # user cannot change, and root never touches them again.
  common = pkgs.writeText "homelab-host-runners-common.sh" ''
    state=${stateDirectory}
    program=${program}

    registered() {
      [ -s "$state/$1/.runner" ] && [ "$(cat "$state/$1/registration" 2>/dev/null)" = "$2" ]
    }

    install_program() {
      local dir="$1" entry
      for entry in "$program"/*; do
        /bin/rm -rf "''${dir:?}/''${entry##*/}"
      done
      /bin/cp -R "$program"/ "$dir"/
    }

    prepare() {
      local dir="$state/$1" owned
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
      if [ -s "$dir/.runner" ]; then
        ${pkgs.python3}/bin/python3 ${placeWorkFolder} "$dir/.runner" "$dir/work"
      fi
    }
  '';

  # Prunes, as the runner user, what jobs leave behind: every runner's logs
  # older than 14 days, and vov's build-input cache entries untouched for 30
  # days that no runner's checkout names, under the cache's own lock so never
  # during a fetch. Checkouts and build output are left alone.
  prune = pkgs.writeShellScript "homelab-host-runner-prune" ''
    set -euo pipefail
    runners="$1" cache="$2"
    for diag in "$runners"/*/_diag; do
      if [ -d "$diag" ]; then
        /usr/bin/find "$diag" -type f -mtime +14 -delete
      fi
    done
    [ -d "$cache" ] || exit 0
    status=0
    /usr/bin/lockf -s -k -t 0 "$cache/.lock" ${pruneCache} "$runners" "$cache" || status=$?
    if [ "$status" = 75 ]; then
      echo "the build-input cache is in use; pruning it next time"
      exit 0
    fi
    exit "$status"
  '';
  pruneCache = pkgs.writeShellScript "homelab-host-runner-prune-cache" ''
    set -euo pipefail
    runners="$1" cache="$2"
    keep="$(cat "$runners"/*/work/*/*/build-inputs.toml 2>/dev/null | /usr/bin/grep -oE '[0-9a-f]{64}' || true)"
    for entry in "$cache"/*; do
      name="''${entry##*/}"
      hash="''${name%.stamp}"
      [[ "$hash" =~ ^[0-9a-f]{64}$ ]] || continue
      if printf '%s\n' "$keep" | /usr/bin/grep -qx "$hash"; then
        continue
      fi
      if [ -n "$(/usr/bin/find "$entry" -maxdepth 0 -mtime +30)" ]; then
        /bin/rm -rf "$entry"
      fi
    done
    if [ -d "$cache/placed" ]; then
      /usr/bin/find "$cache/placed" -type f -mtime +30 -delete
    fi
  '';

  # Runs as the runner user inside its own launchd user domain, which the
  # Simulator service needs.
  job = pkgs.writeShellScript "homelab-host-runner-job" ''
    set -euo pipefail
    TMPDIR="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
    export TMPDIR
    dir="$1"
    cd "$dir/work"
    exec "$dir/bin/Runner.Listener" run
  '';

  start =
    name: runner:
    pkgs.writeShellScript "homelab-host-runner-${name}" ''
      set -euo pipefail
      umask 022
      exec > >(/usr/bin/logger -t homelab-host-runner-${name}) 2>&1
      source ${common}
      /usr/bin/install -d -m 0755 -o root -g wheel "$state" "$state/${name}"
      if ! registered ${name} ${lib.escapeShellArg (registration name)}; then
        echo "${name} is not registered; run homelab-host-runners-register as root (docs/host-runners.md)"
        until registered ${name} ${lib.escapeShellArg (registration name)}; do
          /bin/sleep 60
        done
      fi
      if ! ${egressScript} verify; then
        echo "${name} waits for the _hostrunner egress rules (org.nixos.homelab-hostrunner-egress)"
        until ${egressScript} verify >/dev/null; do
          /bin/sleep 30
        done
      fi
      prepare ${name}
      exec /bin/launchctl asuser ${toString uid} /usr/bin/sudo -u ${user} /usr/bin/env -i \
        HOME=${home} USER=${user} LOGNAME=${user} PATH=${path} LANG=en_US.UTF-8 \
        ${
          lib.escapeShellArgs (
            lib.mapAttrsToList (key: value: "${key}=${value}") runner.environment ++ fileEnvironment
          )
        } \
        ${job} "$state/${name}"
    '';

  # Registers runners with a registration token read from stdin: the ones named,
  # or every runner that is not registered. config.sh runs as root in a
  # root-only copy of the program, so the token never reaches anything the
  # runner user can change; only the registration it writes is moved into place.
  register = pkgs.writeShellScriptBin "homelab-host-runners-register" ''
    set -euo pipefail
    umask 022
    source ${common}
    declare -A wanted=(${
      lib.concatStrings (
        lib.mapAttrsToList (name: _: "[${name}]=${lib.escapeShellArg (registration name)} ") cfg.runners
      )
    })
    if [ "$(/usr/bin/id -u)" != 0 ]; then
      echo "homelab-host-runners-register: run it as root" >&2
      exit 1
    fi
    names=("$@")
    if [ "''${#names[@]}" = 0 ]; then
      for name in "''${!wanted[@]}"; do
        registered "$name" "''${wanted[$name]}" || names+=("$name")
      done
      if [ "''${#names[@]}" = 0 ]; then
        echo "every runner is registered"
        exit 0
      fi
    fi
    for name in "''${names[@]}"; do
      if [ -z "''${wanted[$name]+set}" ]; then
        echo "homelab-host-runners-register: no runner named $name" >&2
        exit 2
      fi
    done
    if [ -t 0 ]; then
      read -rsp "registration token for ${cfg.repository}: " token
      echo
    else
      IFS= read -r token || true
    fi
    if [ -z "$token" ]; then
      echo "homelab-host-runners-register: no registration token on stdin" >&2
      exit 2
    fi
    for name in "''${names[@]}"; do
      dir="$state/$name"
      staging="$state/.registering-$name"
      /bin/rm -f "$dir/registration"
      /bin/launchctl kickstart -k "system/${label "$name"}" >/dev/null 2>&1 || true
      prepare "$name"
      /bin/rm -rf "$staging"
      /usr/bin/install -d -m 0700 -o root -g wheel "$staging"
      install_program "$staging"
      (
        cd "$staging"
        export HOME=/var/root PATH=${path} LANG=en_US.UTF-8 RUNNER_ALLOW_RUNASROOT=1
        export ACTIONS_RUNNER_INPUT_TOKEN="$token"
        ./config.sh --unattended --replace --disableupdate --no-default-labels \
          --url https://github.com/${cfg.repository} --name "$name" \
          --labels ${labels} --work "$dir/work"
      )
      for file in .runner .credentials .credentials_rsaparams .env .path; do
        /usr/sbin/chown root:${user} "$staging/$file"
        /bin/chmod 0440 "$staging/$file"
        /bin/mv -f "$staging/$file" "$dir/$file"
      done
      /bin/rm -rf "$staging"
      printf '%s\n' "''${wanted[$name]}" >"$dir/registration"
      /bin/launchctl kickstart -k "system/${label "$name"}" >/dev/null 2>&1 || true
      echo "registered $name"
    done
  '';

  # Prunes daily and at load, whether or not the runners restart. launchd
  # starts it as the runner user, never as root.
  pruneDaemon = {
    command = lib.escapeShellArgs [
      "${pkgs.writeShellScript "homelab-host-runners-prune-logged" ''
        exec > >(/usr/bin/logger -t homelab-host-runners-prune) 2>&1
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

  runnerType = lib.types.submodule {
    options.environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Plain, non-secret variables for this runner's jobs, such as a fixed slot.";
    };
  };
  reservedVariables = [
    "HOME"
    "USER"
    "LOGNAME"
    "PATH"
    "LANG"
    "TMPDIR"
  ];
  variables =
    lib.concatMap (runner: builtins.attrNames runner.environment) (builtins.attrValues cfg.runners)
    ++ builtins.attrNames cfg.secretFiles;
in
{
  options.homelab.hostRunners = {
    enable = lib.mkEnableOption "persistent GitHub Actions runners installed on the host itself";
    repository = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+";
      description = "owner/name of the one repository these runners serve.";
    };
    labels = lib.mkOption {
      type = lib.types.nonEmptyListOf (lib.types.strMatching "[a-z0-9-]+");
      description = "The runners' only labels: GitHub's default labels are not added.";
    };
    runners = lib.mkOption {
      type = lib.types.attrsOf runnerType;
      default = { };
      description = "One persistent runner per entry, keyed by its registered name.";
    };
    secretFiles = lib.mkOption {
      type = lib.types.attrsOf (lib.types.strMatching "[a-z0-9-]+");
      default = { };
      description = "Variables naming a file the runner user can read, each mapped to its key under host-runners/files/ in secretsFile. Jobs see only the path.";
    };
    secretsFile = lib.mkOption {
      type = lib.types.path;
      description = "SOPS file holding host-runners/files/<name>.";
    };
    resolvers = lib.mkOption {
      type = lib.types.nonEmptyListOf lib.types.str;
      description = "The DNS servers the host uses, the only private addresses jobs reach, on port 53 alone.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = builtins.length (builtins.attrNames cfg.runners) <= 2;
        message = "Host runners run at most two at once.";
      }
      {
        assertion = lib.all (name: builtins.match "[a-z0-9-]+" name != null) (
          builtins.attrNames cfg.runners
        );
        message = "Host runner names are lower-case letters, digits and hyphens.";
      }
      {
        assertion = lib.all (
          name: builtins.match "[A-Z][A-Z0-9_]*" name != null && !(builtins.elem name reservedVariables)
        ) variables;
        message = "Host runner variable names are upper-case and never HOME, USER, LOGNAME, PATH, LANG or TMPDIR.";
      }
    ];
    environment.systemPackages = [ register ];
    sops.secrets = lib.mapAttrs' (
      _: name:
      lib.nameValuePair (fileSecret name) {
        key = "host-runners/files/${name}";
        sopsFile = cfg.secretsFile;
        owner = user;
        group = user;
        mode = "0400";
      }
    ) cfg.secretFiles;
    launchd.daemons =
      lib.mapAttrs' (
        name: runner:
        lib.nameValuePair "homelab-host-runner-${name}" {
          command = lib.escapeShellArgs [ "${start name runner}" ];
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
        }
      ) cfg.runners
      // {
        homelab-host-runners-prune = pruneDaemon;
        homelab-hostrunner-egress = {
          command = lib.escapeShellArgs [
            "${pkgs.writeShellScript "homelab-hostrunner-egress-logged" ''
              exec > >(/usr/bin/logger -t homelab-hostrunner-egress) 2>&1
              exec ${egressScript} load
            ''}"
          ];
          serviceConfig = {
            RunAtLoad = true;
            StartInterval = 60;
            StandardOutPath = "/dev/null";
            StandardErrorPath = "/dev/null";
          };
        };
      };
    system.build.hostRunnerPrune = prune;
    system.build.hostRunnerWorkFolder = placeWorkFolder;
    system.build.hostRunnerEgress = egress;
    system.build.hostRunnerEgressRules = egressRules;
  };
}
