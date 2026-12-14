# Tolerances refactor — plan and status

Stapelwart's layout decisions live in a handful of pixel tolerances. The refactor gives every
tolerance a single purpose and a single name, fixes the bugs the old shared values hid, and then
calibrates the rest from real usage. Work proceeds phase by phase; each phase lands as its own
commit(s) with regression tests. Open items are tracked in `TODO.md`.

## Phase 1 — Audit (done)

Inventory of every tolerance and the decision it feeds. Finding: one number answered several
different questions — tiled-window detection, the drag threshold and minimum-width learning all
shared a 2 px value. That is accident, not design.

## Phase 2 — Naming and routing, no behavior change (done)

Every tolerance gets a purpose name in `Sources/StapelwartCore/Tol.swift`; time and policy
questions ("has the app reacted yet?", "how far may something drift before it is re-set?") are
named in `Session`. Same numbers, same behavior — only the routing and the names changed.

| Name | px | Question it answers |
| --- | --- | --- |
| `atTarget` | 2 | "position and size adopted?" (tile detection, learning, drag) |
| `minChange` | 1 | smallest difference that counts as a change |
| `edgeDragged` | 16 | a column/row edge was dragged (as opposed to moving the window) |
| `samePlace` | 16 | two windows sit at the same place (a tab / the already-seen front window) |
| `inDirection` | 16 | a window clearly lies in that direction (focus keys) |
| `inColumn` | 30 | a window sits at an expected place, inferred from geometry rather than tracked |
| `coversScreen` | 30 | a window fills the screen (↩ finds the maximized window) |

Source of truth: `Tol.swift`; the table only records what phase 2 produced.

## Phase 3 — Correctness: better comparisons and bug fixes (done)

- Done — rounding-aware equality: `Planner.near(Rect, Rect)` forgives ≤ 1 px per dimension instead
  of a flat 2 px, so a window that lands within a pixel of its target counts as being there.
- Done — a window that comes to rest alone in a column takes the column's full height; a stale free
  half left behind by a hidden window dissolves. Regression tests replay the logged window
  sequence. Released as v1.2.
- **Intent via events** — in Stufen, decided 2026-12-10: the snapshot reconciliation stays the
  robustness basis (it corrects missed, duplicated and reordered events); the event layer is
  protocol beside it, not a replacement.
  - Done — Stufe 1: typed `Event` enum (`key`, `appeared`, `closed`, `hidden`, `moved`,
    `edgeDragged`, `tabSwitched`, `systemShift`) in `Event.swift`; `reconcile` emits the events
    beside its notes, the daemon logs them as `event <typ> …` lines. Zero behavior change
    (549 selftests, deep run 2349/2349). `hidden` and space-switch capture deferred to Stufe 2.
  - Done — Stufe 2: replay harness. `Event.parse` is the counterpart of `logLine` (round-trip
    tested, including real log lines); the selftest reads the live daemon log when
    `STAPELWART_LOG` is set and checks the format contract plus sequence invariants (each window
    appears once, tab switches stay continuous). Two logged stories are fixtures: Mail#739
    (appeared → edgeDragged → closed) and the Ghostty tab ping-pong (2492 ↔ 8726, seven switches).
    `hidden` is now captured from precise signals only — AX window miniaturization and
    workspace app-hide; the frequent SLS-816 «unsichtbar» stays out because it is mostly tab and
    space noise. Space-switch capture remains open.
  - Done — Stufe 3: the reconcile diff's event derivation is now the pure `Planner.classify`
    (`EventClassify.swift`); `reconcile` calls it once on the unchanged model instead of appending
    events beside its mutations. The edge predicates (`userEdgeDrags`, `columnBoundary`,
    `rowBoundary`) are shared by `classify` and `userEdges`/`dragEdge`/`dragRow`, so every decision
    has one source. Behavior-neutral: the selftest compares `classify` against the events
    `reconcile` emits over 2000×80 random steps (`SELFTEST_CHECK_CLASSIFY`), and the characterization
    harness (`SELFTEST_DUMP_EVENTS`) shows the logged event sequence is byte-identical before and
    after (32307 events, 2000 seeds). A full `model × event → model` reducer remains a later,
    log-informed choice.
- Closed — **learned minimum-width quantization**, investigated 2026-12-14 and dropped: the jitter
  it was meant to stop does not occur. Across both daemon logs (Dec 9–14, 48 daemon starts) the
  learning fired four times in total; ten of the eleven persisted widths never moved, and the only
  one that did (System Settings 723 → 740 px, consistent with a genuine per-pane minimum) is
  absorbed by the ratchet. The mechanism already stabilizes widths by construction: learning needs
  an 8 px deviation (`Session.learnMargin`), the ratchet ignores anything within 1 px
  (`Tol.minChange`) and only grows, and the values persist in `~/.cache/stapelwart-minw.json`.
  Snapping to a grid would coarsen a creep, not stop it.

## Phase 4 — Calibration and documentation (done)

- Done — **calibration from the log data** (`scripts/calibrate.py`, run against the daemon logs;
  re-runnable as the data grows). All seven tolerances are confirmed sound by the accumulated
  data — no value changed. Per tolerance:
  - `atTarget` (2 px): no re-set churn. Of 3890 consecutive set pairs, none landed in the
    0<Δ≤16 px band; the distribution is bimodal (Δ=0 restorations vs. Δ>16 px real moves), so the
    threshold sits on no decision boundary.
  - `minChange` (1 px): every one of 41 real edge drags moved a boundary ≥12 px — far above the
    1 px acceptance floor.
  - `edgeDragged` (16 px): this is the drag-vs-move *classification* threshold; the triggering
    frame delta is not logged, so it cannot be calibrated from logs. Classification is consistent
    (19 live events). Calibrating it would need frame-delta logging — an optional future addition.
  - `inDirection` (16 px): across 3195 same-display focus decisions, zero wrong-direction picks
    and zero dead-zone picks; the 16 px center-axis dead zone behaves.
  - `samePlace` (16 px): tab notes and `tabSwitched` events are 1:1 in every event-layer run
    (113 == 113); the apparent aggregate gap is the pre-deployment build that logged notes only.
  - `coversScreen` (30 px): maximized detection fires (661 full-screen sets across both displays);
    no boundary cases in the data.
  - Work volume is healthy: median 2 AX commands per reconcile cycle (p90 = 4), median 55 ms.
- Done — the README no longer carries its own action table; it links to `docs/BEHAVIOR.md`, the
  single source, whose Automatic section absorbed the details the README used to hold.
- Parked — portrait external monitor: rows/stacks for it are designed once such a monitor is in
  use.

## Where things live

- Tolerances: `Sources/StapelwartCore/Tol.swift`; named time/policy constants in `Session.swift`
- Tolerance calibration: `scripts/calibrate.py` — measures each tolerance against the daemon logs
- Layout decisions: `Sources/StapelwartCore/Actions.swift`, `Planner.swift`
- Event layer: `Sources/StapelwartCore/Event.swift` (protocol + `logLine`/`parse` codec),
  `EventClassify.swift` (pure `classify` derivation); the daemon logs `event <typ> …` lines, and
  the selftest replays the live log via `STAPELWART_LOG`
- Behavior spec: `docs/BEHAVIOR.md` — source of truth for `Actions.swift`; each row should have a test
- Open items: `TODO.md`