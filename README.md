# stapelwart

> **Sta·pel·wart**, *der* · [ˈʃtaːpl̩ˌvaʁt]
> 
> *Stapel* “stack/column” + *-wart* “keeper” - Stack-Keeper or Column-Keeper

Lean, opinionated column-based window manager for a Macbook Air with a single large external screen:

- Three stacking columns on the external monitor
- Two columns on the Macbook screen
- Auto-resizing window stacks and column widths
- Hotkeys
- Cycling between different widths
- Works well with [Raycast](https://www.raycast.com) Window Management
- My personal replacement for a cursed [Raycast](https://www.raycast.com)+[yabai](https://github.com/asmvik/yabai)+[skhd](https://github.com/asmvik/skhd) conbination

## Installation

```sh
make cert      # once: create self-signed certificate for the app.
               # required for updates without re-allowing all permissions
 
make install   # builds, installs and starts
 ~/Applications/Stapelwart.app
```

Then allow **Stapelwart** under System Settings › Privacy & Security › Accessibility.
You'll be notified about Stapelwart running in the background, too.

## Configuration

`~/.config/stapelwart/stapelwartrc` created on first start and re-read automatically on changes. Syntax: `mods - key : action` with mods `ctrl alt shift cmd` and key as keycode `0x..` or name (`left right up down space return tab escape`, letters, digits, `f1`–`f12`). Full default (also in [`stapelwartrc.example`](stapelwartrc.example)):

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

# center / left / right
ctrl + alt - space : center # ⌃⌥ Space
ctrl + alt - left  : left   # ⌃⌥ ←
ctrl + alt - right : right  # ⌃⌥ →

# quarters on the window's screen
ctrl + alt - 0x20 : q1      # ⌃⌥ U
ctrl + alt - 0x22 : q2      # ⌃⌥ I
ctrl + alt - 0x26 : q3      # ⌃⌥ J
ctrl + alt - 0x28 : q4      # ⌃⌥ K

# apps with a minimum width (px) – sit flush with the screen edge at ⅓
minw Calendar 680

# don't put new windows of these apps into the center stack automatically
# ignore-new Finder
```

## Actions

Default keys, all with ⌃⌥ (control + option):

```
             US layout          German layout
           ┌───┬───┬───┐        ┌───┬───┬───┐
  top      │ P │ [ │ ] │        │ P │ Ü │ + │    tl  tc  tr
  bottom   │ ; │ ' │ \ │        │ Ö │ Ä │ # │    bl  bc  br
           └───┴───┴───┘        └───┴───┴───┘
            left center right

           ┌───┬───┐                             quarters
           │ U │ I │                             q1  q2
           │ J │ K │                             q3  q4
           └───┴───┘

           Space  center        ←  left        →  right
```

| Action         | External monitor                                                                                                                  | Laptop screen                                                               |
| -------------- | --------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| `tl` `tc` `tr` | on top of the left / center / right stack<br>again: column width ¼ ↔ ⅓ (center ½ → ⅓ → ⅔)                                         | same, if there is no external monitor                                       |
| `bl` `bc` `br` | below the left / center / right stack<br>again: as above                                                                          | same, if there is no external monitor                                       |
| `center`       | bottom of the center stack, without a layout: free centering<br>again: center ½ → ⅓ → ⅔, sides follow ¼ / ⅓ / ⅙ (free: ½ → ⅓ → ⅔) | same, if there is no external monitor                                       |
| `left` `right` | bottom of the side column<br>again / already in it: width ¼ ↔ ⅓, position kept                                                    | two columns; own side ⅔ → ⅓ → ½, other side grows, the other column follows |
| `q1`–`q4`      | quarter of the window's screen                                                                                                    | quarter of the screen,<br>aligns to columns                                 |

Automatic, no key needed:

- closed or hidden windows → the rest of the column moves up
- moved windows (mouse, Raycast) → the old column closes the gap
- new windows on the external monitor → bottom of the center stack, unless they already sit in a column

## Diagnostics

- `make log`: follow `~/.cache/stapelwart.log` (keys, events, commands, corrections `↻`, `≠`)
- `make dump`: screens, spaces, windows, focus
- `make restart`, `make stop`, `make help`
- `stapelwart --send ACTION`: run an action in the running service
- `stapelwart --simulate DIR ACTION`: dry run
- `make test`: selftest + parity check against the former `yabai-columns` script

## Limitations

- Private macOS interfaces (SkyLight window events, `_AXUIElementGetWindow`, space IDs), may break with macOS updates
- Minimum window sizes of some apps (e.g. Outlook ≥ 770 px) can make a window wider than its column
- Slow apps apply new frames with a delay
