inputs@{
  self,
  nixpkgs,
  darwin,
  ...
}:
let
  system = "aarch64-darwin";
  allowUnfreePackages =
    pkg:
    builtins.elem (nixpkgs.lib.getName pkg) [
      "tart"
      "softnet"
      "rex"
      "claude-code"
    ];
  pkgs = import nixpkgs {
    inherit system;
    config.allowUnfreePredicate = allowUnfreePackages;
  };
  manifest = builtins.fromJSON (builtins.readFile ./homelab.json);
  deploymentPolicy =
    assert manifest.schema == 3;
    assert manifest.deployment.repository == "0x63616c/world-wide-webb";
    assert manifest.deployment.branch == "deploy/homelab";
    manifest.deployment;
  runnerTools = import ./packages/runner-tools.nix { inherit pkgs; };
  # The secrets a user may read: its own, its group's, or one any group or
  # everyone may read, whoever owns it.
  readableBy =
    let
      reads =
        digit:
        builtins.elem digit [
          "4"
          "5"
          "6"
          "7"
        ];
      modeDigit = mode: fromEnd: builtins.substring (builtins.stringLength mode - fromEnd) 1 mode;
    in
    user: secrets:
    builtins.attrNames (
      nixpkgs.lib.filterAttrs (
        _: secret:
        secret.owner == user
        || secret.group == user
        || reads (modeDigit secret.mode 2)
        || reads (modeDigit secret.mode 1)
      ) secrets
    );
  mkHost =
    name:
    darwin.lib.darwinSystem {
      specialArgs = {
        inherit inputs deploymentPolicy;
        reviewedHost = manifest.hosts.${name};
      };
      modules = [
        { nixpkgs.config.allowUnfreePredicate = allowUnfreePackages; }
        inputs.nix-homebrew.darwinModules.nix-homebrew
        inputs.sops-nix.darwinModules.sops
        inputs.determinate.darwinModules.default
        inputs.comin.darwinModules.comin
        ./modules/manifest.nix
        ./modules/base.nix
        ./modules/users.nix
        ./modules/ssh.nix
        ./modules/power.nix
        ./modules/tailscale.nix
        ./modules/secrets.nix
        ./modules/containers.nix
        ./modules/runners.nix
        ./modules/host-runners.nix
        ./modules/release-runner.nix
        ./modules/homeassistant.nix
        ./modules/updates.nix
        ./modules/operations.nix
        ./modules/backups.nix
        ./modules/health.nix
        ./modules/host-status.nix
        ./modules/monitoring.nix
        (./hosts + "/${name}.nix")
      ];
    };
