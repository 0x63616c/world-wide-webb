{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.homelab.hostRunners;
  package = import ../packages/runner.nix { inherit pkgs; };
  user = "_hostrunner";
  uid = 453;
  home = "/var/lib/${user}";
  stateDirectory = "/var/lib/homelab-host-runners";
  path = lib.concatStringsSep ":" [
    "/run/current-system/sw/bin"
    "/nix/var/nix/profiles/default/bin"
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
  ];
  environmentSecret = name: "host-runner-environment-${name}";
  # Runs as the service user inside its own launchd user domain. Reads only the
  # secrets declared for that user and starts the runner in its directory.
  job = pkgs.writeShellScript "homelab-host-runner-job" ''
    set -euo pipefail
    TMPDIR="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
    export TMPDIR
    ${lib.concatMapStrings (name: ''
      ${name}="$(cat ${lib.escapeShellArg config.sops.secrets.${environmentSecret name}.path})"
      export ${name}
    '') cfg.secretEnvironment}
    cd "$1"
    exec ./run.sh
  '';
  # Root installs the pinned runner, registers it once with a short-lived token
  # passed through the environment, then hands over to the service user. The
  # user domain (launchctl asuser) is what the iOS Simulator service needs.
  start =
    name: runner:
    let
      directory = "${home}/${name}";
      wanted = "${package.runnerArchive} ${cfg.repository} ${lib.concatStringsSep "," cfg.labels}";
      environment = lib.mapAttrsToList (key: value: "${key}=${value}") runner.environment;
    in
    pkgs.writeShellScript "homelab-host-runner-${name}" ''
      set -euo pipefail
      umask 077
      exec > >(/usr/bin/logger -t homelab-host-runner-${name}) 2>&1
      as_user() { /usr/bin/sudo -H -u ${user} "$@"; }
      /usr/bin/install -d -m 0700 -o root -g wheel ${stateDirectory}
      /usr/bin/install -d -m 0700 -o ${user} -g ${user} ${directory}
      stamp=${stateDirectory}/${name}
      if [ "$(cat "$stamp" 2>/dev/null || true)" != ${lib.escapeShellArg wanted} ]; then
        as_user /bin/rm -rf ${directory}/bin ${directory}/externals ${directory}/.runner ${directory}/.credentials ${directory}/.credentials_rsaparams
        as_user /usr/bin/tar -xzf ${package.runnerArchive} -C ${directory}
        printf '%s\n' ${lib.escapeShellArg wanted} > "$stamp"
        echo "installed runner ${package.runnerVersion}"
      fi
      if [ ! -s ${directory}/.runner ]; then
        ACTIONS_RUNNER_INPUT_TOKEN="$(${
          lib.escapeShellArgs [
            "${package}/bin/homelab-runner"
            "registration-token"
            "--app-id"
            cfg.githubAppId
            "--app-key-file"
            config.sops.secrets.host-runner-github-app-key.path
            "--repository"
            cfg.repository
            "--repository-id"
            (toString cfg.repositoryId)
            "--installation-id"
            (toString cfg.installationId)
          ]
        })"
        export ACTIONS_RUNNER_INPUT_TOKEN
        as_user --preserve-env=ACTIONS_RUNNER_INPUT_TOKEN /bin/sh -c 'cd "$1" && shift && exec ./config.sh "$@"' sh ${directory} \
          --unattended --replace --disableupdate --no-default-labels \
          --url https://github.com/${cfg.repository} --name ${name} \
          --labels ${lib.concatStringsSep "," cfg.labels} --work _work
        unset ACTIONS_RUNNER_INPUT_TOKEN
        echo "registered ${name}"
      fi
      exec /bin/launchctl asuser ${toString uid} /usr/bin/sudo -H -u ${user} /usr/bin/env -i \
        HOME=${home} USER=${user} LOGNAME=${user} PATH=${path} \
        ${lib.escapeShellArgs environment} ${job} ${directory}
    '';
  runnerType = lib.types.submodule {
    options.environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Plain, non-secret variables for this runner's jobs, such as a fixed slot.";
    };
  };
  variableName = lib.types.strMatching "[A-Z][A-Z0-9_]*";
  reservedVariables = [
    "HOME"
    "USER"
    "LOGNAME"
    "PATH"
    "TMPDIR"
  ];
in
{
  options.homelab.hostRunners = {
    enable = lib.mkEnableOption "persistent GitHub Actions runners installed on the host itself";
    githubAppId = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "The repository owner's App that may administer its runners; it mints registration tokens.";
    };
    installationId = lib.mkOption { type = lib.types.ints.positive; };
    repository = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+";
      description = "owner/name of the one repository these runners serve.";
    };
    repositoryId = lib.mkOption { type = lib.types.ints.positive; };
    labels = lib.mkOption {
      type = lib.types.nonEmptyListOf (lib.types.strMatching "[a-z0-9-]+");
      description = "The runners' only labels: GitHub's default labels are not added.";
    };
    runners = lib.mkOption {
      type = lib.types.attrsOf runnerType;
      default = { };
      description = "One persistent runner per entry, keyed by its registered name.";
    };
    secretEnvironment = lib.mkOption {
      type = lib.types.listOf variableName;
      default = [ ];
      description = "Variables read from host-runners/environment/<NAME> in secretsFile, readable by the runner user.";
    };
    secretsFile = lib.mkOption {
      type = lib.types.path;
      description = "SOPS file holding host-runners/github-app-private-key and the secret environment.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.githubAppId != "" && builtins.length (builtins.attrNames cfg.runners) <= 2;
        message = "Host runners need their GitHub App and run at most two at once.";
      }
      {
        assertion = lib.all (name: builtins.match "[a-z0-9-]+" name != null) (
          builtins.attrNames cfg.runners
        );
        message = "Host runner names are lower-case letters, digits and hyphens.";
      }
      {
        assertion = lib.all (
          runner:
          lib.all (
            name: builtins.match "[A-Z][A-Z0-9_]*" name != null && !(builtins.elem name reservedVariables)
          ) (builtins.attrNames runner.environment)
        ) (builtins.attrValues cfg.runners);
        message = "Host runner environment names are upper-case and never HOME, USER, LOGNAME, PATH or TMPDIR.";
      }
      {
        assertion = !(lib.any (name: builtins.elem name reservedVariables) cfg.secretEnvironment);
        message = "Host runner secret environment never replaces HOME, USER, LOGNAME, PATH or TMPDIR.";
      }
    ];
    environment.systemPackages = [ package ];
    sops.secrets = {
      host-runner-github-app-key = {
        key = "host-runners/github-app-private-key";
        sopsFile = cfg.secretsFile;
        owner = "root";
        group = "wheel";
        mode = "0400";
      };
    }
    // lib.listToAttrs (
      map (
        name:
        lib.nameValuePair (environmentSecret name) {
          key = "host-runners/environment/${name}";
          sopsFile = cfg.secretsFile;
          owner = user;
          group = user;
          mode = "0400";
        }
      ) cfg.secretEnvironment
    );
    launchd.daemons = lib.mapAttrs' (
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
          Umask = 63;
          StandardOutPath = "/dev/null";
          StandardErrorPath = "/dev/null";
        };
      }
    ) cfg.runners;
  };
}
