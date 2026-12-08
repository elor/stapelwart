#!/usr/bin/env python3
"""Erzeugt docs/keyboard.svg: MacBook-Air-Tastatur (ISO-Form, englische Beschriftung)
mit den Stapelwart-Standardtasten farbig hervorgehoben. Aufruf: python3 docs/keyboard.py"""
import os

U, G, P = 40, 4, 16                      # Tastenbreite, Fuge, Rand
C_MOD, C_STACK, C_QUAD, C_MOVE = "#f4a261", "#2a9d8f", "#8e7dbe", "#4a90d9"
C_SCREEN = "#e76f51"                     # Bildschirm wechseln
WHITE, INK, EDGE = "#ffffff", "#333333", "#c8cad0"

HL = {  # Taste → (Farbe, Aktion)
    "⌃": (C_MOD, ""), "⌥L": (C_MOD, ""),
    "P": (C_STACK, "tl"), "[": (C_STACK, "tc"), "]": (C_STACK, "tr"),
    ";": (C_STACK, "bl"), "'": (C_STACK, "bc"), "\\": (C_STACK, "br"),
    "U": (C_QUAD, "q1↖"), "I": (C_QUAD, "q2↗"), "J": (C_QUAD, "q3↙"), "K": (C_QUAD, "q4↘"),
    "space": (C_STACK, "center"), "←": (C_MOVE, "left"), "→": (C_MOVE, "right"),
    "A": (C_MOVE, "1/4", "⇧span"), "S": (C_MOVE, "1/4", "⇧span"), "C": (C_MOVE, "float"), "F": (C_MOVE, "full"),
    "tab": (C_STACK, "swap"),
    "1": (C_SCREEN, "mac"), "9": (C_SCREEN, "mac"), "2": (C_SCREEN, "ext"), "0": (C_SCREEN, "ext"),
}
ROWS = [
    [("§", 1)] + [(k, 1) for k in "1234567890-="] + [("delete", 1.5)],
    [("tab", 1.5)] + [(k, 1) for k in "QWERTYUIOP[]"] + [("RET", 1)],
    [("caps", 1.75)] + [(k, 1) for k in "ASDFGHJKL;'\\"] + [("", 0.75)],
    [("shiftL", 1.25), ("`", 1)] + [(k, 1) for k in "ZXCVBNM,./"] + [("shift", 2.25)],
    [("fn", 1), ("⌃", 1), ("⌥L", 1), ("⌘", 1.25), ("space", 5), ("⌘", 1.25), ("⌥", 1),
     ("←", 1), ("UPDOWN", 1), ("→", 1)],
]
LEGEND = [  # je Zeile zwei Einträge; Segmente: (Text, Code?) – Codes in Festbreitenschrift
    [(C_MOD, [("hold ", 0), ("⌃⌥", 1)]),
     (C_STACK, [("t", 1), ("/", 0), ("b", 1), (" top/bottom of the ", 0), ("l", 1), ("/", 0), ("c", 1), ("/", 0), ("r", 1),
                (" left/center/right stack, ", 0), ("center", 1)])],
    [(C_QUAD, [("quarters", 0)]),
     (C_MOVE, [("left", 1), (" ", 0), ("right", 1), (" ", 0), ("max", 1), ("imize", 0), (" ", 0), ("1/4", 1), (" first/last fourth (external: ", 0), ("1/6", 1), ("), ", 0), ("float", 1)])],
    [(C_STACK, [("↑", 1), ("/", 0), ("↓", 1), (" move within the stack, ", 0), ("swap", 1), (" with last window, ", 0), ("⌃⌘", 1), ("+arrows focus", 0)])],
    [(C_SCREEN, [("mac", 1), ("/", 0), ("ext", 1), (" move to screen", 0)]),
     (C_MOVE, [("⇧A", 1), ("/", 0), ("⇧S", 1), (" span across two columns, ", 0), ("full", 1), (" screen (native)", 0)])],
]
LEGEND_COL2 = 190   # x-Versatz der zweiten Spalte


