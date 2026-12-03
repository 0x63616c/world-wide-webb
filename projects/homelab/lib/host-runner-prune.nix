# Prunes, as a runner user, what jobs leave behind: every runner's logs older
# than 14 days, and vov's build-input cache entries untouched for 30 days that no
# runner's checkout names, under the cache's own lock so never during a fetch.
# Checkouts and build output are left alone. Takes the runners' directory and
# the cache; shared by modules/host-runners.nix and modules/release-runner.nix.
{ pkgs }:
let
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
in
pkgs.writeShellScript "homelab-host-runner-prune" ''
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
''
