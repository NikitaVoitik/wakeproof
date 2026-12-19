#!/usr/bin/env bash
# Turn the automatic weekly renewal on or off.
#   scripts/setup-auto-reinstall.sh on | off | status
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="dev.nikitavoitik.rise.autoreinstall"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
STATE="$HOME/Library/Application Support/Rise"

case "${1:-status}" in
  on)
    mkdir -p "$HOME/Library/LaunchAgents" "$STATE"
    cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$REPO/scripts/auto-reinstall.sh</string></array>
  <key>StartInterval</key><integer>600</integer>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>StandardOutPath</key><string>$STATE/launchd.log</string>
  <key>StandardErrorPath</key><string>$STATE/launchd.log</string>
</dict>
</plist>
PLIST
    launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
    launchctl bootstrap "gui/$UID" "$PLIST"
    echo "On. Checks every 10 min; log: $STATE/auto-reinstall.log"
    ;;
  off)
    launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    echo "Off."
    ;;
  status)
    if launchctl print "gui/$UID/$LABEL" >/dev/null 2>&1; then echo "On"; else echo "Off"; fi
    [[ -f "$STATE/installed-expiry" ]] && echo "Rise valid until:  $(cat "$STATE/installed-expiry")"
    FERRO="$HOME/Library/Application Support/Ferro/installed-expiry"
    [[ -f "$FERRO" ]] && echo "Ferro valid until: $(cat "$FERRO")"
    BICING="$HOME/Library/Application Support/Bicing/installed-expiry"
    [[ -f "$BICING" ]] && echo "Bicing valid until: $(cat "$BICING")"
    [[ -f "$STATE/near-since" ]] && echo "iPhone nearby since: $(date -r "$(cat "$STATE/near-since")")"
    tail -n 5 "$STATE/auto-reinstall.log" 2>/dev/null || true
    ;;
  *) echo "usage: $0 on|off|status" >&2; exit 2 ;;
esac