def esc(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def monitors(W):
    """Bildschirmübersicht im Stil von Systemeinstellungen › Displays: externer Monitor (16:9) und
    MacBook (1710×1112) nebeneinander, maßstabsgetreu, Unterkanten bündig; darin die Spalten mit
    beispielhaften Fenstern. Doppelpfeile unter den Spaltengrenzen: Spalten lassen sich verbreitern."""
    s = 380 / 3840                                   # Maßstab
    ew, eh = 3840 * s, 2160 * s
    lw, lh = 1710 * s, 1112 * s
    gap = 22
    ex = (W - ew - gap - lw) / 2
    ey = P
    lx, ly = ex + ew + gap, ey + eh - lh
    out = []

    def screen(x, y, w, h, color):
        out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="4" fill="{color}"/>')
        out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="6" rx="2" fill="#ffffff" fill-opacity="0.75"/>')

    def win(x, y, w, h, col, label):
        g = 2.5
        out.append(f'<rect x="{x + g:.1f}" y="{y + g:.1f}" width="{w - 2 * g:.1f}" height="{h - 2 * g:.1f}" rx="3" '
                   f'fill="#ffffff" fill-opacity="0.92" stroke="{col}" stroke-width="1.6"/>')
        for i, dot in enumerate(("#ff5f57", "#febc2e", "#28c840")):
            out.append(f'<circle cx="{x + g + 5 + i * 5:.1f}" cy="{y + g + 4.5:.1f}" r="1.6" fill="{dot}"/>')
        out.append(f'<text x="{x + w / 2:.1f}" y="{y + h / 2 + 4:.1f}" font-size="10" text-anchor="middle" fill="{col}" '
                   f'font-family="Menlo, monospace" font-weight="bold">{label}</text>')

    def resize_arrow(cx, y):
        """kleiner Doppelpfeil ⟷ unter einer Spaltengrenze"""
        out.append(f'<line x1="{cx:.1f}" y1="{y - 9:.1f}" x2="{cx:.1f}" y2="{y - 3:.1f}" stroke="{INK}" stroke-width="1" stroke-dasharray="2,2"/>')
        out.append(f'<path d="M{cx - 14:.1f},{y:.1f} H{cx + 14:.1f} M{cx - 14:.1f},{y:.1f} l4,-3 M{cx - 14:.1f},{y:.1f} l4,3 '
                   f'M{cx + 14:.1f},{y:.1f} l-4,-3 M{cx + 14:.1f},{y:.1f} l-4,3" stroke="{INK}" stroke-width="1.4" '
                   f'fill="none" stroke-linecap="round"/>')

    mb = 6                                           # Menüleiste
    screen(ex, ey, ew, eh, C_STACK)          # grün wie die Stapeltasten
    top, hh = ey + mb, (eh - mb) / 2
    for c0, cw, names in ((0, 3, ("tl", "bl")), (3, 6, ("tc", "bc")), (9, 3, ("tr", "br"))):
        x = ex + c0 * ew / 12
        for r, n in enumerate(names):
            win(x, top + r * hh, cw * ew / 12, hh, C_STACK, n)
    screen(lx, ly, lw, lh, C_MOVE)           # blau wie ←/→
    for c, n in enumerate(("left", "right")):
        win(lx + c * lw / 2, ly + mb, lw / 2, lh - mb, C_MOVE, n)

    by = ey + eh + 16                                # unter den Monitoren
    for split in (3, 9):
        resize_arrow(ex + split * ew / 12, by)
    resize_arrow(lx + lw / 2, by)
    out.append(f'<text x="{ex + ew / 2:.1f}" y="{by + 18:.1f}" font-size="11" text-anchor="middle" fill="{INK}">External Screen</text>')
    out.append(f'<text x="{lx + lw / 2:.1f}" y="{by + 18:.1f}" font-size="11" text-anchor="middle" fill="{INK}">MacBook</text>')
    return out, by + 30


def build():
    W = 14.5 * U + 2 * P
    mon, kb_top = monitors(W)
    H = kb_top + 5 * U + P + 8 + 18 * len(LEGEND)
    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}" viewBox="0 0 {W:.0f} {H:.0f}" '
           'font-family="-apple-system, Helvetica, Arial, sans-serif">',
           '<defs><linearGradient id="wall" x1="0" y1="0" x2="1" y2="1">'
           '<stop offset="0" stop-color="#5b8def"/><stop offset="1" stop-color="#7c4dce"/></linearGradient></defs>',
           f'<rect width="{W:.0f}" height="{H:.0f}" rx="14" fill="#e9eaee"/>'] + mon

    def key(x, y, w, h, label, fill=WHITE, sub="", sub2=""):
        fg = WHITE if fill != WHITE else INK
        svg.append(f'<rect x="{x + G / 2:.1f}" y="{y + G / 2:.1f}" width="{w - G:.1f}" height="{h - G:.1f}" rx="5" '
                   f'fill="{fill}" stroke="{EDGE}" stroke-width="0.8"/>')
        text = {"⌥L": "⌥", "shiftL": "shift"}.get(label, label)
        fs = 10 if len(text) > 1 else 15
        ty = y + h / 2 + fs * 0.35 - (9 if sub2 else 5 if sub else 0)
        svg.append(f'<text x="{x + w / 2:.1f}" y="{ty:.1f}" font-size="{fs}" text-anchor="middle" fill="{fg}">{esc(text)}</text>')
        if sub2:     # Zweitbelegung mit ⇧: zwei kleine Zeilen unter dem Buchstaben
            for i, t in enumerate((sub, sub2)):
                svg.append(f'<text x="{x + w / 2:.1f}" y="{y + h - 13 + i * 9:.1f}" font-size="8" text-anchor="middle" fill="{fg}" '
                           f'font-family="Menlo, monospace">{esc(t)}</text>')
            return
        if sub:
            # Pfeile (↖↗↙↘) in der Grundschrift, größer – in Menlo sind sie winzig
            spans = "".join(f'<tspan font-family="-apple-system, Helvetica, Arial, sans-serif" font-size="11">{ch}</tspan>'
                            if ch in "↖↗↙↘" else esc(ch) for ch in sub)
            svg.append(f'<text x="{x + w / 2:.1f}" y="{y + h - 8:.1f}" font-size="9" text-anchor="middle" fill="{fg}" '
                       f'font-family="Menlo, monospace">{spans}</text>')

    y = kb_top
    for row in ROWS:
        x = P
        for label, w in row:
            ww = w * U
            if label == "RET":   # ISO-Return über zwei Reihen
                # hervorgehoben: ⌃⌥ ↩ = maximize (Mittelstapel auflösen, dann ganzer Bildschirm)
                svg.append(f'<path d="M{x + G / 2:.1f},{y + G / 2:.1f} h{ww - G:.1f} v{2 * U - G:.1f} h-{0.75 * U - G:.1f} '
                           f'v-{U:.1f} h-{0.25 * U:.1f} z" fill="{C_MOVE}" stroke="{EDGE}" stroke-width="0.8"/>')
                svg.append(f'<text x="{x + ww / 2 + 3:.1f}" y="{y + U / 2 + 1:.1f}" font-size="10" text-anchor="middle" fill="{WHITE}">return</text>')
                svg.append(f'<text x="{x + ww / 2 + 3:.1f}" y="{y + U - 6:.1f}" font-size="9" text-anchor="middle" fill="{WHITE}" '
                           f'font-family="Menlo, monospace">max</text>')
            elif label == "UPDOWN":   # ⌃⌥ ↑ ↓: im Stapel verschieben
                key(x, y, ww, U / 2, "↑", C_STACK)
                key(x, y + U / 2, ww, U / 2, "↓", C_STACK)
            elif label:
                fill, sub, *sub2 = HL.get(label, (WHITE, ""))
                key(x, y, ww, U, label, fill, sub, sub2[0] if sub2 else "")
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
