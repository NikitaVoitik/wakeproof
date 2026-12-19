#!/usr/bin/env bash
# Run every 10 minutes by launchd (see scripts/setup-auto-reinstall.sh).
#
# Renews the 7-day free signature of every app in APPS (Rise, Ferro, Bicing) without you
# thinking about it: once an install has RENEW_DAYS or less left, it waits until
# the iPhone has been reachable from this Mac (same Wi-Fi or cable) for
# NEAR_MINUTES in a row, then rebuilds with a fresh profile and reinstalls. Outside
# that window it only reads local files, so it costs nothing and never talks to
# the phone.
#
# Never runs during QUIET_HOURS (when alarms usually ring) so it can't swap Rise
# out from under a wake-up mission.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
STATE="$HOME/Library/Application Support/Rise"   # shared log + presence timer
LOG="$STATE/auto-reinstall.log"
RENEW_DAYS="${RISE_RENEW_DAYS:-3}"
NEAR_MINUTES="${RISE_NEAR_MINUTES:-30}"
QUIET_HOURS="${RISE_QUIET_HOURS:-4-11}"   # local hours [start, end)
RETRY_MINUTES=120
mkdir -p "$STATE"

# name | state dir (holds installed-expiry, last-attempt) | install script,
# run as: <script> --renew <udid>. It must write <state dir>/installed-expiry.
APPS=(
  "Rise|$STATE|$REPO/scripts/install.sh"
  "Ferro|$HOME/Library/Application Support/Ferro|$HOME/Projects/personal/ferro-ios-build/app/scripts/ios-install.sh"
  "Bicing|$HOME/Library/Application Support/Bicing|$HOME/Projects/personal/bicing-ios-build/app/scripts/ios-install.sh"
)

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }
notify() { osascript -e "display notification \"$2\" with title \"$1\"" >/dev/null 2>&1 || true; }
expiry_of() {   # seconds since epoch; 0 when unknown (treated as due)
  local f="$1/installed-expiry"
  [[ -f "$f" ]] || { echo 0; return; }
  date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$(cat "$f")" +%s 2>/dev/null || echo 0
}
now=$(date +%s)

# 1. Which installs run out within RENEW_DAYS? (Skips an app whose script is missing.)
due=(); soonest=""
for entry in "${APPS[@]}"; do
  IFS='|' read -r name dir script <<<"$entry"
  [[ -f "$script" ]] || continue
  left=$(( $(expiry_of "$dir") - now ))
  if (( left <= RENEW_DAYS * 86400 )); then
    due+=("$entry")
    if [[ -z "$soonest" ]] || (( left < soonest )); then soonest=$left; fi
  fi
done
if (( ${#due[@]} == 0 )); then
  rm -f "$STATE/near-since"
  exit 0
fi

# 2. Not while alarms are likely ringing.
hour=$((10#$(date +%H)))
q_start=${QUIET_HOURS%-*}; q_end=${QUIET_HOURS#*-}
if (( hour >= q_start && hour < q_end )); then exit 0; fi

# 3. Back off after a failed attempt (per app).
ready=()
for entry in "${due[@]}"; do
  IFS='|' read -r name dir script <<<"$entry"
  if [[ -f "$dir/last-attempt" ]] && (( now - $(cat "$dir/last-attempt") < RETRY_MINUTES * 60 )); then continue; fi
  ready+=("$entry")
done
(( ${#ready[@]} > 0 )) || exit 0

# 4. Is the iPhone near (reachable over Wi-Fi or cable) right now?
tmp=$(mktemp)
xcrun devicectl list devices --json-output "$tmp" >/dev/null 2>&1
udid=$(python3 -c '
import json,sys
try: d=json.load(open(sys.argv[1]))["result"]["devices"]
except Exception: sys.exit()
for x in d:
    hp=x.get("hardwareProperties",{}); cp=x.get("connectionProperties",{})
    if hp.get("platform")=="iOS" and hp.get("reality")=="physical" and cp.get("pairingState")=="paired" and cp.get("transportType"):
        print(hp["udid"]); break
' "$tmp")
rm -f "$tmp"
near=0
if [[ -n "$udid" ]] && xcrun devicectl device info details --device "$udid" --timeout 20 --json-output /dev/null >/dev/null 2>&1; then
  near=1
fi
if (( near == 0 )); then
  [[ -f "$STATE/near-since" ]] && log "iPhone left; presence timer reset"
  rm -f "$STATE/near-since"
  exit 0
fi
[[ -f "$STATE/near-since" ]] || { echo "$now" > "$STATE/near-since"; log "iPhone nearby; waiting ${NEAR_MINUTES} min (soonest expires in $((soonest / 3600)) h)"; }
since=$(cat "$STATE/near-since")
if (( now - since < NEAR_MINUTES * 60 )); then exit 0; fi

# 5. Not while the screen is locked: xcodebuild can't read Xcode's sign-in from the
# keychain then, and Xcode reacts by deleting the account. Wait for the next unlock.
if /usr/sbin/ioreg -n Root -d1 2>/dev/null | grep -q '"CGSSessionScreenIsLocked"=Yes'; then exit 0; fi

# 6. Renew, one app at a time.
failed=0
for entry in "${ready[@]}"; do
  IFS='|' read -r name dir script <<<"$entry"
  mkdir -p "$dir"
  echo "$now" > "$dir/last-attempt"
  log "$name: renewing (expires in $(( ($(expiry_of "$dir") - now) / 3600 )) h, nearby for $(((now - since) / 60)) min)"
  if out=$(/bin/bash "$script" --renew "$udid" 2>&1); then
    log "$out"
    rm -f "$dir/last-attempt"
    notify "$name" "Reinstalled on your iPhone. Valid until $(cat "$dir/installed-expiry")."
  else
    failed=1
    log "$name FAILED: $out"
    notify "$name" "Couldn't renew $name automatically. Run $script --renew (log: $LOG)."
  fi
done
(( failed )) || rm -f "$STATE/near-since"
