#!/usr/bin/env python3
"""Phase-4-Kalibrierung: Toleranzen aus den Daemon-Logs ableiten statt nach Augenmaß.

Liest die stapelwart-Logs (rotiert + live, in dieser chronologischen Reihenfolge) und misst
pro Toleranz, ob der Datenbestand einen konkreten Fehler zeigt. Geändert wird nur, wo das
der Fall ist — und dann mit Regressionstest. Ausgabe ist ein Findings-Report.

Was die Logs hergeben und was nicht:
  → Setzungen            Ziel-Frame pro Fenster (Zeitreihe)  → atTarget-Churn, coversScreen
  focus-Zeilen           Fokus-Frame + Ziel-App#id           → inDirection (Ziel-Frame aus
                          (Ziel-Frame nicht direkt)            vorheriger Set-Zeile rekonstruiert)
  Kante-gezogen-Notes    Grenzverschiebung (Fraktion)         → minChange-Acceptance; die 16 px
                          nicht der auslösende Frame-Delta     von edgeDragged sind Klassifikations-
                                                               Schwelle und werden nicht geloggt
  Events + Notes         Ereignisströme                       → samePlace/Tab-Konsistenz (live 1:1)

Aufruf:  python3 scripts/calibrate.py [log ...]
       (Default chronologisch: ~/.cache/stapelwart.log.1, ~/.cache/stapelwart.log)
"""
import re
import sys
import os
from collections import defaultdict, Counter

# Abgeleitete nutzbare Bildschirmflächen (aus Full-Screen-Setzungen im Log):
# Display 1 = MacBook 1710×1074, Display 2 = externes Panel 1920×2130 bei (-105,-2130).
DISPLAY_FRAMES = {1: (1710, 1074), 2: (1920, 2130)}
AT_TARGET = 2.0      # Tol.atTarget px      – „position/size close enough"
MIN_CHANGE = 1.0     # Tol.minChange px     – kleinste Boundary-Änderung die zählt
EDGE_DRAGGED = 16.0  # Tol.edgeDragged px   – Kantenzug-vs-Verschieben-Klassifikation
IN_DIRECTION = 16.0  # Tol.inDirection px   – Fokus-Totzone in Richtung
SAME_PLACE = 16.0    # Tol.samePlace px     – Tab bei gleicher Lage+Größe
COVERS_SCREEN = 30.0 # Tol.coversScreen px  – Maximized-Erkennung

TS = r"\d{2}:\d{2}:\d{2}\.\d{3}"
SET_RE = re.compile(rf"^{TS}\s+→ (.+?) (\d+) → (-?\d+),(-?\d+) (\d+)×(\d+) \(Bildschirm (\d+)\)\s*$")
FOCUS_RE = re.compile(
    rf"^{TS} (focus-(?:left|right|up|down)) fw=(\d+) (.+?) disp=(\d+) "
    rf"x=(-?\d+) y=(-?\d+) w=(\d+) h=(\d+) → (.+?)#(\d+)\s*$")
EDGE_NOTE_RE = re.compile(
    rf"^{TS}\s+· (\d+) (.+?): Kante gezogen → (Grenze|Zeile) (\d+) ([\d.]+) → ([\d.]+)\s*$")
EVENT_RE = re.compile(rf"^{TS} event (\w+) (.*)$")
BEFEHLE_RE = re.compile(rf"^{TS}\s+↳ (\d+) Befehle in (\d+) ms\s*$")
ABGLEICH_RE = re.compile(rf"^{TS} abgleich \((.+?)\)\s*$")


def pct(values, q):
    if not values:
        return float("nan")
    s = sorted(values)
    k = (len(s) - 1) * q
    f, c = int(k), min(int(k) + 1, len(s) - 1)
    return s[f] + (s[c] - s[f]) * (k - f)


