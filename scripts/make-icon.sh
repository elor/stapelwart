#!/bin/bash
# Erzeugt Resources/AppIcon.icns aus docs/logo.svg (nach Änderungen am Logo erneut ausführen)
set -euo pipefail
cd "$(dirname "$0")/.."
python3 docs/logo.py >/dev/null
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swift scripts/make-icon.swift docs/logo.svg "$T" >/dev/null
mkdir -p Resources
iconutil -c icns "$T/AppIcon.iconset" -o Resources/AppIcon.icns
echo "Resources/AppIcon.icns"
