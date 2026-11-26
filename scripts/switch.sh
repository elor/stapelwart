#!/bin/bash
# Umstieg: skhd und yabai stoppen, Stapelwart starten. Rückweg: scripts/rollback.sh
set -u
PLIST=$HOME/Library/LaunchAgents/local.stapelwart.plist
skhd --stop-service 2>/dev/null; yabai --stop-service 2>/dev/null
launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || launchctl kickstart -k "gui/$(id -u)/local.stapelwart"
sleep 1; pgrep -lf 'Stapelwart.app' || echo "Stapelwart läuft nicht – siehe ~/.cache/stapelwart.err.log"
