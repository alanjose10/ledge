# Widget style guide

Start with one question the tile should answer at a glance. For a calendar, that question is “What comes next?”

## Keep the shared style

Use [WidgetTheme](Sources/LedgeWidgets/WidgetTheme.swift) as the source for colors, shapes and space.

- Use `tileBackground(unit:)` for the tile surface. Use `WidgetTheme.innerShape(unit:)` for a control or a row highlight.
- Scale fonts, gaps, strokes and other dimensions by `context.metrics.unit`. Pass the unit once to each theme helper.
- Use the theme palette. Never use the system accent color.
- Pair color with a label, symbol or position. A user must be able to identify the state without color.

## Choose a layout for the task

These examples show useful defaults. Change the layout, type size and space to suit the content.

| Tile | What to emphasize | Example |
| --- | --- | --- |
| One value | Give the value the most space. Put its label close to it. | [Clock](Sources/LedgeWidgets/ClockWidget.swift) |
| List | Align related values. Show a group label only once. | [Calendar](Sources/LedgeWidgets/CalendarWidget.swift) |
| Control | Make the touch area easy to identify. Keep the value visible during a drag. | [Slider](Sources/LedgeWidgets/SliderWidget.swift) |
| Chart | Keep the current value clear. Use less contrast for grid lines. | [System graph](Sources/LedgeWidgets/SystemGraphWidget.swift) |

### Text and space

- Start with `WidgetTheme.padding * unit` at the edges. Keep related items closer together than separate groups.
- Use `primary` for the answer and `secondary` for context. Reserve `tertiary` for optional detail.
- Add a `TileCaption` if the value alone needs a label. Omit a title that repeats the content.
- Use monospaced digits for times and counters. This keeps adjacent text stable when a value changes.
- Try space first. Add a thin `separator` only if adjacent groups are hard to distinguish.

### When space is short

Decide which information must stay visible. For example, the calendar keeps the time range and shortens a long title.

1. Check the smallest supported frame first.
2. Remove repeated labels or put related values on one line.
3. Keep complete rows. Use a count such as `+3 more` if extra rows do not fit.
4. Check a larger frame. Use extra space for detail or larger text if that helps the user.

### States and controls

- Use `PlaceholderText` for a short status. Distinguish an empty result from a lack of access.
- Reserve `highlight` for the current item or an important change. Keep other rows quiet.
- Give each control an accessible name and role. Use `PressStyle` for a button inside a tile.
- Keep passive information free of button cues. Preserve the [dashboard focus rules](AGENTS.md#project).

## Check the result

Use a layout with the tile beside other widgets. Replace the path below with your layout file.

```sh
shots=$(mktemp -d)
LEDGE_SNAPSHOT_DIR="$shots" LEDGE_SNAPSHOT_LAYOUT="/path/to/layout.json" swift test --filter SnapshotTests.drawPages
open "$shots"
```

Check each image with short and long labels, a full tile and an empty tile.
Check that the main value stays clear beside other widgets.
Use the [manual panel checklist](README.md#manual-panel-checklist) for touch and readability on the Edge.
