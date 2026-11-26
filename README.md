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
make cert      # once: code-signing certificate "Stapelwart lokal" (stable signature)
make install   # build → ~/Applications/Stapelwart.app, sign, start LaunchAgent
```

Then allow **Stapelwart** under System Settings › Privacy & Security › Accessibility.

## Configuration

`~/.config/stapelwart/stapelwartrc`, created on first start and re-read automatically on changes. Template: [`stapelwartrc.example`](stapelwartrc.example).

```
# mods - key : action        (mods: ctrl alt shift cmd; key: keycode 0x.. or name)
ctrl + alt - 0x23  : tl
ctrl + alt - left  : left
minw Calendar 680            # minimum width of an app in px
ignore-new Finder            # don't place this app's new windows automatically
```

## Actions

| Action / key              | External monitor                                                                                                | Laptop screen                                                               |
| ------------------------- | --------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| `tl` `tc` `tr` · ⌃⌥ P [ ] | on top of the left / center / right stack<br>again: column width ¼ ↔ ⅓ (center ½ → ⅓ → ⅔)                       | same, if there is no external monitor                                       |
| `bl` `bc` `br` · ⌃⌥ ; ' \ | below the left / center / right stack<br>again: as above                                                        | same, if there is no external monitor                                       |
| `center` · ⌃⌥ Space       | bottom of the center stack, without a layout: free centering<br>again: center ½ → ⅓ → ⅔, sides follow ¼ / ⅓ / ⅙ | same, if there is no external monitor                                       |
| `left` `right` · ⌃⌥ ← →   | bottom of the side column<br>again / already in it: width ¼ ↔ ⅓, position kept                                  | two columns; own side ⅔ → ⅓ → ½, other side grows, the other column follows |
| `q1`–`q4` · ⌃⌥ U I J K    | quarter of the window's screen                                                                                  | quarter of the screen,<br>aligns to columns                                 |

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
