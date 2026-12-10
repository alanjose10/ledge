# Edge Dashboard

Edge Dashboard is a macOS app for the Corsair Xeneon Edge, a 2560×720 touch strip.
It shows a grid of widgets and shortcut buttons in a panel that covers the full display.
The panel stays on all Spaces and never takes the focus from the active app.

## Build and run

You need macOS 15 or later and a Swift 6 toolchain.

```sh
make test   # run the unit tests
make app    # build and sign build/EdgeDashboard.app
make run    # stop the app, build it, then open it
make stop   # stop the app
make clean  # remove the build output
```

`make run` stops a running instance first. Otherwise `open` only brings the old instance to the front.
Use `make stop` to stop the app.

The app has no Dock icon. Use the menu bar item to control it.

The panel needs a second display: the Edge or any other display. The app never puts the panel on the main display.
On a Mac with one display, the simulator window is the surface. It shows the same grid at half size.

`make app` signs the app with an ad-hoc signature.
To use a different identity, set `CODESIGN_IDENTITY`, for example `CODESIGN_IDENTITY="Developer ID Application: …" make app`.

## The layout file

The layout is in `~/Library/Application Support/EdgeDashboard/layout.json`.
On the first start, the app makes the folder and writes a default layout.
The app loads the file again each time you save it.

The grid has columns and rows. Each widget has a frame `[x, y, w, h]` in cells; the origin is the top left cell.
Each widget type supports only some sizes:

| Type | Sizes (columns × rows) | Config |
|---|---|---|
| `core.clock` | 2×1, 3×2, 4×2 | `hour24`, `showSeconds`, `showDate`, `timeZone` |
| `core.button` | 1×1, 2×1, 2×2 | `icon` (an SF Symbol name), `label`, `color`, `action` (necessary) |

A button action is one of these:

- `{"kind": "open-app", "bundleId": "com.apple.Safari"}` or `{"kind": "open-app", "path": "/Applications/Safari.app"}`
- `{"kind": "open-url", "url": "https://example.com"}`
- `{"kind": "page", "name": "Work"}`, `{"kind": "page", "index": 0}` or `{"kind": "page", "to": "next"}` (or `"previous"`)

Example:

```json
{
  "version": 1,
  "grid": { "columns": 16, "rows": 4 },
  "pages": [
    {
      "name": "Work",
      "widgets": [
        { "id": "clock", "type": "core.clock", "frame": [0, 0, 3, 2] },
        { "id": "safari", "type": "core.button", "frame": [3, 0, 1, 1],
          "config": { "icon": "safari", "label": "Safari",
                      "action": { "kind": "open-app", "bundleId": "com.apple.Safari" } } },
        { "id": "docs", "type": "core.button", "frame": [4, 0, 1, 1],
          "config": { "icon": "book", "label": "Docs",
                      "action": { "kind": "open-url", "url": "https://developer.apple.com/documentation/" } } },
        { "id": "next", "type": "core.button", "frame": [15, 3, 1, 1],
          "config": { "icon": "arrow.right", "action": { "kind": "page", "to": "next" } } }
      ]
    },
    {
      "name": "Home",
      "widgets": [
        { "id": "home-clock", "type": "core.clock", "frame": [0, 0, 4, 2] },
        { "id": "back", "type": "core.button", "frame": [15, 3, 1, 1],
          "config": { "icon": "arrow.left", "action": { "kind": "page", "name": "Work" } } }
      ]
    }
  ]
}
```

A fault in the file never stops the app:

- If the file does not load, the app keeps the last good layout. The menu bar item shows a warning symbol and the error.
- If one widget has a problem, an error tile with the cause replaces that widget. The other widgets work.

## The menu bar item

The menu bar item shows a grid symbol. It shows a warning symbol when the layout file has an error.
The menu has these items:

- The layout error, if one exists.
- **Reload Layout** loads the layout file again.
- **Open Layout File** opens `layout.json` in its default app.
- **Reveal Config Folder** shows the file in the Finder.
- **Page** selects the page.
- **Display** selects the display for the panel. **Automatic** selects a display named `XENEON EDGE`, or else a 2560×720 display. The main display is not available.
- **Show Simulator** shows or hides the simulator window.
- **Quit Edge Dashboard** stops the app.

## Manual panel checklist

The panel behavior has no automatic tests. Do these checks on a second display, after you select it in the **Display** menu.
These checks are not yet done.

- [ ] The panel shows on all Spaces.
- [ ] The panel does not show in Mission Control.
- [ ] The app does not show in Cmd-Tab.
- [ ] The panel stays when a full-screen app is on a different display.
- [ ] The panel comes back after sleep and wake.
- [ ] The panel comes back after you unplug and plug in the display again.
- [ ] The panel covers the menu bar on the target display.
- [ ] The active app keeps the focus after a button tap.
