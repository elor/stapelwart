# TODO

- Focus by key: move focus left/right/up/down between column windows
- Move within a stack by key: swap the window one position up/down
- `stapelwart --status`: print the layout model readably (like the daemon's `describeModel`); rotate the log (~0.9 MB in four days)
- If the property tests keep finding event bugs: reducer – classify events first (key, edge dragged, moved, closed, hidden, appeared, tab switched, system shift), then a pure model × event → model; log classified events and replay real logs as regression tests
- When new keys arrive (focus, stack moves): behaviour table – window state × key in `docs/BEHAVIOR.md`, one test per row, README action table generated from it
