<p align="center">
<img src="docs/logo.svg" width="128" alt="Stapelwart logo">
<br>
<b>Tiling window management which keeps the important things front and center.</b>
</p>

# About
> **Sta·pel·wart**, *der* · [ˈʃtaːpl̩ˌvaʁt]
> Stapel: *stack/column*  +  -wart: *keeper*

Why should my beautiful, large screen be split right in the middle, with a window border right where I'm looking?
Stapelwart puts the main content front and center, with other windows neatly to both sides.

Stapelwart places windows in columns with preset widths, and you can drag any column edge to the exact pixel. It's designed with a single large external screen in mind (4K 32", 5K2K 40", ultrawides should work well, too): dedicated placement keys move windows to the external screen, where a large center column holds the main content and other windows are stacked on both sides.

Originally built on [yabai](https://github.com/asmvik/yabai) and [skhd](https://github.com/asmvik/skhd), and re-written from scratch to solve performance and reliability issues. Tested with German and English keyboard layouts.

MacOS only - under Linux: use Hyprland instead.
Under Windows: uninstall Windows, install Linux, then use Hyprland instead.

![Default keys](docs/keyboard.svg)

## Installation

```sh
make cert      # once: create self-signed certificate for the app.
               # required for updates without re-allowing all permissions
 
make install   # builds, installs and starts
               # ~/Applications/Stapelwart.app
```

Then allow **Stapelwart** under System Settings › Privacy & Security › Accessibility.
You'll be notified about Stapelwart running in the background, too.

## Configuration

```
# stapelwart – hotkeys in skhd syntax: mods - key : action
# keycodes = physical key position; comments: US key / German key

# external monitor: column stacks (top / bottom; pressed again: column width)
ctrl + alt - 0x23 : tl      # ⌃⌥ P
ctrl + alt - 0x21 : tc      # ⌃⌥ [ / Ü
ctrl + alt - 0x1E : tr      # ⌃⌥ ] / +
ctrl + alt - 0x29 : bl      # ⌃⌥ ; / Ö
ctrl + alt - 0x27 : bc      # ⌃⌥ ' / Ä
ctrl + alt - 0x2A : br      # ⌃⌥ \ / #

# center / left / right / maximize / fourths
ctrl + alt - space : center # ⌃⌥ Space
ctrl + alt - left  : left   # ⌃⌥ ←
ctrl + alt - right : right  # ⌃⌥ →
ctrl + alt - return : maximize  # ⌃⌥ ↩ (center stack: unstack; again: full screen)
ctrl + alt - a     : first-fourth  # ⌃⌥ A (left column: ⅙ external, ¼ MacBook)
ctrl + alt - s     : last-fourth   # ⌃⌥ S (right column: ⅙ external, ¼ MacBook)
ctrl + alt - c     : float-center  # ⌃⌥ C (center on this screen, window floats)
ctrl + alt - f     : fullscreen    # ⌃⌥ F (native full screen, like the green button; again: back)

# wide: one window across two columns, its inner edge resizes against the remaining column
ctrl + alt + shift - a : wide-left   # ⌃⌥⇧ A (left + center column)
ctrl + alt + shift - s : wide-right  # ⌃⌥⇧ S (center + right column)

# move within the stack (swap with the window above / below)
ctrl + alt - up    : move-up     # ⌃⌥ ↑
ctrl + alt - down  : move-down   # ⌃⌥ ↓
ctrl + alt - tab   : swap        # ⌃⌥ Tab (swap places with the previously focused window)

# focus the next window in that direction (also on the other screen)
ctrl + cmd - left  : focus-left   # ⌃⌘ ←
ctrl + cmd - right : focus-right  # ⌃⌘ →
ctrl + cmd - up    : focus-up     # ⌃⌘ ↑
ctrl + cmd - down  : focus-down   # ⌃⌘ ↓
ctrl + cmd - f     : fullscreen   # ⌃⌘ F (macOS's full-screen shortcut, now for every app, also Zoom)

# move to the other screen (two keys each, for either hand)
ctrl + alt - 1     : to-macbook    # ⌃⌥ 1 (free column, else maximized)
ctrl + alt - 9     : to-macbook    # ⌃⌥ 9
ctrl + alt - 2     : to-external   # ⌃⌥ 2 (bottom of the center stack)
ctrl + alt - 0     : to-external   # ⌃⌥ 0

# quarters on the window's screen
ctrl + alt - 0x20 : q1      # ⌃⌥ U
ctrl + alt - 0x22 : q2      # ⌃⌥ I
ctrl + alt - 0x26 : q3      # ⌃⌥ J
ctrl + alt - 0x28 : q4      # ⌃⌥ K

# apps with a minimum width (px) – sit flush with the screen edge at ⅓
minw Calendar 680

# don't put new windows of these apps into the center stack automatically
# ignore-new Finder

# default place for an app's first window on the external monitor (any action); further windows and
# windows on the MacBook alone follow the general rule
# place Signal tr
# place Microsoft Outlook tl

# never manage these apps' windows automatically (hotkeys still work)
ignore System Settings

# also manage these apps' floating windows (always on top, e.g. Zoom's shared screen)
# manage-floating Zoom

# dragging a window by its title bar: take the size of its target slot already while dragging (default off)
# drag-resize on

# closing the focused window returns focus to the previously focused one, unless macOS focused another (default on)
# focus-return off

# screens Stapelwart leaves alone (TVs, projectors, AirPlay); all conditions of a line must hold.
# Conditions: airplay | inches>=N | inches<N | dpi>=N | dpi<N | name <text> | uuid <UUID>
# (names, sizes and UUIDs: `make status` or `stapelwart --dump`)
# ignore-display airplay
# ignore-display inches>=50
```

`~/.config/stapelwart/stapelwartrc` created on first start and re-read automatically on changes. Syntax: `mods - key : action` with mods `ctrl alt shift cmd` and key as keycode `0x..` or name (`left right up down space return tab escape`, letters, digits, `f1`–`f12`). Full default (also in [`stapelwartrc.example`](stapelwartrc.example)):

## Actions

| Action                       | External monitor                                                                                                                                                                             | Laptop screen                                                                           |
| ---------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `tl` `tc` `tr`               | on top of the left / center / right stack; alone in a side column: top half only, the bottom stays free for the next window<br>again: column width ¼ ↔ ⅓ (center ½ → ⅓ → ⅔)               | same, if there is no external monitor                                                   |
| `bl` `bc` `br`               | below the left / center / right stack; alone in a side column: bottom half only<br>again: as above                                                                                            | same, if there is no external monitor                                                   |
| `center`                     | bottom of the center stack<br>again: center ½ → ⅓ → ⅔, sides follow ¼ / ⅓ / ⅙                                                                                                                 | same, if there is no external monitor                                                   |
| `left` `right`               | not in a side column: bottom of that column<br>in a side column: toward its own edge first takes the whole column height (if half of it is free), then shrinks (¼ ↔ ⅓, small → large), toward the other side grows, already large → into the other side column | same rule with ⅓ / ½ / ⅔ (half-height window: whole column first); the other side follows; other side empty → moves over |
| `maximize`                   | in the center stack: unstack, all full height, focused window in front; side column or floating: into the center at full height<br>again (full-height center window): full screen; again: back to its old place            | toggle maximize                                                                         |
| `first-fourth` `last-fourth` | into the left / right column, which becomes ⅙ wide; neighbours follow<br>again: next larger split ⅙ → ¼ → ⅓                                                                                 | left / right column at ¼, the other side gets ¾<br>again: ¼ → ⅓ → ½ → ⅔                 |
| `wide-left` `wide-right`     | one window across the left + center (or center + right) columns at full height; their windows stay behind it. Drag its inner edge or press ←/→ to resize against the remaining column (⅙ / ¼ / ⅓)<br>again: remaining column ¼ ↔ ⅓ | same, if there is no external monitor |
| `float-center`               | center on the window's screen, size kept; the window floats (no column) until another key places it                                                                                          | same                                                                                    |
| `fullscreen`                 | native full screen, like the green window button (own space); again: back. The window leaves its column                                                                                      | same                                                                                    |
| `to-macbook` `to-external`   | `to-external`: from the MacBook back to its old place, else the bottom of the center stack                                                                                                                            | `to-macbook`: back to its old place, else into the free column, else maximized                                      |
| `swap` (⌃⌥ Tab)              | swap places with the previously focused window (any column, any screen); widths and heights stay, a free window swaps frames | same |
| `move-up` `move-down`        | swap with the window above / below in its column (a free half counts as a slot)<br>shared area, wide or free window: nothing | same in MacBook columns |
| `focus-left` … `focus-down`  | focus the next visible window in that direction, also on the other screen; windows side by side first; nothing moves | same |
| `q1`–`q4`                    | quarter of the window's screen                                                                                                                                                               | top/bottom half of the left/right column;<br>other windows there move to the other half |

Automatic, no key needed:

- column edge dragged with the mouse → the column boundary follows (any width; each column stays ≥ 8%); stacked siblings and the neighbouring column follow live while you drag. Keys cycle on from there to the nearest preset in the pressed direction
- top/bottom edge of a stacked window dragged → the window above/below follows (each keeps ≥ 8% of the height); heights survive hiding and showing, and reset to equal when a key adds, removes or reorders windows of that column
- closed or hidden windows → the rest of the column moves up; hidden windows return to their place when shown again
- focused window closed and macOS focuses no other window (Spotify, Calendar …) → focus stays in place: it goes to the window that now lies where the closed one was (usually the neighbour that closes the gap), else to the previously focused window (`focus-return off` disables)
- column window dragged by its title bar → it lands in the column where you drop it: into the slot that lies under the pointer once it is placed (with three windows: upper, middle or lower third), on a free half into that half; windows sharing one area (unstacked center, MacBook column) take it in front. While you drag, the target column already opens the slot, a translucent placeholder shows where the window will land (also in empty columns) and the window keeps its size until it lands (`drag-resize on` gives it the target size already while dragging). MacBook: a window alone in its column swaps sides with the other column, widths travel along. Floating windows stay floating when dragged; to float a column window use `float-center`
  - tip: `defaults write -g NSWindowShouldDragOnGesture -bool true` makes macOS itself move a window when you hold ⌃⌘ and drag anywhere inside it – no need to aim for the title bar. Takes effect after restarting the app (or logging out and in); most apps support it, not all
- windows moved by something else (Raycast, the app itself) or dropped on a screen without columns → leave their column and float freely, the old column closes the gap; the next key press places them again
- new windows on the external monitor → bottom of the center stack, unless they already sit in a column
- new windows on the MacBook → a free column; the other window moves to the other side
- screens matched by `ignore-display` (TV, projector, AirPlay) don't take part: no columns there, keys treat the setup as if they were absent, a column window moved there leaves its column. A new window that opens there is fetched to the other screens like any new window; if the screen showed a full-screen app (presentation, video) before, that app is brought back to the front. The log and `make status` list every screen with name, size, dpi and UUID
- windows that can't be resized (Finder's copy progress and similar) are never placed automatically and never pulled in as "the other window"; a key still places them
- MacBook column emptied by closing, hiding, minimizing or moving its window to the other screen → the other column fills the screen
- the layout (column boundaries, which window sits where) lives in `~/.cache/stapelwart-layout.json`, so a restart keeps it
- several windows "moved" at once (space switch, screen lock, display change) → not the user: nothing is released
- a screen without any window in the layout, but windows sitting exactly in column positions (lost layout, Mac restarted) → the layout is rebuilt from where the windows are: boundaries, slots and heights
- apps that refuse to get narrower → their minimum width is learned (`~/.cache/stapelwart-minw.json`) and treated like `minw`; drag a single window narrower by hand (Finder without its sidebar) and only that window may stay that narrow

## Diagnostics

- `make log`: follow `~/.cache/stapelwart.log` (keys, events, commands, corrections `↻`, `≠`; rotated to `stapelwart.log.1` at 2 MB)
- `make status`: what the running service sees – columns with their windows and heights, hidden windows, free windows, learned minimum widths
- `make dump`: screens, spaces, windows, focus
- `make restart`, `make stop`, `make help`
- `stapelwart --send ACTION`: run an action in the running service
- `stapelwart --simulate DIR ACTION`: dry run on yabai-style JSON in `DIR`, layout in `DIR/layout.json`
- `make test`: selftest, including random sequences of keys and events checked against invariants (unique window IDs, column widths, targets on screen, idempotent and stable reconciliation); deeper search: `SELFTEST_SEEDS=3000 SELFTEST_STEPS=80 make test`, coverage: `SELFTEST_STATS=1`

## Limitations

- Uses private macOS interfaces (SkyLight window events, `_AXUIElementGetWindow`, space IDs), may break with macOS updates
- Minimum window sizes of some apps (e.g. Outlook ≥ 770 px) can make a window wider than its column. It's handled as best as it can, but edge cases can and will arise
- Slow apps might apply new window sizes with a noticable delay
