#!/usr/bin/env bash
set -euo pipefail

source_dir=$(cd "$(dirname "$0")" && pwd)
bundle_name="Control Center Mac Media"
label=co.worldwidewebb.control-center.mac-media
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/$bundle_name.app"
mkdir -p "$bundle/Contents/MacOS"
cp "$source_dir/Info.plist" "$bundle/Contents/Info.plist"
xcrun swiftc -O -swift-version 6 -parse-as-library -module-cache-path "$stage/modules" \
  "$source_dir/MacMedia.swift" -o "$bundle/Contents/MacOS/MacMedia"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"

if [[ ${1:-} == --build-only ]]; then
  ditto "$bundle" "${2:?Pass the path for the built .app}"
  exit
fi

app="$HOME/Applications/$bundle_name.app"
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
launchctl print "$domain" > /dev/null
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
python3 - "$stage/agent.plist" "$label" "$app/Contents/MacOS/MacMedia" << 'PY'
import plistlib
import sys

path, label, executable = sys.argv[1:]
with open(path, "wb") as output:
    plistlib.dump(
        {"Label": label, "ProgramArguments": [executable], "KeepAlive": True},
        output,
    )
PY
if launchctl print "$domain/$label" > /dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
ditto "$bundle" "$app"
codesign --verify --strict "$app"
install -m 644 "$stage/agent.plist" "$agent"
launchctl bootstrap "$domain" "$agent"
printf 'Installed %s\n' "$app"
