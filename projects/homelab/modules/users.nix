{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Determinate Nix uses GID 350 and build UIDs starting at 351.
  # 452 is taken: the retired Beszel agent's _monitor account is still on both Macs.
  accounts = {
    _containers = 450;
    _runner = 451;
  }
  // lib.optionalAttrs config.homelab.hostRunners.enable { _hostrunner = 453; }
  // lib.optionalAttrs config.homelab.releaseRunner.enable { _vovrelease = 454; };
  managedUsers = lib.genAttrs config.users.knownUsers (name: config.users.users.${name}.uid);
  checkIdentity = entry: field: name: id: ''
    /usr/bin/dscl . -list /${entry} ${field} | /usr/bin/awk '$2 == ${toString id} && $1 != "${name}" { bad=1 } END { exit bad }' || {
      echo '${name} numeric ID collision; refusing activation.' >&2; exit 1;
    }
    existing=$(/usr/bin/dscl . -read /${entry}/${name} ${field} 2>/dev/null | /usr/bin/awk '{print $2}') || true
    if [ -n "$existing" ] && [ "$existing" != '${toString id}' ]; then
      echo '${name} existing ID mismatch; refusing activation.' >&2; exit 1
    fi
  '';
  # The account as nix-darwin's users step would create it.
  createAccount =
    name: id:
    let
      user = config.users.users.${name};
    in
    lib.concatMapStringsSep "\n" (command: "  sudo ${command}") [
      "dscl . -create /Groups/${name} PrimaryGroupID ${toString id}"
      "sysadminctl -addUser ${name} -UID ${toString id} -GID ${toString id} -home ${user.home} -shell ${user.shell}"
      "dscl . -create /Users/${name} IsHidden 1"
      "createhomedir -cu ${name}"
    ];
  # macOS creates accounts only for a process with Full Disk Access or in a desktop
  # session. Comin has neither, and nix-darwin's own refusal advises darwin-rebuild
  # over SSH, so name the missing accounts and the commands that create them.
  accountsCheck = pkgs.writeShellScript "homelab-accounts-check" ''
    missing=""
    commands=""
    ${lib.concatStrings (
      lib.mapAttrsToList (name: id: ''
        if ! id -u ${name} >/dev/null 2>&1; then
          missing="$missing ${name}"
          commands="$commands"${lib.escapeShellArg ("\n" + createAccount name id)}
        fi
      '') accounts
    )}
    [ -n "$missing" ] || exit 0
    [ "$(launchctl managername)" != Aqua ] || exit 0
    home=$(dscl . -read /Users/nobody NFSHomeDirectory)
    home=${"$"}{home#NFSHomeDirectory: }
    if dscl . -change /Users/nobody NFSHomeDirectory "$home" "$home" >/dev/null 2>&1; then
      exit 0
    fi
    echo "error: missing account(s):$missing. macOS lets only a desktop session or a process with Full Disk Access create accounts, and this activation has neither." >&2
    echo "Create them once in Terminal on the Mac's desktop (allow Terminal to administer the computer when asked):$commands" >&2
    echo "then retry the update: sudo launchctl kickstart -k system/org.nixos.comin" >&2
    exit 1
  '';
in
{
  system.build.homelabAccountsCheck = accountsCheck;
  users.knownUsers = builtins.attrNames accounts;
  users.knownGroups = builtins.attrNames accounts;
  users.groups = lib.mapAttrs (name: id: {
    gid = id;
    members = [ name ];
  }) accounts;
  users.users =
    lib.mapAttrs (name: id: {
      uid = id;
      gid = id;
      home = "/var/lib/${name}";
      createHome = true;
      isHidden = true;
      shell = "/usr/bin/false";
    }) accounts
    // {
      ${config.homelab.adminUser} = {
        uid = config.homelab.adminUID;
        home = "/Users/${config.homelab.adminUser}";
      };
    };
  # The accounts check runs before the runner drain, so a missing account fails
  # before waiting out a job. The identity guards cover every managed user,
  # including interactive accounts declared by a host.
  system.activationScripts.preActivation.text = lib.mkMerge [
    (lib.mkOrder 400 "${accountsCheck}")
    (lib.mkAfter (
      lib.concatStringsSep "\n" (lib.mapAttrsToList (checkIdentity "Groups" "PrimaryGroupID") accounts)
      + "\n"
      + lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: id: ''
          ${checkIdentity "Users" "UniqueID" name id}
          if /usr/sbin/dseditgroup -o checkmember -m ${name} admin 2>/dev/null | /usr/bin/grep -q '^yes'; then
            echo '${name} must not be an administrator.' >&2; exit 1
          fi
        '') managedUsers
      )
    ))
  ];
}
