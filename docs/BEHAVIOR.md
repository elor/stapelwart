# Behaviour: window state × key

What every key does, depending on where the focused window is. Source of truth for the code in
`Sources/StapelwartCore/Actions.swift`; each row should have a test. Gaps and inconsistencies are listed at the end.

## Window states

External monitor (landscape), three columns:

| State | Meaning |
| --- | --- |
| `free` | not in the layout (new, floating, maximized to full screen, moved away) |
| `side` | in the left or right column, alone at full height |
| `side-half` | alone in a side column, holding one half, the other half free |
| `side-stack` | in a side column with other windows above/below (`top`, `middle`, `bottom`) |
| `center` | in the center column, alone |
| `center-stack` | in the center column with others above/below |
| `center-shared` | center unstacked: several windows on one full-height area, one in front |
| `wide` | across two columns (left+center or center+right) |

MacBook, two columns: `mac-free`, `mac-col` (alone or in front of a shared area), `mac-half` (one half of a two-window stack, from U I J K).

Every key except `wide-left`/`wide-right` and `left`/`right` first takes a `wide` window out of its span, i.e. treats it as `free`.
Keys that restructure a column reset its heights to equal. A key that sets a preset width never squeezes another
column below 8%: the other boundary gives way.

## Stack keys `tl` `tc` `tr` `bl` `bc` `br` (and `center` = `bc`)

| State | Result |
| --- | --- |
| at the pressed end of that column, column fully stacked | width cycles: sides ¼ ↔ ⅓ (else → ¼), center ½ → ⅓ → ⅔ (sides follow ⅓ / ⅙ / ¼) |
| anything else | leaves its place, goes on top (`t…`) / below (`b…`) of that column; a free half at that end is filled, one at the other end disappears (the half window there slides over) |
| … and the side column is otherwise empty | takes only its half (`tl` top, `bl` bottom), the other half stays free |
| … and no other window is in the layout | boundaries reset to ¼ \| ½ \| ¼ first |
| … on the center column while `center-shared` | the shared area is stacked again (one slot each) |
| window is on the MacBook | moves to the external monitor, same rules |
| window is on a screen matched by `ignore-display` | same: comes over to the external monitor (keys that act on their own screen do nothing there) |
| no external monitor | same rules on a three-column layout on the MacBook (see gap 1) |
| external monitor in portrait | free eighths, not in the layout |

## `left` `right`

| State | Result |
| --- | --- |
| `side-half`, toward its own edge | takes the whole column height |
| `side` / `side-stack`, toward its own edge | width: > ¼ → ¼, else → ⅓ (small → large) |
| `side…`, toward the other side, width < ⅓ | width: next of ¼ / ⅓ |
| `side…`, toward the other side, width ≥ ⅓ | bottom of the other side column |
| `wide`, toward the remaining column | wider: remaining column ⅓ → ¼ → ⅙ (stops at ⅙); stays wide, covering both columns |
| `wide`, away from the remaining column | narrower: remaining column ⅙ → ¼ → ⅓ (stops at ⅓) |
| `free` / `center…` on the external monitor | bottom of that side column (full height if alone; empty layout → starts with ¼ \| ½ \| ¼) |
| external monitor in portrait / any other screen | free half band ½ → ⅓ → ⅔ at that edge, not in the layout |
| `mac-free` | into that MacBook column; the other column empty → the column's windows or the frontmost free window move there; fresh layout → ½ \| ½ |
| `mac-half` / `mac-col` with a free half, toward its own side | takes the whole column height |
| `mac-col`, other side empty | moves over, width kept |
| `mac-col`, toward the other side, width ≥ ⅔ | joins the other column, ½ \| ½ |
| `mac-col`, otherwise | width cycles ⅓ / ½ / ⅔ (own side: smaller, small → large; other side: larger) |

## `maximize` (↩)