in
{
  lib.setupPlan = import ./lib/setup-plan.nix {
    revision = self.rev or null;
    hosts = self.darwinConfigurations;
  };
  packages.${system} = runnerTools // {
    homelab = import ./packages/client.nix { inherit pkgs; };
    homelab-host-ops = import ./packages/host.nix { inherit pkgs; };
    homelab-runner = import ./packages/runner.nix { inherit pkgs; };
    beszel-agent = import ./packages/beszel-agent.nix { inherit pkgs; };
    rex = import ./packages/rex.nix { inherit pkgs; };
    claude-code = import ./packages/claude-code.nix { inherit pkgs; };
    mise = import ./packages/mise.nix { inherit pkgs; };
  };
  devShells.${system}.default = pkgs.mkShellNoCC {
    packages = with pkgs; [
      (python3.withPackages (p: [ p.pyyaml ]))
      bash
      nixfmt
      cargo
      rustc
      rustfmt
      clippy
      git
      shellcheck
      nodejs
      age
      sops
    ];
  };
  darwinConfigurations = {
    homelab-macbook = mkHost "homelab-macbook";
    homelab-mac-mini = mkHost "homelab-mac-mini";
  };
  checks.${system} = {
    coding-account =
      let
        book = self.darwinConfigurations.homelab-macbook.config;
        mini = self.darwinConfigurations.homelab-mac-mini.config;
        coding = book.users.users.coding;
      in
      assert coding.uid == 502 && coding.gid == 20;
      assert coding.home == "/Users/coding" && coding.createHome;
      assert coding.shell == pkgs.zsh && !coding.isHidden;
      assert builtins.elem "coding" book.users.knownUsers;
      assert book.homelab.sshUsers.coding == book.homelab.authorizedKeys;
      assert pkgs.lib.hasInfix "AllowUsers admin coding" book.services.openssh.extraConfig;
      assert pkgs.lib.hasInfix "PasswordAuthentication no" book.services.openssh.extraConfig;
      assert pkgs.lib.hasInfix "--user ${pkgs.lib.escapeShellArg "coding"}"
        book.system.activationScripts.etc.text;
      assert pkgs.lib.hasInfix "coding must not be an administrator"
        book.system.activationScripts.preActivation.text;
      assert pkgs.lib.hasInfix "/Users/coding UniqueID" book.system.activationScripts.preActivation.text;
      assert pkgs.lib.hasInfix "-a coding -t user com.apple.access_ssh"
        book.system.activationScripts.users.text;
      assert builtins.elem pkgs.wtp book.environment.systemPackages;
      assert builtins.elem pkgs.lefthook book.environment.systemPackages;
      assert builtins.elem pkgs.gitleaks book.environment.systemPackages;
      assert builtins.elem pkgs.rustup book.environment.systemPackages;
      assert builtins.elem self.packages.${system}.mise book.environment.systemPackages;
      assert builtins.elem pkgs.xcodes book.environment.systemPackages;
      assert pkgs.lib.hasInfix
        "/usr/bin/xcode-select -s /Applications/Xcode-27.2.0.app/Contents/Developer"
        book.system.activationScripts.postActivation.text;
      assert pkgs.lib.hasInfix "xcodes install 27.2.0 --directory /Applications"
        book.system.activationScripts.postActivation.text;
      assert !(pkgs.lib.hasInfix "Xcode-" mini.system.activationScripts.postActivation.text);
      assert !(mini.users.users ? coding) && mini.homelab.sshUsers == { };
      assert pkgs.lib.hasInfix "AllowUsers admin\n" mini.services.openssh.extraConfig;
      pkgs.runCommand "homelab-coding-account-check" { } ''touch "$out"'';
    deployment-inputs =
      let
        base = self.darwinConfigurations.homelab-mac-mini;
        inputsFor = host: builtins.fromJSON host.config.environment.etc."homelab/deployment.json".text;
        original = inputsFor base;
        monitor = inputsFor (
          base.extendModules {
            modules = [
              ({ lib, ... }: {
                homelab.monitoring.agent.listenAddress = lib.mkForce "100.100.100.100";
              })
            ];
          }
        );
        worker = inputsFor (
          base.extendModules {
            modules = [
              ({ lib, ... }: {
                homelab.containers.controlCenter.workersEnabled = lib.mkForce false;
              })
            ];
          }
        );
      in
      assert original.inputs == monitor.inputs;
      assert
        original.inputs.services.control-center.configuration
        != worker.inputs.services.control-center.configuration;
      assert original.inputs.services.hindsight == worker.inputs.services.hindsight;
      pkgs.runCommand "homelab-deployment-inputs-check" { } ''touch "$out"'';
    beszel-agent = self.packages.${system}.beszel-agent;
    rex = self.packages.${system}.rex;
    claude-code = self.packages.${system}.claude-code;
    mise = self.packages.${system}.mise;
    beszel-agent-settings =
      let
        options = self.darwinConfigurations.homelab-macbook.options.homelab.monitoring.agent;
        address = options.listenAddress.type;
        key = options.publicKey.type;
        fixtures =
          map
            (
              name:
              (self.darwinConfigurations.${name}.extendModules {
                modules = [
                  ({ lib, ... }: {
                    homelab.monitoring.agent = {
                      enable = lib.mkForce true;
                      listenAddress = lib.mkForce "100.100.100.100";
                      publicKey = lib.mkForce "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
                    };
                  })
                ];
              }).config
            )
            [
              "homelab-macbook"
              "homelab-mac-mini"
            ];
        valid =
          cfg:
          let
            daemon = cfg.launchd.daemons.homelab-beszel-agent;
            service = daemon.serviceConfig;
            env = service.EnvironmentVariables;
          in
          service.UserName == "_monitor"
          && service.GroupName == "_monitor"
          && cfg.users.users._monitor.uid == 452
          && cfg.users.groups._monitor.gid == 452
          && service.RunAtLoad
          && service.KeepAlive
          && service.ThrottleInterval == 30
          && service.Umask == 63
          && service.WorkingDirectory == "/var/lib/_monitor"
          && service.StandardOutPath == "/dev/null"
          && service.StandardErrorPath == "/dev/null"
          && env.LISTEN == "100.100.100.100:45876"
          && env.DATA_DIR == "/var/lib/_monitor"
          && env.CHECK_UPDATES == "false"
          &&
            builtins.attrNames env == [
              "CHECK_UPDATES"
              "DATA_DIR"
              "HOME"
              "KEY"
              "LISTEN"
              "PATH"
            ]
          && daemon.command != "";
        plists = map (
          cfg:
          pkgs.writeText "homelab-beszel-agent.plist"
            cfg.environment.launchDaemons."org.nixos.homelab-beszel-agent.plist".text
        ) fixtures;
      in
      assert address.check "100.64.0.1" && address.check "100.127.255.254";
      assert builtins.all (value: !(address.check value)) [
        "0.0.0.0"
        "::"
        "127.0.0.1"
        "192.168.1.1"
        "100.63.0.1"
        "100.128.0.1"
        "100.100.100.256"
        "100.100.100.100:45876"
        "node.example.ts.net"
      ];
      assert
        !(key.check "") && !(key.check "private-key") && !(key.check "ssh-ed25519 abc\nTOKEN=secret");
      assert builtins.all valid fixtures;
      pkgs.runCommand "homelab-beszel-agent-settings-check" { } ''
        for plist in ${pkgs.lib.concatStringsSep " " (map toString plists)}; do
          test "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - "$plist")" = /bin/sh
          test "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$plist")" = -c
          /usr/bin/plutil -extract ProgramArguments.2 raw -o - "$plist" | /usr/bin/grep -q '^/bin/wait4path /nix/store && exec '
          test "$(/usr/bin/plutil -extract UserName raw -o - "$plist")" = _monitor
        done
        touch "$out"
      '';
    runner-concurrency-limits =
      let
        options = self.darwinConfigurations.homelab-macbook.options.homelab.runners;
      in
      assert options.maxConcurrentJobs.type.check 4;
      assert !(options.maxConcurrentJobs.type.check 5);
      assert options.tart.maxMacOSGuests.type.check 2;
      assert !(options.tart.maxMacOSGuests.type.check 3);
      pkgs.runCommand "homelab-runner-concurrency-limits-check" { } ''
        touch "$out"
      '';
    service-assignments =
      let
        haOnly =
          (self.darwinConfigurations.homelab-macbook.extendModules {
            specialArgs.reviewedHost = manifest.hosts.homelab-macbook // {
              services = [ "home-assistant" ];
            };
            modules = [
              ({ lib, ... }: {
                homelab.containers.enable = lib.mkForce false;
                homelab.containers.services = lib.mkForce [ "bambuddy" ];
                homelab.homeassistant.enable = true;
                homelab.homeassistant.bridgeInterface = "en0";
              })
            ];
          }).config;
        deployment = builtins.fromJSON haOnly.environment.etc."homelab/deployment.json".text;
        plan = import ./lib/setup-plan.nix {
          revision = "fixture";
          hosts.example.config = haOnly;
        };
      in
      assert self.darwinConfigurations.homelab-mac-mini.config.homelab.homeassistant.memoryGiB == 3;
      assert deployment.services == [ "home-assistant" ];
      assert plan.hosts.example.services == deployment.services;
      pkgs.runCommand "homelab-service-assignments-check" { } ''
        touch "$out"
      '';
    host-runners =
      let
        lib = pkgs.lib;
        book = self.darwinConfigurations.homelab-macbook.config;
        runners = book.homelab.hostRunners;
        account = book.users.users._hostrunner;
        userSecrets = lib.genAttrs (readableBy "_hostrunner" book.sops.secrets) (
          name: book.sops.secrets.${name}
        );
        secretKeys = builtins.toJSON (
          lib.sort (a: b: a < b) (
            map (name: "host-runners/files/${name}") (builtins.attrValues runners.secretFiles)
          )
        );
        runnersFileSecrets = lib.filterAttrs (
          _: secret: secret.sopsFile == runners.secretsFile
        ) book.sops.secrets;
        names = [
          "homelab-macbook-vov-1"
          "homelab-macbook-vov-2"
        ];
        plist =
          name:
          pkgs.writeText "homelab-host-runner-${name}.plist"
            book.environment.launchDaemons."org.nixos.homelab-host-runner-${name}.plist".text;
        start = name: book.launchd.daemons."homelab-host-runner-${name}".command;
        register = lib.findFirst (
          package: (package.name or "") == "homelab-host-runners-register"
        ) (throw "homelab-host-runners-register is not installed") book.environment.systemPackages;
        prune = book.system.build.hostRunnerPrune;
        workFolder = book.system.build.hostRunnerWorkFolder;
        prunePlist =
          pkgs.writeText "homelab-host-runners-prune.plist"
            book.environment.launchDaemons."org.nixos.homelab-host-runners-prune.plist".text;
      in
      assert account.uid == 453 && account.gid == 453 && account.isHidden;
      assert account.home == "/var/lib/_hostrunner" && account.shell == "/usr/bin/false";
      assert builtins.elem "_hostrunner" book.users.knownUsers;
      assert lib.hasInfix "_hostrunner must not be an administrator"
        book.system.activationScripts.preActivation.text;
      # The runner user reads only the build-input download key: never an age
      # identity, a GitHub key or a release credential. The runners' secrets file
      # holds nothing else.
      assert builtins.attrNames userSecrets == [ "host-runner-file-build-inputs-r2-read" ];
      assert builtins.attrNames runnersFileSecrets == [ "host-runner-file-build-inputs-r2-read" ];
      assert userSecrets.host-runner-file-build-inputs-r2-read.mode == "0400";
      assert
        readableBy "_hostrunner" {
          world = {
            owner = "root";
            group = "wheel";
            mode = "0444";
          };
          group = {
            owner = "root";
            group = "staff";
            mode = "0440";
          };
          owned = {
            owner = "_hostrunner";
            group = "wheel";
            mode = "0400";
          };
          closed = {
            owner = "root";
            group = "wheel";
            mode = "0600";
          };
        } == [
          "group"
          "owned"
          "world"
        ];
      assert runners.repository == "Virtual-Outfit-Vault/vov" && runners.labels == [ "vov-macos" ];
      assert
        lib.mapAttrs (_: runner: runner.environment) runners.runners == {
          homelab-macbook-vov-1.VOV_SLOT = "1";
          homelab-macbook-vov-2.VOV_SLOT = "2";
        };
      assert runners.secretFiles == { BUILD_INPUTS_R2_READ_CREDENTIALS_FILE = "build-inputs-r2-read"; };
      assert book.homelab.runners.tart.maxMacOSGuests == 1;
      assert !(book.homelab.runners.repositories ? "Virtual-Outfit-Vault/vov");
      pkgs.runCommand "homelab-host-runners-check" { } ''
        for plist in ${lib.concatMapStringsSep " " plist names}; do
          /usr/bin/plutil -lint "$plist"
          if /usr/bin/plutil -extract UserName raw -o - "$plist" >/dev/null 2>&1; then
            echo "$plist: the root wrapper drops to _hostrunner itself" >&2
            exit 1
          fi
          test "$(/usr/bin/plutil -extract KeepAlive raw -o - "$plist")" = true
          test "$(/usr/bin/plutil -extract ThrottleInterval raw -o - "$plist")" = 30
          /usr/bin/plutil -extract ProgramArguments.2 raw -o - "$plist" | /usr/bin/grep -q '^/bin/wait4path /nix/store && exec '
        done

        # Root acts only on paths the runner user cannot change: nothing root
        # runs names that user's home, except to hand it over as HOME.
        for start in ${lib.concatMapStringsSep " " start names}; do
          test "$(/usr/bin/grep -c /var/lib/_hostrunner "$start")" = 1
          /usr/bin/grep -q 'HOME=/var/lib/_hostrunner ' "$start"
          common="$(/usr/bin/grep -o '/nix/store/[^ ]*-homelab-host-runners-common.sh' "$start")"
          if /usr/bin/grep -q /var/lib/_hostrunner "$common"; then exit 1; fi
        done
        if /usr/bin/grep -q /var/lib/_hostrunner ${register}/bin/homelab-host-runners-register; then exit 1; fi

        # The runners live under the real /private/var, never the /var symlink:
        # checkout's token reaches git through an includeIf on the gitdir, and
        # git matches it against the real path.
        for start in ${lib.concatMapStringsSep " " start names}; do
          common="$(/usr/bin/grep -o '/nix/store/[^ ]*-homelab-host-runners-common.sh' "$start")"
          /usr/bin/grep -qx 'state=/private/var/lib/homelab-host-runners' "$common"
          pruned="$(/usr/bin/grep -o '/nix/store/[^ <]*-homelab-host-runners-prune-logged' ${prunePlist})"
          for script in "$start" "$common" ${register}/bin/homelab-host-runners-register "$pruned"; do
            if /usr/bin/sed 's#/private/var/lib/homelab-host-runners##g' "$script" | /usr/bin/grep -q /var/lib/homelab-host-runners; then
              echo "$script names the runners' directory through the /var symlink" >&2
              exit 1
            fi
          done
        done

        # A registration made under /var is pointed at the real work directory,
        # keeping its other settings, owner and mode; a current one is left alone.
        mkdir registered
        printf '\xef\xbb\xbf{"agentName":"vov-1","workFolder":"/var/lib/homelab-host-runners/vov-1/work"}' >registered/.runner
        chmod 0440 registered/.runner
        ${pkgs.python3}/bin/python3 ${workFolder} registered/.runner "$PWD/registered/work" >placed.out
        /usr/bin/grep -q 'work folder is' placed.out
        ${pkgs.jq}/bin/jq -e --arg work "$PWD/registered/work" \
          '.workFolder == $work and .agentName == "vov-1"' registered/.runner
        test "$(/usr/bin/stat -f %Lp registered/.runner)" = 440
        ${pkgs.python3}/bin/python3 ${workFolder} registered/.runner "$PWD/registered/work" >unchanged.out
        test ! -s unchanged.out

        # The new registration reaches the disk before it replaces the old one,
        # and the rename before the script returns; a rewrite that fails leaves
        # the old registration and no partial file beside it.
        mkdir durable
        printf '{"agentName":"vov-2","workFolder":"/var/lib/homelab-host-runners/vov-2/work"}' >durable/.runner
        cat >record.py <<'EOF'
        import os, runpy, stat, sys

        calls = []
        fsync, replace = os.fsync, os.replace
        def record_fsync(descriptor):
            calls.append("directory" if stat.S_ISDIR(os.fstat(descriptor).st_mode) else "file")
            fsync(descriptor)
        def record_replace(source, target):
            calls.append("replace")
            if os.environ.get("FAIL_REPLACE"):
                raise OSError("replace failed")
            replace(source, target)
        os.fsync, os.replace = record_fsync, record_replace
        sys.argv = sys.argv[1:]
        try:
            runpy.run_path(sys.argv[0], run_name="__main__")
        finally:
            print(" ".join(calls))
        EOF
        cp durable/.runner original.runner
        if FAIL_REPLACE=1 ${pkgs.python3}/bin/python3 record.py ${workFolder} durable/.runner "$PWD/durable/work" >failed.out 2>&1; then
          echo "a failed replace was reported as success" >&2
          exit 1
        fi
        cmp durable/.runner original.runner
        test "$(ls -A durable)" = .runner
        ${pkgs.python3}/bin/python3 record.py ${workFolder} durable/.runner "$PWD/durable/work" >durable.out
        test "$(/usr/bin/tail -n 1 durable.out)" = "file replace directory"
        test "$(ls -A durable)" = .runner

        # The runners' secrets file holds only the declared files' keys, so
        # nothing undeclared rides along in it.
        ${pkgs.yq-go}/bin/yq -o=json 'del(.sops)' ${runners.secretsFile} \
          | ${pkgs.jq}/bin/jq -e --argjson expected ${lib.escapeShellArg secretKeys} \
            '[paths(scalars) | map(tostring) | join("/")] | sort == $expected'

        # Pruning runs daily and at load, started by launchd as the runner user.
        /usr/bin/plutil -lint ${prunePlist}
        test "$(/usr/bin/plutil -extract UserName raw -o - ${prunePlist})" = _hostrunner
        test "$(/usr/bin/plutil -extract GroupName raw -o - ${prunePlist})" = _hostrunner
        test "$(/usr/bin/plutil -extract StartInterval raw -o - ${prunePlist})" = 86400
        test "$(/usr/bin/plutil -extract RunAtLoad raw -o - ${prunePlist})" = true
        /usr/bin/grep -q homelab-host-runners-prune-logged ${prunePlist}
        /usr/bin/grep -q 'RUNNER_ALLOW_RUNASROOT=1' ${register}/bin/homelab-host-runners-register
        /usr/bin/grep -q -- '--disableupdate --no-default-labels' ${register}/bin/homelab-host-runners-register

        # Pruning drops old runner logs and old cache entries no checkout
        # names, and keeps everything else.
        keep=$(printf 'a%.0s' {1..64}) drop=$(printf 'b%.0s' {1..64}) fresh=$(printf 'c%.0s' {1..64})
        runners="$PWD/runners" cache="$PWD/cache"
        diag="$runners/vov-1/_diag" otherDiag="$runners/vov-2/_diag"
        mkdir -p "$diag" "$otherDiag" "$runners/vov-1/work/vov/vov" "$cache/placed"
        printf 'sha256 = "%s"\n' "$keep" >"$runners/vov-1/work/vov/vov/build-inputs.toml"
        touch "$diag/new.log" "$cache/placed/new" "$cache/.lock" "$cache/notes"
        touch -t 202001010000 "$diag/old.log" "$otherDiag/old.log" "$cache/placed/old"
        for hash in "$keep" "$drop" "$fresh"; do
          mkdir "$cache/$hash"
          touch "$cache/$hash/model" "$cache/$hash.stamp"
        done
        touch -t 202001010000 "$cache/$keep" "$cache/$keep.stamp" "$cache/$drop" "$cache/$drop.stamp" "$cache/notes"
        ${prune} "$runners" "$cache"
        test -e "$diag/new.log"
        test ! -e "$diag/old.log"
        test ! -e "$otherDiag/old.log"
        test -d "$cache/$keep"
        test -e "$cache/$keep.stamp"
        test ! -e "$cache/$drop"
        test ! -e "$cache/$drop.stamp"
        test -d "$cache/$fresh"
        test -e "$cache/$fresh.stamp"
        test -e "$cache/placed/new"
        test ! -e "$cache/placed/old"
        test -e "$cache/.lock"
        test -e "$cache/notes"

        # A fetch holding the cache's lock means nothing in the cache is pruned,
        # and pruning says so and tries again next time.
        mkdir "$cache/$drop"
        touch -t 202001010000 "$cache/$drop"
        /usr/bin/lockf -k "$cache/.lock" ${prune} "$runners" "$cache" >locked.out
        /usr/bin/grep -q 'in use; pruning it next time' locked.out
        test -d "$cache/$drop"
        touch "$out"
      '';
    host-runner-egress =
      let
        lib = pkgs.lib;
        book = self.darwinConfigurations.homelab-macbook.config;
        rules = book.system.build.hostRunnerEgressRules;
        # pfctl as far as the egress script uses it, keeping its state in $PFSTUB.
        pfctl = pkgs.writeShellScript "pfctl-stub" ''
          printf '%s\n' "$*" >>"$PFSTUB/calls"
          case "$*" in
            "-q -a com.apple/400.homelab-hostrunner -f "*) cat "$5" >"$PFSTUB/anchor" ;;
            "-q -f $PFSTUB/pf.conf") touch "$PFSTUB/stock" ;;
            "-s info") [ -e "$PFSTUB/enabled" ] && echo "Status: Enabled for 0 days" || echo "Status: Disabled" ;;
            "-E") touch "$PFSTUB/enabled"; printf 'pf enabled\nToken : 1234\n' >&2 ;;
            "-s rules")
              if [ -e "$PFSTUB/stock" ]; then echo 'anchor "com.apple/*" all'
              elif [ -e "$PFSTUB/custom" ]; then echo 'pass all flags S/SA keep state'
              fi ;;
            "-a com.apple/400.homelab-hostrunner -s rules") [ -e "$PFSTUB/anchor" ] && /sbin/pfctl -q -n -v -a x -f "$PFSTUB/anchor" 2>/dev/null ;;
          esac
          true
        '';
        egress = book.system.build.hostRunnerEgress {
          inherit pfctl;
          tokenFile = ''"$PFSTUB/token"'';
          pfConf = ''"$PFSTUB/pf.conf"'';
        };
        plist =
          pkgs.writeText "homelab-hostrunner-egress.plist"
            book.environment.launchDaemons."org.nixos.homelab-hostrunner-egress.plist".text;
        start = book.launchd.daemons.homelab-host-runner-homelab-macbook-vov-1.command;
      in
      pkgs.runCommand "homelab-host-runner-egress-check" { } ''
        /sbin/pfctl -q -n -v -a com.apple/400.homelab-hostrunner -f ${rules} 2>/dev/null >parsed
        cat parsed
        # The blocked ranges, as pf reads them.
        /usr/bin/grep -qxF 'table <homelab_hostrunner_private> const { 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 fc00::/7 fe80::/10 }' parsed
        /usr/bin/grep -qxF 'block return out quick proto tcp from any to <homelab_hostrunner_private> user = 453' parsed
        /usr/bin/grep -qxF 'block return out quick proto udp from any to <homelab_hostrunner_private> user = 453' parsed
        /usr/bin/grep -qxF 'block return in quick on lo0 proto tcp all user != 453 tagged HOMELAB_HOSTRUNNER' parsed
        # DNS reaches the declared resolvers only, and localhost keeps no state.
        /usr/bin/grep -qxF 'table <homelab_hostrunner_resolvers> const { 192.168.0.1 100.100.100.100 fd7a:115c:a1e0::53 }' parsed
        /usr/bin/grep -qxF 'pass out quick proto udp from any to <homelab_hostrunner_resolvers> port = 53 user = 453 keep state' parsed
        test "$(/usr/bin/grep -c 'port = 53' parsed)" = 2
        test "$(/usr/bin/grep -c '<homelab_hostrunner_resolvers> port = 53' parsed)" = 2
        /usr/bin/grep -qxF 'pass out quick on lo0 proto tcp all user = 453 no state tag HOMELAB_HOSTRUNNER' parsed
        # Every rule names the runner user, so nothing else on the host matches one.
        test "$(/usr/bin/grep -v '^table ' parsed | /usr/bin/grep -cv -e 'user = 453' -e 'user != 453 tagged HOMELAB_HOSTRUNNER')" = 0

        /usr/bin/plutil -lint ${plist}
        test "$(/usr/bin/plutil -extract RunAtLoad raw -o - ${plist})" = true
        # It puts the rules back every minute, not only at boot and activation.
        test "$(/usr/bin/plutil -extract StartInterval raw -o - ${plist})" = 60
        if /usr/bin/plutil -extract UserName raw -o - ${plist} >/dev/null 2>&1; then exit 1; fi
        # A runner starts only once the rules are in force.
        gate='^ *if ! /nix/store/[^ ]*-homelab-hostrunner-egress verify; then$'
        /usr/bin/grep -q "$gate" ${start}
        test "$(/usr/bin/grep -n "$gate" ${start} | cut -d: -f1)" -lt "$(/usr/bin/grep -n 'launchctl asuser' ${start} | cut -d: -f1)"

        export PFSTUB=$PWD/pf
        mkdir "$PFSTUB"
        touch "$PFSTUB/stock"
        if ${egress} verify; then echo "verify passed with no rules loaded" >&2; exit 1; fi
        # Loading installs the rules, enables pf and keeps the enable token.
        ${egress} load
        test "$(cat "$PFSTUB/token")" = 1234
        cmp "$PFSTUB/anchor" ${rules}
        ${egress} verify
        # Loading again holds no second reference.
        ${egress} load
        test "$(/usr/bin/grep -cx -- -E "$PFSTUB/calls")" = 1
        # pf enabled by something else still gets a reference of our own.
        rm "$PFSTUB/token"
        ${egress} load
        test "$(/usr/bin/grep -cx -- -E "$PFSTUB/calls")" = 2
        # Verify fails when pf is off or the stock anchor point is gone, and
        # the next load puts pf back on.
        rm "$PFSTUB/enabled"
        if ${egress} verify; then exit 1; fi
        ${egress} load
        ${egress} verify
        rm "$PFSTUB/stock"
        if ${egress} verify; then exit 1; fi
        # With no main ruleset loaded (a boot before com.apple.pfctl ran), load
        # loads /etc/pf.conf itself, so the anchor point exists.
        test "$(/usr/bin/grep -c -- "-q -f $PFSTUB/pf.conf" "$PFSTUB/calls")" = 0
        ${egress} load
        test "$(/usr/bin/grep -cx -- "-q -f $PFSTUB/pf.conf" "$PFSTUB/calls")" = 1
        ${egress} verify
        # A main ruleset someone else loaded is never replaced.
        rm "$PFSTUB/stock"
        touch "$PFSTUB/custom"
        if ${egress} load; then exit 1; fi
        test "$(/usr/bin/grep -cx -- "-q -f $PFSTUB/pf.conf" "$PFSTUB/calls")" = 1
        touch "$out"
      '';
    release-runner =
      let
        lib = pkgs.lib;
        book = self.darwinConfigurations.homelab-macbook.config;
        release = book.homelab.releaseRunner;
        account = book.users.users._vovrelease;
        userSecrets = readableBy "_vovrelease" book.sops.secrets;
        fileSecrets = lib.filterAttrs (_: secret: secret.sopsFile == release.secretsFile) book.sops.secrets;
        secretKeys = builtins.toJSON (
          lib.sort (a: b: a < b) (
            map (name: "release-runner/files/${name}") (builtins.attrValues release.secretFiles)
          )
        );
        plist =
          pkgs.writeText "homelab-release-runner.plist"
            book.environment.launchDaemons."org.nixos.homelab-release-runner.plist".text;
        prunePlist =
          pkgs.writeText "homelab-release-runner-prune.plist"
            book.environment.launchDaemons."org.nixos.homelab-release-runner-prune.plist".text;
        start = book.system.build.releaseRunnerStart;
        register = lib.findFirst (
          package: (package.name or "") == "homelab-release-runner-register"
        ) (throw "homelab-release-runner-register is not installed") book.environment.systemPackages;
        # security as far as the keychain script uses it: it records its
        # arguments and, under -i, the one command it reads, and knows the
        # keychain's password once it was made.
        security = pkgs.writeShellScript "security-stub" ''
          printf '%s\n' "$*" >>"$STUB/argv"
          [ "$1" = -i ] || exit 0
          command="$(cat)"
          printf '%s\n' "$command" >>"$STUB/stdin"
          echo "security> $command"
          keychain="$HOME/Library/Keychains/vov-release.keychain-db"
          case "$command" in
            "create-keychain -p "*) printf '%s\n' "$command" >"$keychain" ;;
            "unlock-keychain -p "*) [ "unlock$(cut -c7- "$keychain")" = "$command" ] ;;
            "set-key-partition-list "*) [ -e "$STUB/keys" ] ;;
          esac
        '';
        hook = book.system.build.releaseRunnerJobStarted { inherit security; };
        ageKey = book.sops.secrets.release-runner-file-vov-ios-build-age-key.path;
      in
      assert account.uid == 454 && account.gid == 454 && account.isHidden;
      assert account.home == "/var/lib/_vovrelease" && account.shell == "/usr/bin/false";
      assert builtins.elem "_vovrelease" book.users.knownUsers;
      assert lib.hasInfix "_vovrelease must not be an administrator"
        book.system.activationScripts.preActivation.text;
      # The release user reads its two files and nothing else, and the host
      # runners' user, whose jobs come from pull requests, reads neither.
      assert
        userSecrets == [
          "release-runner-file-build-inputs-r2-read"
          "release-runner-file-vov-ios-build-age-key"
        ];
      assert builtins.attrNames fileSecrets == userSecrets;
      assert lib.all (name: book.sops.secrets.${name}.mode == "0400") userSecrets;
      assert !(lib.any (lib.hasPrefix "release-runner-") (readableBy "_hostrunner" book.sops.secrets));
      assert release.repository == "Virtual-Outfit-Vault/vov" && release.runnerGroup == "vov-testflight";
      assert release.labels == [ "vov-macos-release" ] && release.ref == "refs/heads/main";
      assert
        release.workflows == [
          ".github/workflows/testflight.yml"
          ".github/workflows/ios-build.yml"
        ];
      assert
        release.events == [
          "push"
          "schedule"
          "workflow_dispatch"
        ];
      assert release.environment == { VOV_SLOT = "3"; };
      # Its label is its own: no host runner, which takes pull requests, has it.
      assert lib.intersectLists release.labels book.homelab.hostRunners.labels == [ ];
      assert
        !(lib.any (runner: runner.environment.VOV_SLOT or null == "3") (
          builtins.attrValues book.homelab.hostRunners.runners
        ));
      pkgs.runCommand "homelab-release-runner-check" { } ''
        /usr/bin/plutil -lint ${plist}
        if /usr/bin/plutil -extract UserName raw -o - ${plist} >/dev/null 2>&1; then
          echo "${plist}: the root wrapper drops to _vovrelease itself" >&2
          exit 1
        fi
        test "$(/usr/bin/plutil -extract KeepAlive raw -o - ${plist})" = true

        # The runner runs as _vovrelease in its own launchd domain, with the
        # job-started hook, the slot and the paths of its two files. The hook's
        # path ends in .sh, as the runner refuses any other.
        /usr/bin/grep -q 'launchctl asuser 454 /usr/bin/sudo -u _vovrelease /usr/bin/env -i' ${start}
        /usr/bin/grep -q 'HOME=/var/lib/_vovrelease ' ${start}
        /usr/bin/grep -Eq 'ACTIONS_RUNNER_HOOK_JOB_STARTED=/nix/store/[^ ]+-homelab-release-runner-job-started\.sh ' ${start}
        /usr/bin/grep -q "SOPS_AGE_KEY_FILE=${ageKey}" ${start}
        /usr/bin/grep -q 'VOV_SLOT=3' ${start}
        # Root closes the user's home, which holds the keychain, before the
        # runner starts.
        /usr/bin/grep -qxF '/usr/sbin/chown _vovrelease:_vovrelease /var/lib/_vovrelease' ${start}
        /usr/bin/grep -qxF '/bin/chmod 0700 /var/lib/_vovrelease' ${start}
        # It joins the organization's runner group, never the repository's
        # default runners.
        /usr/bin/grep -q -- '--url https://github.com/Virtual-Outfit-Vault --runnergroup vov-testflight' ${register}/bin/homelab-release-runner-register
        /usr/bin/grep -q -- '--disableupdate --no-default-labels' ${register}/bin/homelab-release-runner-register
        /usr/bin/grep -q -- '--labels vov-macos-release ' ${register}/bin/homelab-release-runner-register

        /usr/bin/plutil -lint ${prunePlist}
        test "$(/usr/bin/plutil -extract UserName raw -o - ${prunePlist})" = _vovrelease
        test "$(/usr/bin/plutil -extract StartInterval raw -o - ${prunePlist})" = 86400

        # Its secrets file holds only the declared files' keys.
        ${pkgs.yq-go}/bin/yq -o=json 'del(.sops)' ${release.secretsFile} \
          | ${pkgs.jq}/bin/jq -e --argjson expected ${lib.escapeShellArg secretKeys} \
            '[paths(scalars) | map(tostring) | join("/")] | sort == $expected'

        export STUB=$PWD/stub HOME=$PWD/home
        mkdir -p "$STUB" "$HOME/Library"
        chmod 0700 "$HOME"
        job() {
          env -i HOME="$HOME" STUB="$STUB" PATH=/usr/bin:/bin "$@" ${hook} >"$TMPDIR/out" 2>&1
        }
        refused() {
          if job "$@"; then
            echo "the hook let through: $*" >&2
            exit 1
          fi
          /usr/bin/grep -qF '::error::this runner takes only push and schedule and workflow_dispatch of Virtual-Outfit-Vault/vov/.github/workflows/testflight.yml@refs/heads/main or Virtual-Outfit-Vault/vov/.github/workflows/ios-build.yml@refs/heads/main, not' "$TMPDIR/out"
        }

        # A pull request, a push to another branch or a tag, another ref or
        # repository, and a job with no event are refused before the keychain is
        # touched.
        main="GITHUB_REPOSITORY=Virtual-Outfit-Vault/vov"
        workflows=Virtual-Outfit-Vault/vov/.github/workflows
        testflight="GITHUB_WORKFLOW_REF=$workflows/testflight.yml@refs/heads/main"
        build="GITHUB_WORKFLOW_REF=$workflows/ios-build.yml@refs/heads/main"
        refused "$main" "$testflight" GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/1/merge
        refused "$main" "$testflight" GITHUB_EVENT_NAME=pull_request_target GITHUB_REF=refs/heads/main
        refused "$main" "$testflight" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/feature
        refused "$main" "$testflight" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/mainline
        refused "$main" "$testflight" GITHUB_EVENT_NAME=push GITHUB_REF=refs/tags/v1
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/testflight.yml@refs/heads/feature GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/feature
        refused GITHUB_REPOSITORY=Virtual-Outfit-Vault/other GITHUB_WORKFLOW_REF=Virtual-Outfit-Vault/other/.github/workflows/testflight.yml@refs/heads/main GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
        refused "$main" "$testflight" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/feature
        refused "$main" "$testflight" GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/mainline
        refused GITHUB_REPOSITORY=Virtual-Outfit-Vault/other "$testflight" GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main
        refused "$main" "$testflight" GITHUB_REF=refs/heads/main
        # So are main's other workflows, the testflight workflow called as a
        # reusable workflow (its jobs carry the caller's GITHUB_WORKFLOW_REF), the
        # file at another ref or in another repository, and a job naming none.
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/deploy.yml@refs/heads/main GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/deploy.yml@refs/heads/main GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/caller.yml@refs/heads/main GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/caller.yml@refs/heads/main GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/testflight.yml@refs/heads/feature GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=Virtual-Outfit-Vault/other/.github/workflows/testflight.yml@refs/heads/main GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main
        # The App Store build workflow is held to the same: main, by hand, in
        # vov, started from itself. pull_request_target runs on main's ref with a
        # pull request's event, and called as a reusable workflow its jobs carry
        # the caller's GITHUB_WORKFLOW_REF, even on main by hand.
        refused "$main" "$build" GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/1/merge
        refused "$main" "$build" GITHUB_EVENT_NAME=pull_request_target GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/caller.yml@refs/heads/main GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        refused "$main" "$build" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/feature
        refused "$main" "$build" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/feature
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/ios-build.yml@refs/heads/feature GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        refused GITHUB_REPOSITORY=Virtual-Outfit-Vault/other GITHUB_WORKFLOW_REF=Virtual-Outfit-Vault/other/.github/workflows/ios-build.yml@refs/heads/main GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_WORKFLOW_REF=$workflows/ios-build.yaml@refs/heads/main GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        refused "$main" GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main
        test ! -e "$STUB/argv"

        # A home anyone else can open fails the job before the keychain is
        # touched.
        chmod 0755 "$HOME"
        if job "$main" "$testflight" GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main; then
          echo "the hook ran with a home others can read" >&2
          exit 1
        fi
        /usr/bin/grep -qF "::error::$HOME must be mode 0700" "$TMPDIR/out"
        test ! -e "$STUB/argv"
        chmod 0700 "$HOME"

        # A scheduled run on main makes the keychain with a random password only
        # the user reads, unlocks it and makes it the default and only one; the
        # password never reaches an argument list.
        job "$main" "$testflight" GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main
        keychain="$HOME/Library/Keychains/vov-release.keychain-db"
        password="$(cat "$HOME/.vov-release-keychain-password")"
        test "${"$"}{#password}" = 64
        test "$(/usr/bin/stat -f %Lp "$HOME/.vov-release-keychain-password")" = 600
        if /usr/bin/grep -qF "$password" "$STUB/argv"; then
          echo "the keychain password reached security's arguments" >&2
          exit 1
        fi
        /usr/bin/grep -qxF "create-keychain -p $password $keychain" "$STUB/stdin"
        /usr/bin/grep -qxF "unlock-keychain -p $password $keychain" "$STUB/stdin"
        /usr/bin/grep -qxF "set-keychain-settings $keychain" "$STUB/argv"
        /usr/bin/grep -qxF "list-keychains -d user -s $keychain" "$STUB/argv"
        /usr/bin/grep -qxF "default-keychain -d user -s $keychain" "$STUB/argv"
        /usr/bin/grep -q 'no signing key in the keychain yet' "$TMPDIR/out"
        if /usr/bin/grep -q 'security>' "$TMPDIR/out"; then
          echo "security's output, which can carry its command, reached the job's log" >&2
          exit 1
        fi

        # A run started by hand reuses the keychain and its password, and lets
        # codesign at the keys Xcode added since.
        touch "$STUB/keys"
        job "$main" "$testflight" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        test "$(/usr/bin/grep -c '^create-keychain ' "$STUB/stdin")" = 1
        test "$(/usr/bin/grep -c '^unlock-keychain ' "$STUB/stdin")" = 2
        test "$(cat "$HOME/.vov-release-keychain-password")" = "$password"
        /usr/bin/grep -qxF "set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $password $keychain" "$STUB/stdin"
        if /usr/bin/grep -q 'no signing key' "$TMPDIR/out"; then exit 1; fi

        # A hand-started App Store build on main is let through to the same
        # keychain.
        job "$main" "$build" GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/main
        test "$(/usr/bin/grep -c '^create-keychain ' "$STUB/stdin")" = 1
        test "$(/usr/bin/grep -c '^unlock-keychain ' "$STUB/stdin")" = 3

        # So is the Staging build a merge to main starts.
        job "$main" "$testflight" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main
        test "$(/usr/bin/grep -c '^create-keychain ' "$STUB/stdin")" = 1
        test "$(/usr/bin/grep -c '^unlock-keychain ' "$STUB/stdin")" = 4

        # A keychain that won't unlock fails the job.
        echo wrong >"$HOME/.vov-release-keychain-password"
        if job "$main" "$testflight" GITHUB_EVENT_NAME=schedule GITHUB_REF=refs/heads/main; then
          echo "a keychain that did not unlock passed" >&2
          exit 1
        fi
        /usr/bin/grep -qF "::error::could not unlock $keychain" "$TMPDIR/out"
        if /usr/bin/grep -q 'security>' "$TMPDIR/out"; then exit 1; fi
        touch "$out"
      '';
    management-client = self.packages.${system}.homelab;
    host-operations = self.packages.${system}.homelab-host-ops;
    runner-tart = runnerTools.tart;
    runner-softnet = runnerTools.softnet;
    runner-controller = self.packages.${system}.homelab-runner;
    runner-process-survival =
      let
        runnerConfig =
          (self.darwinConfigurations.homelab-macbook.extendModules {
            modules = [
              ({ lib, ... }: {
                homelab.runners = {
                  enable = lib.mkForce true;
                  admissionEnabled = lib.mkForce false;
                  githubAppId = lib.mkForce "fixture";
                  image = lib.mkForce "ghcr.io/test/base@sha256:${lib.concatStrings (lib.replicate 64 "a")}";
                  repositories = lib.mkForce {
                    "test/repo" = {
                      repositoryId = 1;
                      installationId = 2;
                      runnerGroupId = 1;
                    };
                  };
                };
              })
            ];
          }).config;
        plist =
          pkgs.writeText "homelab-runner-process-survival.plist"
            runnerConfig.environment.launchDaemons."org.nixos.homelab-runner.plist".text;
        expectedCommand =
          "/bin/wait4path /nix/store && exec " + runnerConfig.launchd.daemons.homelab-runner.command;
      in
      pkgs.runCommand "homelab-runner-process-survival-check" { } ''
        test "$(/usr/bin/plutil -extract ProgramArguments.0 raw -o - '${plist}')" = /bin/sh
        test "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - '${plist}')" = -c
        test "$(/usr/bin/plutil -extract ProgramArguments.2 raw -o - '${plist}')" = ${pkgs.lib.escapeShellArg expectedCommand}
        test "$(/usr/bin/plutil -extract AbandonProcessGroup raw -o - '${plist}')" = true
        test "$(/usr/bin/plutil -extract KeepAlive raw -o - '${plist}')" = true
        test "$(/usr/bin/plutil -extract ThrottleInterval raw -o - '${plist}')" = 30
        test "$(/usr/bin/plutil -extract UserName raw -o - '${plist}')" = _runner
        test "$(/usr/bin/plutil -extract GroupName raw -o - '${plist}')" = _runner
        test "$(/usr/bin/plutil -extract StandardOutPath raw -o - '${plist}')" = /dev/null
        test "$(/usr/bin/plutil -extract StandardErrorPath raw -o - '${plist}')" = /dev/null
        touch "$out"
      '';
    activation-recovery =
      let
        lib = pkgs.lib;
        book = self.darwinConfigurations.homelab-macbook.config;
        script = book.system.activationScripts.script.text;
        accountsCheck = "${book.system.build.homelabAccountsCheck}";
        trap = "trap homelab_runner_release_hold EXIT";
        position =
          needle:
          builtins.stringLength (
            builtins.head (
              lib.splitString (builtins.unsafeDiscardStringContext needle) (
                builtins.unsafeDiscardStringContext script
              )
            )
          );
      in
      # One EXIT trap: a second would silently replace the hold release.
      assert
        builtins.filter (line: builtins.match "[[:space:]]*trap .*" line != null) (
          lib.splitString "\n" script
        ) == [ trap ];
      assert position accountsCheck < position trap;
      assert position trap < position "' drain --state-directory";
      assert position trap < position "' hold --state-directory";
      # Each hold and release names this activation's token file, so a release
      # leaves alone a hold another activation took over.
      assert
        let
          calls = builtins.filter (
            line: builtins.match ".*/bin/homelab-runner' (release|drain|hold) .*" line != null
          ) (lib.splitString "\n" script);
        in
        builtins.length calls == 4
        && builtins.all (lib.hasInfix ''--token-file "$homelab_runner_hold_token"'') calls;
      assert lib.hasInfix "homelab_runner_release_hold" book.system.activationScripts.postActivation.text;
      pkgs.runCommand "homelab-activation-recovery-check" { } ''
        stubs=$TMPDIR/stubs
        mkdir "$stubs"
        cat > "$stubs/id" <<'EOF'
        #!/bin/sh
        [ "$2" != "$MISSING" ]
        EOF
        cat > "$stubs/launchctl" <<'EOF'
        #!/bin/sh
        echo "$SESSION"
        EOF
        cat > "$stubs/dscl" <<'EOF'
        #!/bin/sh
        case "$2" in
          -read) echo "NFSHomeDirectory: /var/empty" ;;
          -change) [ "$FULL_DISK_ACCESS" = yes ] ;;
        esac
        EOF
        chmod +x "$stubs"/*
        run() {
          env -i PATH="$stubs:/bin" MISSING="$1" SESSION="$2" FULL_DISK_ACCESS="$3" \
            '${accountsCheck}' 2> "$TMPDIR/stderr"
        }
        run none Background no
        run _hostrunner Aqua no
        run _hostrunner Background yes
        if run _hostrunner Background no; then
          echo "a missing account without Full Disk Access passed" >&2
          exit 1
        fi
        grep -qF 'missing account(s): _hostrunner.' "$TMPDIR/stderr"
        grep -qxF '  sudo sysadminctl -addUser _hostrunner -UID 453 -GID 453 -home /var/lib/_hostrunner -shell /usr/bin/false' "$TMPDIR/stderr"
        grep -qxF '  sudo createhomedir -cu _hostrunner' "$TMPDIR/stderr"
        ! grep -qF _runner "$TMPDIR/stderr"
        touch "$out"
      '';
    macbook = self.darwinConfigurations.homelab-macbook.system;
    mac-mini = self.darwinConfigurations.homelab-mac-mini.system;
    # Compile dormant service paths without enabling them on either host.
    # This builds launchd scripts and runs their generated ShellCheck checks.
    macbook-containers =
      (self.darwinConfigurations.homelab-macbook.extendModules {
        specialArgs.reviewedHost = manifest.hosts.homelab-macbook // {
          services = [
            "bambuddy"
            "control-center"
            "hindsight"
            "cloudflared"
            "penpot"
            "home-assistant"
          ];
        };
        modules = [
          ({ lib, ... }: {
            homelab.containers.enable = lib.mkForce true;
            homelab.containers.services = lib.mkForce [
              "bambuddy"
              "control-center"
              "hindsight"
              "cloudflared"
              "penpot"
            ];
            # Compile only: validate the registry entry against its actual owner's
            # ciphertext, without provisioning that credential on the MacBook.
            sops.secrets."registry/config.json".sopsFile = ./secrets/homelab-mac-mini.sops.yaml;
            homelab.homeassistant.enable = true;
            # Compile only; this is not a claim about the MacBook's interface.
            homelab.homeassistant.bridgeInterface = "en0";
            homelab.backups.enable = true;
            homelab.updates.enable = lib.mkForce true;
            homelab.updates.stateful.enable = true;
          })
        ];
      }).system;
    compose =
      pkgs.runCommand "homelab-compose-check"
        {
          nativeBuildInputs = [
            pkgs.docker-compose
            pkgs.python3
          ];
        }
        ''
          python3 ${./scripts/check-compose.py} ${./services}
          touch "$out"
        '';
    sops-host-identity =
      pkgs.runCommand "homelab-sops-host-identity-check"
        {
          nativeBuildInputs = [
            pkgs.bash
            pkgs.age
            pkgs.sops
          ];
        }
        ''
          bash ${./scripts/check-sops.sh} ${self.packages.${system}.homelab}/bin/homelab-host
          touch "$out"
        '';
  };
  formatter.${system} = pkgs.nixfmt;
}
