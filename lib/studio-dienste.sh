#!/usr/bin/env bash
# Starts Leander's LaunchAgents on the Mac Studio (T3 Code, Oleander bridge,
# ccswap auto-switch, agent-home sync, devsrv reaper) when no desktop session
# of his is logged in there. LaunchAgents load only into a desktop (gui)
# session; without one (after a reboot or a logout) nothing runs. This loads
# Background copies of them into the user domain instead, which works over SSH.
# Idempotent: agents already running in either domain are left alone.
# Called by studio-link.sh; by hand: lib/studio-dienste.sh
set -euo pipefail
ssh -o BatchMode=yes -o ConnectTimeout=20 studio '
uid=$(id -u); bg=$HOME/Library/LaunchAgents-background; mkdir -p "$bg"
started=0
for f in "$HOME"/Library/LaunchAgents/*.plist; do
  label=$(plutil -extract Label raw "$f" 2>/dev/null) || continue
  launchctl print "gui/$uid/$label" >/dev/null 2>&1 && continue
  launchctl print "user/$uid/$label" >/dev/null 2>&1 && continue
  cp "$f" "$bg/$label.plist"
  plutil -replace LimitLoadToSessionType -string Background "$bg/$label.plist"
  if launchctl bootstrap "user/$uid" "$bg/$label.plist" 2>/dev/null; then
    echo "studio-dienste: started $label (background)"; started=$((started+1))
  else
    echo "studio-dienste: could not start $label" >&2
  fi
done
[ "$started" -gt 0 ] || echo "studio-dienste: all agents running."
'
