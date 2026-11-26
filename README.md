# stapelwart

> **Sta·pel·wart**, *der* · [ˈʃtaːpl̩ˌvaʁt] · *German noun, masculine* · genitive *des Stapelwarts* · plural *die Stapelwarte*
>
> **Etymology:** compound of *Stapel* (“stack, pile”, from Middle Low German *stapel*) and *-wart* (“keeper, warden”, from Old High German *wart*, as in *Torwart* “goalkeeper”, *Hauswart* “caretaker”).
>
> **Meaning:**
>
> 1. *(jocular)* one who watches over stacks and keeps them in order
> 2. *(computing)* a macOS program that stacks windows in columns and closes the gap as soon as a window leaves
>
> **Example:** “The window had barely closed when the Stapelwart had already filled the gap.”

Lean, opinionated column-based window manager for a Macbook Air with a single large external screen:

- Three stacking columns on the external monitor
- Two columns on the Macbook screen
- Auto-resizing window stacks and column widths
- Hotkeys
- Transition Animation support
- Works well with Raycast window movement
- My personal replacement for yabai and skhd

## Installation

```sh
scripts/make-cert.sh   # once: code-signing certificate "Stapelwart lokal" (stable signature)
scripts/install.sh     # build → ~/Applications/Stapelwart.app, sign, set up LaunchAgent
scripts/switch.sh      # stop skhd + yabai, start Stapelwart
```

Then allow **Stapelwart** under System Settings › Privacy & Security › Accessibility.

## Configuration

`~/.config/stapelwart/stapelwartrc`, created on first start and re-read automatically on changes. Template: [`stapelwartrc.example`](stapelwartrc.example).
As skhd-conformal as possible

```
# mods - key : action        (mods: ctrl alt shift cmd; key: keycode 0x.. or name)
ctrl + alt - 0x23  : tl
ctrl + alt - left  : left
minw Calendar 680            # minimum width of an app in px
ignore-new Finder            # don't place this app's new windows automatically

animate 160                  # slide duration in ms, 0 = off (default)
animate-easing ease-out      # linear | ease-in | ease-out | ease-in-out
animate-fade 60              # overlay fade-out in ms
animate-restack on           # also animate automatic gap closing
animate-ignore Spotify       # never animate this app's windows
```

## Actions

| Action | Effect |
| --- | --- |
| `tl tc tr` / `bl bc br` | external monitor: put on top of the column stack / below it; again → column width ¼ ↔ ⅓ |
| `center` | into the center stack (bottom); again → center ½ → ⅓ → ⅔, sides follow ¼ / ⅓ / ⅙; without a layout: free centering ½ → ⅓ → ⅔ |
| `left` `right` | external: into the side column; laptop: two columns, ⅔ → ⅓ → ½, the other side follows |
| `q1`–`q4` | quarters on the window's screen |
| `t1 t2 t3` / `b1 b2 b3` | sixths on the external monitor |

Automatic, no key needed:

- closed or hidden windows → the rest of the column moves up
- moved windows (mouse, Raycast) → the old column closes the gap
- new windows on the external monitor → bottom of the center stack, unless they already sit in a column

## Diagnostics

- `~/.cache/stapelwart.log`: keys, events, commands, corrections (`↻`, `≠`)
- `stapelwart --dump`: screens, spaces, windows, focus
- `stapelwart --send ACTION`: run an action in the running service
- `stapelwart --simulate DIR ACTION`: dry run
- `swift run selftest`, `scripts/parity.sh`: tests

## Limitations

Uses private macOS interfaces (SkyLight window events, `_AXUIElementGetWindow`, space IDs) that may break with macOS updates. Minimum sizes and slow frame updates of individual apps (e.g. Outlook ≥ 770 px) remain those apps' quirks.

Animations need the Screen Recording permission (for window snapshots). Without SIP changes, other apps' windows can't be hidden, so the real window already sits at its target while its snapshot slides in.
