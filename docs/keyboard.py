#!/usr/bin/env python3
"""Erzeugt docs/keyboard.svg: MacBook-Air-Tastatur (ISO-Form, englische Beschriftung)
mit den Stapelwart-Standardtasten farbig hervorgehoben. Aufruf: python3 docs/keyboard.py"""
import os

U, G, P = 40, 4, 16                      # Tastenbreite, Fuge, Rand
C_MOD, C_STACK, C_QUAD, C_MOVE = "#f4a261", "#2a9d8f", "#8e7dbe", "#4a90d9"
WHITE, INK, EDGE = "#ffffff", "#333333", "#c8cad0"

HL = {  # Taste → (Farbe, Aktion)
    "⌃": (C_MOD, ""), "⌥L": (C_MOD, ""),
    "P": (C_STACK, "tl"), "[": (C_STACK, "tc"), "]": (C_STACK, "tr"),
    ";": (C_STACK, "bl"), "'": (C_STACK, "bc"), "\\": (C_STACK, "br"),
    "U": (C_QUAD, "q1"), "I": (C_QUAD, "q2"), "J": (C_QUAD, "q3"), "K": (C_QUAD, "q4"),
    "space": (C_MOVE, "center"), "←": (C_MOVE, "left"), "→": (C_MOVE, "right"),
}
ROWS = [
    [("§", 1)] + [(k, 1) for k in "1234567890-="] + [("delete", 1.5)],
    [("tab", 1.5)] + [(k, 1) for k in "QWERTYUIOP[]"] + [("RET", 1)],
    [("caps", 1.75)] + [(k, 1) for k in "ASDFGHJKL;'\\"] + [("", 0.75)],
    [("shift", 1.25), ("`", 1)] + [(k, 1) for k in "ZXCVBNM,./"] + [("shift", 2.25)],
    [("fn", 1), ("⌃", 1), ("⌥L", 1), ("⌘", 1.25), ("space", 5), ("⌘", 1.25), ("⌥", 1),
     ("←", 1), ("UPDOWN", 1), ("→", 1)],
]
LEGEND = [  # je Zeile zwei Einträge; Segmente: (Text, Code?) – Codes in Festbreitenschrift
    [(C_MOD, [("hold ", 0), ("⌃⌥", 1)]),
     (C_STACK, [("t", 1), ("/", 0), ("b", 1), (" top/bottom of the ", 0), ("l", 1), ("/", 0), ("c", 1), ("/", 0), ("r", 1),
                (" left/center/right stack", 0)])],
    [(C_QUAD, [("q1", 1), (" ↖ ", 0), ("q2", 1), (" ↗ ", 0), ("q3", 1), (" ↙ ", 0), ("q4", 1), (" ↘ quarters", 0)]),
     (C_MOVE, [("center", 1), (" ", 0), ("left", 1), (" ", 0), ("right", 1)])],
]
LEGEND_COL2 = 190   # x-Versatz der zweiten Spalte


def esc(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def build():
    W, H = 14.5 * U + 2 * P, 5 * U + 2 * P + 44
    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}" viewBox="0 0 {W:.0f} {H:.0f}" '
           'font-family="-apple-system, Helvetica, Arial, sans-serif">',
           f'<rect width="{W:.0f}" height="{H:.0f}" rx="14" fill="#e9eaee"/>']

    def key(x, y, w, h, label, fill=WHITE, sub=""):
        fg = WHITE if fill != WHITE else INK
        svg.append(f'<rect x="{x + G / 2:.1f}" y="{y + G / 2:.1f}" width="{w - G:.1f}" height="{h - G:.1f}" rx="5" '
                   f'fill="{fill}" stroke="{EDGE}" stroke-width="0.8"/>')
        text = label.rstrip("L") if label == "⌥L" else label
        fs = 10 if len(text) > 1 else 15
        ty = y + h / 2 + fs * 0.35 - (5 if sub else 0)
        svg.append(f'<text x="{x + w / 2:.1f}" y="{ty:.1f}" font-size="{fs}" text-anchor="middle" fill="{fg}">{esc(text)}</text>')
        if sub:
            svg.append(f'<text x="{x + w / 2:.1f}" y="{y + h - 8:.1f}" font-size="9" text-anchor="middle" fill="{fg}" '
                       f'font-family="Menlo, monospace">{sub}</text>')

    y = P
    for row in ROWS:
        x = P
        for label, w in row:
            ww = w * U
            if label == "RET":   # ISO-Return über zwei Reihen
                svg.append(f'<path d="M{x + G / 2:.1f},{y + G / 2:.1f} h{ww - G:.1f} v{2 * U - G:.1f} h-{0.75 * U - G:.1f} '
                           f'v-{U:.1f} h-{0.25 * U:.1f} z" fill="{WHITE}" stroke="{EDGE}" stroke-width="0.8"/>')
                svg.append(f'<text x="{x + ww / 2 + 3:.1f}" y="{y + U / 2 + 4:.1f}" font-size="10" text-anchor="middle" fill="{INK}">return</text>')
            elif label == "UPDOWN":
                key(x, y, ww, U / 2, "↑")
                key(x, y + U / 2, ww, U / 2, "↓")
            elif label:
                fill, sub = HL.get(label, (WHITE, ""))
                key(x, y, ww, U, label, fill, sub)
            x += ww
        y += U

    ly = y + 20
    for line in LEGEND:
        for n, (col, segs) in enumerate(line):
            lx = P + 4 + n * LEGEND_COL2
            svg.append(f'<rect x="{lx}" y="{ly - 10}" width="12" height="12" rx="3" fill="{col}"/>')
            spans = "".join(
                f'<tspan font-family="Menlo, monospace" font-weight="bold">{esc(t)}</tspan>' if code else esc(t)
                for t, code in segs)
            svg.append(f'<text x="{lx + 18}" y="{ly}" font-size="11" fill="{INK}" xml:space="preserve">{spans}</text>')
        ly += 18
    svg.append("</svg>")
    return "\n".join(svg) + "\n"


if __name__ == "__main__":
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "keyboard.svg")
    with open(out, "w") as f:
        f.write(build())
    print(out)
