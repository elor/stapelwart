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

## Phase 3 — Correctness: better comparisons and bug fixes (in progress)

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
  - Open — Stufe 2: replay harness — logged event sequences become regression tests; decide
    together from the accumulated logs.
  - Open — Stufe 3: extract the pure `classify(prev, cur, bookkeeping) → [Event]` from the
    reconcile diff; a full `model × event → model` reducer remains a later, log-informed choice.
- Open — **learned minimum-width quantization**: snap and stabilize the minimum widths learned from
  apps so they stop jittering between runs.

## Phase 4 — Calibration and documentation (open)

- Open — calibrate the tolerances from the accumulating log data (model dumps + events) instead of
  by eye.
- Done — the README no longer carries its own action table; it links to `docs/BEHAVIOR.md`, the
  single source, whose Automatic section absorbed the details the README used to hold.
- Parked — portrait external monitor: rows/stacks for it are designed once such a monitor is in
  use.

## Where things live

- Tolerances: `Sources/StapelwartCore/Tol.swift`; named time/policy constants in `Session.swift`
- Layout decisions: `Sources/StapelwartCore/Actions.swift`, `Planner.swift`
- Behavior spec: `docs/BEHAVIOR.md` — source of truth for `Actions.swift`; each row should have a test
- Open items: `TODO.md`