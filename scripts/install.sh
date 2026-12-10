#!/bin/bash
# Baut Stapelwart, legt ~/Applications/Stapelwart.app an, signiert stabil und (re)startet den LaunchAgent.
# Signiert wird nur mit dem Zertifikat "Stapelwart lokal"; fehlt es, legt das Skript es an (einmaliger
# Passwortdialog). Eine ad-hoc-Signatur ist ausgeschlossen: sie ändert mit jedem Neubau die Signatur
# und kostet die Bedienungshilfen-Freigabe.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=$HOME/Applications/Stapelwart.app
PLIST=$HOME/Library/LaunchAgents/local.stapelwart.plist
LABEL=local.stapelwart

if ! security find-identity -v -p codesigning 2>/dev/null | grep -q '"Stapelwart lokal"'; then
  scripts/make-cert.sh
fi
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q '"Stapelwart lokal"'; then
  echo "FEHLER: Zertifikat 'Stapelwart lokal' ließe sich nicht anlegen – Installation abgebrochen." >&2
  exit 1
fi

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

codesign --force --identifier "$LABEL" -s "Stapelwart lokal" "$APP"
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

# Nach dem Neubau ist die Signatur eine neue: Die Code-Signatur-Prüfung kann den ersten Start
# abweisen („Launch Constraint Violation", zu sehen in ~/Library/Logs/DiagnosticReports),
# launchd versucht es mit immer längeren Pausen wieder. Ein Prozess, der 3 Sekunden überlebt,
# hat die Prüfung hinter sich – sonst hilft hier ein Neuaufbau des Jobs; mehrere Instanzen
# (nicht beobachtete Überbleibsel von launchd-Retrys) werden abgeräumt, damit genau einer verwaltet.
# Kickstart allein hat einen festgefahrenen Job dabei nicht immer gelöst – bootout verwirft
# die Zustands cache von launchd gleich mit (2026-12-10: der Dienst startete erst danach wieder).
BIN=$APP/Contents/MacOS/stapelwart
rebuild_job() {
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  sleep 1
  launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || true
}
for _ in {1..10}; do
  sleep 3
  pids=$(pgrep -f "$BIN" || true)
  n=$(printf '%s\n' "$pids" | grep -c . || true)
  case $n in
    1) echo "läuft (PID $pids)"; exit 0 ;;
    0) rebuild_job ;;
    *) kill $pids 2>/dev/null || true; sleep 1
       rebuild_job ;;
  esac
done
echo "WARNUNG: Der Dienst startet nicht – die Signaturprüfung nach dem Neubau braucht" >&2
echo "WARNUNG: manchmal ein paar Minuten. Später prüfen mit:" >&2
echo "WARNUNG:   launchctl kickstart -k gui/$(id -u)/$LABEL && pgrep -fl stapelwart" >&2
exit 1