| State | Result |
| --- | --- |
| `center-stack` | unstack: all center windows on one full-height area, this one in front |
| covers its whole screen after an earlier ↩ | back to its old column and place on the same screen (in front again if it shared an area); a place on the other screen (from ⌃⌥1/2) is only restored by ⌃⌥1/2 |
| covers its whole screen otherwise | nothing |
| `free` / `side…` / `wide` on the external monitor | into the center, full height, in front of the center windows |
| `center` / `center-shared` | full screen, leaves the layout; its place is remembered |
| `mac-col` / `mac-half` | only this window full screen, the others stay in their columns behind it; its place is remembered |
| otherwise | full screen, leaves the layout |

## `first-fourth` `last-fourth` (A / S)

| State | Result |
| --- | --- |
| external monitor, already in that column | next larger split: ⅙ → ¼ → ⅓ → ⅙ (from a dragged width: next larger) |
| external monitor, elsewhere | left (right) column becomes ⅙, window goes below in it |
| MacBook, already in that column | next larger split: ¼ → ⅓ → ½ → ⅔ → ¼ |
| MacBook, elsewhere | left (right) column ¼, window in front there; empty other side gets the column's windows or the frontmost free window |
| other | free quarter-width band |

## `wide-left` `wide-right` (⇧A / ⇧S)

| State | Result |
| --- | --- |
| already wide on that side | remaining column ¼ ↔ ⅓ |
| anything else (landscape) | full height across left+center (center+right); their windows stay behind |
| no external monitor | same on the MacBook's three-column layout (gap 1) |
| portrait | nothing |

## Other keys

| Key | Result |
| --- | --- |
| `float-center` (C) | centered on its screen, size kept, leaves the layout (forgets its place) |
| `fullscreen` (F, also ⌃⌘F) | native full screen (own space) and back; the layout is not touched |
| `move-up` `move-down` (⌃⌥ ↑ ↓) | swap with the slot above / below in its column; a free half counts as a slot (half window changes half); top/bottom end, shared area, `wide` or `free`: nothing. Heights reset to equal |
| `swap` (⌃⌥ Tab) | swaps places with the previously focused visible window: column, slot, width and heights stay, only the two windows change (also across columns and screens, also a wide window). One of them free: the other takes its frame, it takes the column place; both free: frames swap. Native full screen or no other window: nothing. Focus stays on the window |
| `focus-left` … `focus-down` (⌃⌘ arrows) | focus the next visible window in that direction (any screen): side by side with overlapping height (width) first, then nearest; hidden windows of a shared area are skipped. Native full screen windows count too: ⌃⌘↓ from the external monitor focuses a full screen window on the MacBook below it, just like a maximized one there. Nothing moves, the layout is not touched |
| `q1`–`q4` (U I J K) on the MacBook | two-window stack in that column: this window in that half, the column's other windows in the other half (empty → free half) |
| `q1`–`q4` elsewhere | free quarter of the screen (see gap 5) |
| `to-macbook` (1 / 9) | back to its remembered MacBook place if it came from there; else exactly one MacBook column used → into the free one; else full screen on the MacBook, free. Its external place is remembered |
| `to-external` (2 / 0) | back to its remembered external place if it came from there; else bottom of the center stack. Its MacBook place is remembered |

## Scripting (`stapelwart --send`)

For scripts and assistants. `--send ACTION [ID]` acts like the hotkey on window ID (default: the focused window);
it never focuses or raises the window unless `--focus` is given. `--wait` waits for the result: exit 0 and one JSON
line with the window's new place, or exit 1 and the reason on stderr (unknown action or window, ignored app, no
external monitor …).

| Action | Result |
| --- | --- |
| `place left\|center\|right [top\|bottom\|N]` | external monitor (landscape): into that column at slot N (1 = top, counted over the visible slots, clamped; `top` = 1, `bottom` and default = below the others). Idempotent: already there → nothing, widths never cycle. Empty column → full height; empty layout → ¼ \| ½ \| ¼. A free half in that column disappears once it holds two windows |
| `place mac-left\|mac-right` | MacBook column, in front of its shared area (like ←/→ the first time); already there → nothing |
| `place mac-left\|mac-right top\|bottom\|1\|2` | MacBook column, that half of a two-window stack (like U I J K); the column's other windows take the other half |
| every other action | exactly like its hotkey, including "pressed again" (`tl` twice changes the width) |