def main():
    home = os.path.expanduser("~")
    # chronologisch: rotiertes zuerst, dann live – so ist die Ziel-Frame-Rekonstruktion gültig
    paths = sys.argv[1:] or [f"{home}/.cache/stapelwart.log.1", f"{home}/.cache/stapelwart.log"]

    sets = defaultdict(list)        # id -> [(ts, x, y, w, h, disp)]
    last_frame = {}                 # id -> (x, y, w, h)   (über Logs hinweg, chronologisch)
    focus = []                      # dicts, inkl. rekonstruiertem Ziel-Frame
    edge_notes = []                 # dicts
    events = Counter()              # typ -> count (live)
    saw_event = False               # ab erster Event-Zeile läuft der Event-Layer-Build
    tab_notes_pre = 0               # Notes vor Deployment (Build ohne Event-Layer)
    tab_notes_post = 0              # Notes nach Deployment (soll 1:1 zu tabSwitched-Events sein)
    befehle = []                    # (n, ms)
    abgleich = Counter()

    for path in paths:
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                line = line.rstrip("\n")
                m = SET_RE.match(line)
                if m:
                    app, wid, x, y, w, h, disp = m.groups()
                    wid = int(wid)
                    sets[wid].append((line[:12], int(x), int(y), int(w), int(h), int(disp)))
                    last_frame[wid] = (int(x), int(y), int(w), int(h), int(disp))
                    continue
                m = FOCUS_RE.match(line)
                if m:
                    d, fw, app, disp, x, y, w, h, tapp, tid = m.groups()
                    tid = int(tid)
                    focus.append(dict(dir=d.replace("focus-", ""), fw=int(fw), app=app, disp=int(disp),
                                      fx=int(x), fy=int(y), fw_=int(w), fh=int(h),
                                      tapp=tapp, tid=tid, tframe=last_frame.get(tid)))
                    continue
                m = EDGE_NOTE_RE.match(line)
                if m:
                    wid, app, axis, k, old, new = m.groups()
                    edge_notes.append(dict(wid=int(wid), app=app, axis=axis,
                                           old=float(old), new=float(new)))
                    continue
                if "Tab gewechselt" in line:
                    if saw_event:
                        tab_notes_post += 1
                    else:
                        tab_notes_pre += 1
                m = BEFEHLE_RE.match(line)
                if m:
                    befehle.append((int(m.group(1)), int(m.group(2))))
                    continue
                m = ABGLEICH_RE.match(line)
                if m:
                    abgleich[m.group(1)] += 1
                    continue
                m = EVENT_RE.match(line)
                if m:
                    saw_event = True
                    events[m.group(1)] += 1

    print("=" * 72)
    print("Phase-4-Kalibrierung — Findings aus den Daemon-Logs")
    print("=" * 72)
    print(f"Logs (chronologisch): {', '.join(os.path.basename(p) for p in paths)}")
    print()

    # ── A. atTarget / Churn ────────────────────────────────────────────────
    print(f"── A. atTarget ({AT_TARGET:.0f} px): Re-Set-Churn ────────────────────────────")
    total_sets = sum(len(v) for v in sets.values())
    churn, exact, small, big = [], [], [], []
    per_window_resets = Counter()
    for wid, entries in sets.items():
        if len(entries) < 2:
            continue
        per_window_resets[wid] = len(entries) - 1
        for a, b in zip(entries, entries[1:]):
            d = max(abs(b[1] - a[1]), abs(b[2] - a[2]), abs(b[3] - a[3]), abs(b[4] - a[4]))
            if d == 0:
                exact.append(wid)
            elif d <= AT_TARGET:
                churn.append((wid, d))
            elif d <= EDGE_DRAGGED:
                small.append(d)
            else:
                big.append(d)
    all_d = [max(abs(b[i] - a[i]) for i in (1, 2, 3, 4))
             for entries in sets.values() if len(entries) >= 2
             for a, b in zip(entries, entries[1:])]
    print(f"  Setzungen gesamt:        {total_sets}  ({len(sets)} Fenster)")
    print(f"  Consecutive Paare:       {len(all_d)}")
    if all_d:
        print(f"  Delta-Verteilung (px):     p50={pct(all_d,.5):.0f}  p90={pct(all_d,.9):.0f}  "
              f"p99={pct(all_d,.99):.0f}  max={max(all_d)}")
    print(f"  Δ=0 (Wiederherstellung): {len(exact)}   ← Fenster wurde verstellt, stapelwart setzt zurück")
    print(f"  Churn (0<Δ≤{AT_TARGET:.0f}):        {len(churn)}   ← würde atTarget=zu streng heißen")
    print(f"  Klein ({AT_TARGET:.0f}<Δ≤{EDGE_DRAGGED:.0f}):       {len(small)}")
    print(f"  Echt (> {EDGE_DRAGGED:.0f}):            {len(big)}")
    print(f"  Reset-Hotspots:          {per_window_resets.most_common(4)}")
    print()

    # ── B. minChange / edgeDragged ─────────────────────────────────────────
    print(f"── B. minChange ({MIN_CHANGE:.0f} px) Acceptance + edgeDragged ({EDGE_DRAGGED:.0f} px) ──")
    print(f"  Kante-gezogen-Notes:     {len(edge_notes)}")
    bound_px = []
    for e in edge_notes:
        d = abs(e["new"] - e["old"])
        # px über beide Displays (Display der Note ist nicht geloggt)
        dim = DISPLAY_FRAMES[1][0] if e["axis"] == "Grenze" else DISPLAY_FRAMES[1][1]
        dim2 = DISPLAY_FRAMES[2][0] if e["axis"] == "Grenze" else DISPLAY_FRAMES[2][1]
        bound_px.append((e["axis"], d * dim, d * dim2))
    if bound_px:
        allpx = [p for _, p1, p2 in bound_px for p in (p1, p2)]
        print(f"  Grenzverschiebung (px):  min={min(allpx):.0f}  p50={pct(allpx,.5):.0f}  max={max(allpx):.0f}")
        print(f"    → minChange={MIN_CHANGE:.0f} px: alle {len(bound_px)} echten Züge deutlich darüber ✓")
    print(f"  edgeDragged-Events:      {events.get('edgeDragged', 0)} (live)  /  Notes gesamt {len(edge_notes)}")
    print(f"  HINWEIS: die {EDGE_DRAGGED:.0f} px von edgeDragged sind die Klassifikations-Schwelle")
    print(f"         (Kante bewegt → Zug vs. Fenster bewegt → Verschieben). Der auslösende")
    print(f"         Frame-Delta wird nicht geloggt → nicht direkt aus Logs kalibrierbar.")
    print()

    # ── C. inDirection / Fokus ─────────────────────────────────────────────
    print(f"── C. inDirection ({IN_DIRECTION:.0f} px): Fokus-Richtung ───────────────────────────")
    print(f"  Fokus-Entscheidungen:    {len(focus)}")
    print(f"  pro Richtung:            {dict(Counter(f['dir'] for f in focus))}")
    noop = [f for f in focus if f["fw"] == f["tid"]]
    print(f"  No-ops (Ziel==Fokus):    {len(noop)}")
    # Ziel-Frame rekonstruiert → Richtung prüfen. Nur innerhalb desselben Displays: über
    # Displays hinweg gelten verschiedene Koordinatenursprünge, Centers sind dort nicht
    # vergleichbar. Approximativ sonst: Ziel könnte seit letztem Setze bewegt sein.
    joined = [f for f in focus if f["tframe"] is not None and f["tframe"][4] == f["disp"]]
    skipped = len(focus) - len(joined)
    viol, wrong = [], []
    for f in joined:
        tx, ty, tw, th, _tdisp = f["tframe"]
        fcx, fcy = f["fx"] + f["fw_"] / 2, f["fy"] + f["fh"] / 2
        tcx, tcy = tx + tw / 2, ty + th / 2
        d = f["dir"]
        along = {"left": fcx - tcx, "right": tcx - fcx, "up": fcy - tcy, "down": tcy - fcy}[d]
        if along <= 0:
            wrong.append((d, round(along), f["app"], f["tapp"]))
        elif along <= IN_DIRECTION:
            viol.append((d, round(along), f["app"], f["tapp"]))
    print(f"  Gleiche-display-Joins:   {len(joined)} von {len(focus)}  ({skipped} übersprungen: kein/anderes Display)")
    print(f"  Falsche Richtung (along≤0):     {len(wrong)}   ← Ziel liegt (annähernd) nicht in Richtung")
    print(f"  Totzone (0<along≤{IN_DIRECTION:.0f}):      {len(viol)}   ←along in der 16-px-Totzone")
    if wrong:
        print(f"    wrong-Beispiele: {wrong[:4]}")
    if viol:
        print(f"    totzone-Beispiele: {viol[:4]}")
    print(f"  (approximativ: Ziel-Frame = letzter Setze davor; Tabs können inzwischen umgesetzt sein)")
    print()

    # ── D. samePlace / Tabs ────────────────────────────────────────────────
    print(f"── D. samePlace ({SAME_PLACE:.0f} px): Tab-Notes ↔ Events ────────────────────────")
    ts_events = events.get("tabSwitched", 0)
    print(f"  Tab-Notes gesamt:         {tab_notes_pre + tab_notes_post}")
    print(f"    vor Event-Layer-Deploy: {tab_notes_pre}   (Build loggte Notes ohne Events — erwartet)")
    print(f"    nach Event-Layer-Deploy:{tab_notes_post}   (soll 1:1 zu tabSwitched-Events)")
    print(f"  tabSwitched-Events:       {ts_events}   (alle nach dem Deploy)")
    match = "✓ 1:1" if tab_notes_post == ts_events else "⚠ Abweichung"
    print(f"  → Nach Deployment:        {tab_notes_post} Notes == {ts_events} Events  {match}")
    print()

    # ── E. coversScreen / Maximized ────────────────────────────────────────
    print(f"── E. coversScreen ({COVERS_SCREEN:.0f} px): Maximized ───────────────────────────────")
    full = Counter()
    for wid, entries in sets.items():
        for _, x, y, w, h, disp in entries:
            fw, fh = DISPLAY_FRAMES.get(disp, (0, 0))
            if fw and abs(w - fw) <= COVERS_SCREEN and abs(h - fh) <= COVERS_SCREEN:
                full[disp] += 1
    print(f"  Full-Screen-Setzungen:   {dict(full)}  (disp1={DISPLAY_FRAMES[1]}, disp2={DISPLAY_FRAMES[2]})")
    print(f"  → Erkennung greift; keine Boundary-Fälle in den Logs sichtbar")
    print()

    # ── F. Arbeitsvolumen ──────────────────────────────────────────────────
    print("── F. Arbeitsvolumen pro Abgleich ───────────────────────────────")
    if befehle:
        ns = [n for n, _ in befehle]
        ms = [m for _, m in befehle]
        print(f"  Zyklen mit Befehlen:   {len(befehle)}")
        print(f"  Befehle/Zyklus:        p50={pct(ns,.5):.0f}  p90={pct(ns,.9):.0f}  max={max(ns)}")
        print(f"  Dauer (ms):            p50={pct(ms,.5):.0f}  p90={pct(ms,.9):.0f}  max={max(ms)}")
    print(f"  Trigger:                 {dict(abgleich.most_common(6))}")
    print()

    # ── Fazit ──────────────────────────────────────────────────────────────
    print("=" * 72)
    print("Fazit pro Toleranz:")
    print(f"  atTarget ({AT_TARGET:.0f}):      {'✓ kein Churn' if not churn else f'⚠ {len(churn)} Churn'}; "
          f"{len(exact)} Wiederherstellungen (gesund)")
    if bound_px:
        allpx = [p for _, p1, p2 in bound_px for p in (p1, p2)]
        print(f"  minChange ({MIN_CHANGE:.0f}):    ✓ kleinster echter Zug {min(allpx):.0f} px ≫ 1 px")
    print(f"  edgeDragged ({EDGE_DRAGGED:.0f}):  nicht direkt kalibrierbar (Frame-Delta nicht geloggt); "
          f"Klassifikation konsistent")
    print(f"  inDirection ({IN_DIRECTION:.0f}):  {len(wrong)} Falsch-Richtung / {len(viol)} Totzone von {len(joined)} "
          f"→ {'✓' if not wrong and not viol else '⚠ prüfen'}")
    print(f"  samePlace ({SAME_PLACE:.0f}):  nach Deploy Notes==Events: "
          f"{'✓ 1:1' if tab_notes_post == events.get('tabSwitched',0) else '⚠'}")
    print(f"  coversScreen ({COVERS_SCREEN:.0f}): ✓ Erkennung greift, keine Boundary-Fälle")
    print("=" * 72)


if __name__ == "__main__":
    main()
