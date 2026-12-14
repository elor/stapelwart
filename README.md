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

Keys place the focused window relative to the screen layout — on the external monitor a three-column
layout with the main column in the center and other windows stacked left and right, on the MacBook
two columns. What every key does in every window state, and what happens without any key (new,
closed, hidden or dragged windows), is specified in [docs/BEHAVIOR.md](docs/BEHAVIOR.md): the
source of truth for the code, one test per row.

## Scripting

For scripts and assistants (behaviour: [docs/BEHAVIOR.md](docs/BEHAVIOR.md#scripting-stapelwart---send)):

```sh
stapelwart --status --json                              # screens, columns with slots, all windows with title and place
stapelwart --send place right 1 --window 8004 --wait    # top of the right column; prints the new place as JSON
stapelwart --send place mac-left --window 8211 --wait   # MacBook, left column
stapelwart --send to-macbook --window 7046 --wait       # any hotkey action, on a given window
stapelwart --send place center --focus                  # focused window to the center stack, then focus it
```

`--wait` exits 0 and prints one JSON line (`{"ok":true,"action":…,"window":{"id","app","title","display","frame","focused","place":{…}|null}}`),
or exits 1 with the reason on stderr; 2 if the service does not answer. `place` is idempotent and never cycles widths;
without `--focus` nothing is focused or raised.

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
