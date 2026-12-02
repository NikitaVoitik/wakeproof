#!/usr/bin/env bash
# Run every 10 minutes by launchd (see scripts/setup-auto-reinstall.sh).
#
# Renews Rise's 7-day free signature without you thinking about it: once the
# install has RENEW_DAYS or less left, it waits until the iPhone has been
# reachable from this Mac (same Wi-Fi or cable) for NEAR_MINUTES in a row, then
# rebuilds with a fresh profile and reinstalls. Outside that window it only reads
# a local file, so it costs nothing and never talks to the phone.
#
# Never runs during QUIET_HOURS (when alarms usually ring) so it can't swap the
# app out from under a wake-up mission.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
STATE="$HOME/Library/Application Support/Rise"
LOG="$STATE/auto-reinstall.log"
RENEW_DAYS="${RISE_RENEW_DAYS:-3}"
NEAR_MINUTES="${RISE_NEAR_MINUTES:-30}"
QUIET_HOURS="${RISE_QUIET_HOURS:-4-11}"   # local hours [start, end)
RETRY_MINUTES=120
mkdir -p "$STATE"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }
notify() { osascript -e "display notification \"$1\" with title \"Rise\"" >/dev/null 2>&1 || true; }
now=$(date +%s)

# 1. How long is the installed build still valid?
expiry_file="$STATE/installed-expiry"
if [[ -f "$expiry_file" ]]; then
  expiry=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$(cat "$expiry_file")" +%s 2>/dev/null || echo 0)
else
  expiry=0   # unknown: treat as due
fi
left=$(( expiry - now ))
if (( left > RENEW_DAYS * 86400 )); then
  rm -f "$STATE/near-since"
  exit 0
fi

# 2. Not while alarms are likely ringing.
hour=$((10#$(date +%H)))
q_start=${QUIET_HOURS%-*}; q_end=${QUIET_HOURS#*-}
if (( hour >= q_start && hour < q_end )); then exit 0; fi

# 3. Back off after a failed attempt.
if [[ -f "$STATE/last-attempt" ]] && (( now - $(cat "$STATE/last-attempt") < RETRY_MINUTES * 60 )); then exit 0; fi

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
[[ -f "$STATE/near-since" ]] || { echo "$now" > "$STATE/near-since"; log "iPhone nearby; waiting ${NEAR_MINUTES} min (expires in $((left / 3600)) h)"; }
since=$(cat "$STATE/near-since")
if (( now - since < NEAR_MINUTES * 60 )); then exit 0; fi

# 5. Renew.
echo "$now" > "$STATE/last-attempt"
log "Renewing (expires in $((left / 3600)) h, nearby for $(((now - since) / 60)) min)"
if out=$("$REPO/scripts/install.sh" --renew "$udid" 2>&1); then
  log "$out"
  rm -f "$STATE/last-attempt" "$STATE/near-since"
  notify "Reinstalled on your iPhone. Valid until $(cat "$expiry_file")."
else
  log "FAILED: $out"
  notify "Couldn't renew Rise automatically. Run scripts/install.sh --renew (log: $LOG)."
fi
