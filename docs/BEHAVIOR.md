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

Every key except `wide-left`/`wide-right` first takes a `wide` window out of its span, i.e. treats it as `free`.
Keys that restructure a column reset its heights to equal. A key that sets a preset width never squeezes another
column below 8%: the other boundary gives way.

## Stack keys `tl` `tc` `tr` `bl` `bc` `br` (and `center` = `bc`)

| State | Result |
| --- | --- |
| at the pressed end of that column, column fully stacked | width cycles: sides ¼ ↔ ⅓ (else → ¼), center ½ → ⅓ → ⅔ (sides follow ⅓ / ⅙ / ¼) |
| anything else | leaves its place, goes on top (`t…`) / below (`b…`) of that column; a free half at that end is filled |
| … and the side column is otherwise empty | takes only its half (`tl` top, `bl` bottom), the other half stays free |
| … and no other window is in the layout | boundaries reset to ¼ \| ½ \| ¼ first |
| … on the center column while `center-shared` | the shared area is stacked again (one slot each) |
| window is on the MacBook | moves to the external monitor, same rules |
| no external monitor | same rules on a three-column layout on the MacBook (see gap 1) |
| external monitor in portrait | free eighths, not in the layout |

## `left` `right`

| State | Result |
| --- | --- |
| `side-half`, toward its own edge | takes the whole column height |
| `side` / `side-stack`, toward its own edge | width: > ¼ → ¼, else → ⅓ (small → large) |
| `side…`, toward the other side, width < ⅓ | width: next of ¼ / ⅓ |
| `side…`, toward the other side, width ≥ ⅓ | bottom of the other side column |
| `free` / `center…` / `wide` on the external monitor | bottom of that side column (full height if alone) |
| … but no other window is in the external layout | free half band ½ → ⅓ → ⅔ at that edge, **not in the layout** (see gap 2) |
| `mac-free` | into that MacBook column; the other column empty → the column's windows or the frontmost free window move there; fresh layout → ½ \| ½ |
| `mac-half` / `mac-col` with a free half, toward its own side | takes the whole column height |
| `mac-col`, other side empty | moves over, width kept |
| `mac-col`, toward the other side, width ≥ ⅔ | joins the other column, ½ \| ½ |
| `mac-col`, otherwise | width cycles ⅓ / ½ / ⅔ (own side: smaller, small → large; other side: larger) |

## `maximize` (↩)

| State | Result |
| --- | --- |
| `center-stack` | unstack: all center windows on one full-height area, this one in front |
| covers its whole screen already | nothing (see gap 4) |
| `free` / `side…` / `wide` on the external monitor | into the center, full height, in front of the center windows |
| `center` / `center-shared` | full screen, leaves the layout |
| `mac-col` / `mac-half` | every MacBook column window full screen, MacBook layout cleared |
| otherwise | full screen, leaves the layout |

## `first-fourth` `last-fourth` (A / S)

| State | Result |
| --- | --- |
| external monitor | left (right) column becomes ⅙; window goes below in it unless already there (see gap 6) |
| MacBook | left (right) column ¼, window in front there; empty other side gets the column's windows or the frontmost free window |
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
| `fullscreen` (F) | native full screen (own space) and back; the layout is not touched |
| `q1`–`q4` (U I J K) on the MacBook | two-window stack in that column: this window in that half, the column's other windows in the other half (empty → free half) |
| `q1`–`q4` elsewhere | free quarter of the screen (see gap 5) |
| `to-macbook` (1 / 9) | exactly one MacBook column used → into the free one; else full screen on the MacBook, free |
| `to-external` (2 / 0) | from the MacBook to the bottom of the center stack |

## Automatic (no key)

| Event | Result |
| --- | --- |
| new window, external monitor | already exactly in a column → taken there; else bottom of the center stack |
| new window, MacBook | alone → stays; exactly in a column → taken there; else into a free column (left first), the other window to the other side |
| new window, `place <App> <key>` | only the app's first window and only with an external monitor |
| new window that can't be resized | never placed |
| closed / hidden | column closes the gap; hidden windows return to their place |
| MacBook column emptied | the other column fills the screen, its windows leave the layout |
| column edge / row edge dragged | boundary follows (≥ 8% each), live |
| dragged by the title bar | lands where it is dropped (placeholder while dragging); MacBook alone in its column → columns swap |
| moved by something else | leaves the layout |

## Gaps and inconsistencies

1. **No external monitor:** stack keys, `center` and `wide-*` build a *three-column* layout on the MacBook, while `left`/`right`, A/S and U I J K use its *two-column* layout. Two independent layouts on one screen; windows of one overlap the other.
2. **`left`/`right` with an empty external layout** give a free half band (not in the layout), while every other key starts a column layout. The next window then doesn't relate to it.
3. **`wide` + `left`/`right`:** the wide window is treated as free and drops to the bottom of a side column; no way to resize the remaining column by key except pressing ⇧A/⇧S again.
4. **`maximize` has no way back:** full screen leaves the layout; pressing ↩ again does nothing. The old place is forgotten.
5. **`q1`–`q4` mean different things:** column halves on the MacBook, free screen quarters on the external monitor (where `tl`/`bl` give column halves).
6. **A/S don't cycle:** a second press keeps ⅙ (MacBook ¼); stack keys and ←/→ cycle widths.
7. **Portrait external monitor** is effectively unsupported: every key gives a free band or eighth, nothing enters a layout.
