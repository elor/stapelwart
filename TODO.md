# TODO

- Focus by key: move focus left/right/up/down between column windows
- Move within a stack by key: swap the window one position up/down
- If the property tests keep finding event bugs: reducer – classify events first (key, edge dragged, moved, closed, hidden, appeared, tab switched, system shift), then a pure model × event → model; log classified events and replay real logs as regression tests
- When new keys arrive (focus, stack moves): behaviour table – window state × key in `docs/BEHAVIOR.md`, one test per row, README action table generated from it
- Portrait external monitor: today every key gives a free band or eighth there and nothing enters a layout – design rows/stacks for it once such a monitor is in use
