#!/bin/bash
# Rebuilds Carrel from main on GitHub and installs it on the iPad, so the free account's 7-day profile never runs out.
# A copy of Margin's tools/reinstall.sh. Run daily by launchd. When the iPad can't be reached (it needs the cable, or a
# network where the Mac can see it) it fails quietly, until 2 days or less are left: then it notifies.
# `tools/reinstall.sh --install` (run from the repository) copies this script, app/Local.xcconfig and clones of Carrel
# and Margin (side by side, as the build needs) to ~/.local/state/carrel/ and writes the launchd job, which runs that
# copy: launchd may not read the Downloads folder. Run --install again after changing this script or Local.xcconfig.
# The iPad's UDID goes in ~/.config/carrel/device (--install copies Margin's if there is none).
set -uo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin
CONF=~/.config/carrel STATE=~/.local/state/carrel
SRC=$STATE/src/Carrel MSRC=$STATE/src/Margin
APP=$SRC/app/build.noindex/Build/Products/Release-iphoneos/Carrel.app
PLIST=~/Library/LaunchAgents/app.carrel.reinstall.plist
mkdir -p "$CONF" "$STATE/src"

if [ "${1:-}" = --install ]; then   # daily at 11:20 (Margin's runs at 11:00); launchd runs a time missed in sleep on wake
  REPO=$(cd "$(dirname "$0")/.." && pwd)
  cp "$0" "$STATE/reinstall.sh" && cp "$REPO/app/Local.xcconfig" "$CONF/" || exit 1
  [ -f "$CONF/device" ] || cp ~/.config/margin/device "$CONF/" || exit 1
  [ -d "$SRC" ] || git clone -q "$(git -C "$REPO" remote get-url origin)" "$SRC" || exit 1
  [ -d "$MSRC" ] || git clone -q "$(git -C "$REPO/../Margin" remote get-url origin)" "$MSRC" || exit 1
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>app.carrel.reinstall</string>
  <key>ProgramArguments</key><array><string>$STATE/reinstall.sh</string></array>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>11</integer><key>Minute</key><integer>20</integer></dict>
  <key>StandardOutPath</key><string>$STATE/launchd.log</string>
  <key>StandardErrorPath</key><string>$STATE/launchd.log</string>
</dict></plist>
EOF
  launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "launchd job installed: daily at 11:20"
  exit
fi

log() { echo "$(date '+%F %T') $*" >> "$STATE/reinstall.log"; }
secs() { TZ=UTC date -j -f %Y-%m-%dT%H:%M:%SZ "$1" +%s; }   # a profile's ExpirationDate
days_left() { local e; e=$(cat "$STATE/expiry" 2>/dev/null) && echo $(( ($(secs "$e") - $(date +%s)) / 86400 )) || echo 0; }
fail() {
  local left; left=$(days_left)
  log "failed ($left days left): $1"
  if [ "$left" -le 2 ]; then
    osascript -e "display notification \"$1\" with title \"Carrel expires in $left day$([ "$left" = 1 ] || echo s)\" subtitle \"The weekly reinstall failed\""
  fi
  exit 1
}
profile() { security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract "$1" raw - 2>/dev/null; }
build() {
  (cd "$SRC" && xcodegen -s app/project.yml && xcodebuild -project app/Carrel.xcodeproj -scheme Carrel \
    -destination generic/platform=iOS -configuration Release -allowProvisioningUpdates -derivedDataPath app/build.noindex build) \
    >> "$STATE/build.log" 2>&1
}

DEVICE=$(cat "$CONF/device" 2>/dev/null) || fail "No iPad set: put its UDID in ~/.config/carrel/device"
# The Mac can miss a device for a few seconds, so look up to 5 times.
for try in 1 2 3 4 5; do
  xcrun devicectl list devices 2>/dev/null | grep "$DEVICE" | grep -qwE "connected|available" && break
  [ $try = 5 ] && fail "The iPad was not reachable: plug in the cable, or join a network where the Mac can see it"
  sleep 5
done

# Build main as pushed, never half-done work in the repositories' own folders. Carrel compiles Margin's files too.
for d in "$SRC" "$MSRC"; do
  git -C "$d" fetch -q origin && git -C "$d" checkout -q --detach origin/main || fail "Could not fetch main from GitHub"
done
cp "$CONF/Local.xcconfig" "$SRC/app/" || fail "Local.xcconfig is missing: run tools/reinstall.sh --install"

build || fail "The build failed (see ~/.local/state/carrel/build.log)"
# Xcode may reuse a profile made days ago: delete it and build again, so each install gets the full 7 days.
if [ $(( $(secs "$(profile ExpirationDate)") - $(date +%s) )) -lt $((6 * 86400)) ]; then
  log "profile $(profile UUID) expires $(profile ExpirationDate): making a new one"
  rm -f ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/"$(profile UUID)".mobileprovision
  build || fail "The build failed (see ~/.local/state/carrel/build.log)"
fi
expiry=$(profile ExpirationDate)
# On weak Wi-Fi most tries fail at once and a later one goes through, so try up to 6 times.
for try in 1 2 3 4 5 6; do
  xcrun devicectl device install app --device "$DEVICE" "$APP" --timeout 120 >> "$STATE/build.log" 2>&1 && break
  [ $try = 6 ] && fail "Installing failed 6 times: move the iPad closer to the router (see ~/.local/state/carrel/build.log)"
  sleep 5
done
echo "$expiry" > "$STATE/expiry"
log "installed main $(git -C "$SRC" rev-parse --short HEAD) (Margin $(git -C "$MSRC" rev-parse --short HEAD)); the app now runs until $expiry"
