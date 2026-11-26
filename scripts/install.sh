#!/bin/bash
# Baut Stapelwart, legt ~/Applications/Stapelwart.app an, signiert stabil und (re)startet den LaunchAgent.
# Signatur mit "Stapelwart lokal" (scripts/make-cert.sh), sonst ad hoc – dann verliert jeder Neubau
# die Bedienungshilfen-Freigabe.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=$HOME/Applications/Stapelwart.app
PLIST=$HOME/Library/LaunchAgents/local.stapelwart.plist
LABEL=local.stapelwart

swift build -c release --product stapelwart
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/stapelwart "$APP/Contents/MacOS/stapelwart"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat >"$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$LABEL</string>
  <key>CFBundleName</key><string>Stapelwart</string>
  <key>CFBundleExecutable</key><string>stapelwart</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PL

if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"Stapelwart lokal\""; then
  codesign --force --identifier "$LABEL" -s "Stapelwart lokal" "$APP"
else
  echo "WARNUNG: Zertifikat 'Stapelwart lokal' fehlt (scripts/make-cert.sh) – signiere ad hoc." >&2
  codesign --force --identifier "$LABEL" -s - "$APP"
fi
codesign -dvv "$APP" 2>&1 | grep -E 'Identifier|Authority|Signature=' || true

mkdir -p "$(dirname "$PLIST")"
cat >"$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/stapelwart</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardErrorPath</key><string>$HOME/.cache/stapelwart.err.log</string>
</dict></plist>
PL

if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
  launchctl kickstart -k "gui/$(id -u)/$LABEL" && echo "neu gestartet"
else
  launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "gestartet"
fi
