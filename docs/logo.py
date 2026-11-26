#!/usr/bin/env python3
"""Erzeugt docs/logo.svg: App-Symbol im macOS-Stil – drei Spalten (¼ | ½ | ¼) mit gestapelten
Fenstern auf blau-violettem Verlauf. Aufruf: python3 docs/logo.py"""
import os

S = 1024                      # Leinwand (macOS-Icon-Raster: Kachel 824 px, 100 px Rand)
TILE_X, TILE_W, R = 100, 824, 185
ACCENT = "#2a9d8f"            # Stapelgrün aus der Tastatur-Grafik


def build():
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">',
         '<defs>',
         '<linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">'
         '<stop offset="0" stop-color="#5b8def"/><stop offset="1" stop-color="#7c4dce"/></linearGradient>',
         '<filter id="shadow" x="-10%" y="-10%" width="120%" height="125%">'
         '<feDropShadow dx="0" dy="14" stdDeviation="16" flood-color="#000" flood-opacity="0.28"/></filter>',
         '<filter id="win" x="-10%" y="-10%" width="120%" height="130%">'
         '<feDropShadow dx="0" dy="6" stdDeviation="7" flood-color="#1b1446" flood-opacity="0.30"/></filter>',
         '</defs>',
         f'<rect x="{TILE_X}" y="{TILE_X}" width="{TILE_W}" height="{TILE_W}" rx="{R}" fill="url(#bg)" filter="url(#shadow)"/>']

    # Spalten ¼ | ½ | ¼ innerhalb eines Rands; Fenster mit Titelleiste
    pad, gap = 92, 26
    x0, y0 = TILE_X + pad, TILE_X + pad
    inner = TILE_W - 2 * pad
    unit = (inner - 2 * gap) / 4                      # ¼-Breite
    cols = [(x0, unit, 2), (x0 + unit + gap, 2 * unit, 1), (x0 + 3 * unit + 2 * gap, unit, 2)]
    for x, w, n in cols:
        h = (inner - (n - 1) * gap) / n
        for i in range(n):
            y = y0 + i * (h + gap)
            o.append(f'<g filter="url(#win)">'
                     f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="26" fill="#ffffff" fill-opacity="0.96"/>'
                     f'</g>')
            # Titelleiste in Stapelgrün mit drei Ampelpunkten
            o.append(f'<path d="M{x:.1f},{y + 26:.1f} a26,26 0 0 1 26,-26 h{w - 52:.1f} a26,26 0 0 1 26,26 v18 h-{w:.1f} z" '
                     f'fill="{ACCENT}"/>')
            for k, c in enumerate(("#ff5f57", "#febc2e", "#28c840")):
                o.append(f'<circle cx="{x + 30 + k * 26:.1f}" cy="{y + 22:.1f}" r="8" fill="{c}"/>')
    o.append('</svg>')
    return "\n".join(o) + "\n"


if __name__ == "__main__":
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "logo.svg")
    with open(out, "w") as f:
        f.write(build())
    print(out)
