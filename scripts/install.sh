#!/usr/bin/env bash
# Build Rise and install it on your iPhone (USB or Wi-Fi pairing).
# With a free Apple ID the install is valid for 7 days.
#
#   scripts/install.sh            build + install (reuses the cached profile, so the
#                                 expiry date does NOT move)
#   scripts/install.sh --renew    also get a fresh 7-day profile first
#   scripts/install.sh [--renew] <udid>
set -euo pipefail
cd "$(dirname "$0")/.."

RENEW=0
if [[ "${1:-}" == "--renew" ]]; then RENEW=1; shift; fi
DEVICE="${1:-}"
BUNDLE_ID="dev.nikitavoitik.rise"
TEAM="GKBPTA7C7X"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
STATE="$HOME/Library/Application Support/Rise"

if [[ -z "$DEVICE" ]]; then
  tmp=$(mktemp)
  xcrun devicectl list devices --json-output "$tmp" >/dev/null
  DEVICE=$(python3 -c '
import json,sys
d=json.load(open(sys.argv[1]))["result"]["devices"]
for x in d:
    hp=x.get("hardwareProperties",{})
    if hp.get("platform")=="iOS" and hp.get("reality")=="physical" and x.get("connectionProperties",{}).get("pairingState")=="paired":
        print(hp["udid"]); break
' "$tmp")
  rm -f "$tmp"
fi
[[ -n "$DEVICE" ]] || { echo "No paired iPhone found. Unlock it and connect via USB or the same Wi-Fi." >&2; exit 1; }

# Xcode reuses a cached team profile until it expires, so reinstalling alone
# doesn't restart the 7 days. Set Rise's cached profile aside to force a new one
# (put back if the build fails).
SET_ASIDE=""
if [[ $RENEW == 1 && -d "$PROFILES" ]]; then
  SET_ASIDE="$STATE/profiles-set-aside/$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$SET_ASIDE"
  for f in "$PROFILES"/*.mobileprovision; do
    [[ -e "$f" ]] || continue
    info=$(security cms -D -i "$f" 2>/dev/null) || continue
    name=$(plutil -extract Name raw - <<<"$info" 2>/dev/null || true)
    team=$(plutil -extract TeamIdentifier.0 raw - <<<"$info" 2>/dev/null || true)
    if [[ "$name" == "iOS Team Provisioning Profile: $BUNDLE_ID" && "$team" == "$TEAM" ]]; then
      mv "$f" "$SET_ASIDE/"
    fi
  done
  echo "Set aside $(ls "$SET_ASIDE" | wc -l | tr -d ' ') cached profile(s) in $SET_ASIDE"
fi
restore() {
  if [[ -n "$SET_ASIDE" ]]; then
    mv "$SET_ASIDE"/*.mobileprovision "$PROFILES/" 2>/dev/null || true
    echo "Build failed; restored the cached profile." >&2
  fi
}

command -v xcodegen >/dev/null && xcodegen generate --quiet

if ! xcodebuild build \
  -project Rise.xcodeproj -scheme Rise -configuration Release \
  -destination "id=$DEVICE" -derivedDataPath build/device \
  -allowProvisioningUpdates -quiet; then
  restore
  exit 1
fi

APP=build/device/Build/Products/Release-iphoneos/Rise.app
xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null
EXPIRY=$(security cms -D -i "$APP/embedded.mobileprovision" | plutil -extract ExpirationDate raw -)
mkdir -p "$STATE"
echo "$EXPIRY" > "$STATE/installed-expiry"
echo "Installed. Signature valid until: $EXPIRY"
