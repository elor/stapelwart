#!/bin/bash
# Rückweg: Stapelwart stoppen, yabai und skhd wieder starten (Configs liegen unverändert)
launchctl bootout "gui/$(id -u)/local.stapelwart" 2>/dev/null
yabai --start-service; skhd --start-service