## Automatic (no key)

| Event | Result |
| --- | --- |
| new window, external monitor | already exactly in a column → taken there; else bottom of the center stack |
| new window, MacBook | alone → stays; exactly in a column → taken there; else into a free column (left first), the other window to the other side |
| new window, `place <App> <key>` | only the app's first window and only with an external monitor |
| new window that can't be resized | never placed |
| new window on a screen matched by `ignore-display` | fetched like a new window to the other screens (external first, MacBook rule; free → centered); a full-screen app shown there before comes back to the front |
| window moved onto such a screen | leaves its column; that screen never has a layout |
| closed / hidden | column closes the gap; hidden windows return to their place |
| a second window joins a column with a free half (key, drop, new window, shown again) | the free half disappears, the windows share the height |
| focused window closed, macOS focuses no other window (app stays in front without windows: Spotify, Calendar …) | focus goes to the window that now lies where the closed one was (usually the neighbour closing the gap), else to the previously focused visible window (`focus-return off` disables); not when the window went to native full screen or another space |
| MacBook column emptied | the other column fills the screen, its windows leave the layout |
| column edge / row edge dragged | boundary follows (≥ 8% each), live; stacked siblings and the neighbouring column follow while dragging; row heights survive hiding and showing |
| dragged by the title bar | lands in the slot under the pointer as it will be after placing (n + 1 equal slots); a free half under the pointer is filled, a shared area joined in front; placeholder while dragging; MacBook alone in its column → columns swap and widths travel along; free windows get drop zones too (standard, resizable, not ignored – dialogs and copy windows stay free) |
| Escape while dragging by the title bar | no drop zones any more: placeholder gone, the old column closes its gap at once, a size taken while dragging goes back; released, the window stays free where it is; the next drag has drop zones again |
| several windows moved at once (space switch, screen lock, display change) | not the user: nothing is released |
| layout lost (no window in it) but windows sit exactly in column positions (Mac restarted) | layout rebuilt from where the windows are: boundaries, slots and heights |
| app refuses to get narrower | its minimum width is learned and treated like `minw`; dragging one window narrower by hand lets only that window stay that narrow |
| moved by something else | leaves the layout |

> Tip: `defaults write -g NSWindowShouldDragOnGesture -bool true` lets macOS move a window when you hold ⌃⌘ and drag anywhere inside it – no need to aim for the title bar. Takes effect after restarting the app (or logging out and in); most apps support it, not all.

## Persistence

- The layout (column boundaries, which window sits where) lives in `~/.cache/stapelwart-layout.json`, so a restart keeps it.
- Learned minimum widths live in `~/.cache/stapelwart-minw.json`.

## Decided

- **No external monitor:** stack keys, `center` and `wide-*` may build a three-column layout on the MacBook next to its two-column layout (`left`/`right`, A/S, U I J K). Intended.
- **`q1`–`q4`:** column halves on the MacBook, free screen quarters elsewhere. Intended: on the external monitor `tl`/`bl`/`tr`/`br` give column halves.
- **`left`/`right` with an empty external layout** start a side column (was: free half band).
- **↩ on a window maximized by ↩** goes back to its old place (was: nothing).
- **A/S pressed again** step to the next larger split (was: nothing) – handy when the arrow keys are out of reach.
- **Portrait external monitor:** postponed until one is in use (TODO).
- **⌃⌥1/2 and back** return a window to the place it left (was: always free column / bottom of the center).
- **Free windows dragged by the title bar** get drop zones like column windows (was: stayed floating); Escape keeps a window free.
- **`ignore-display`:** such screens don't exist for the layout (TVs, AirPlay); macOS can't be stopped from opening windows there, so new ones are fetched afterwards.
- **`left`/`right` on a wide window** resize it against the remaining column (was: dropped into a side column); it stays logically in both columns.

## Open

–
