# Layouts and actions

[← Ledge](../README.md) · [Widget sizes](#widget-sizes) · [Buttons](#buttons-and-icons) · [Example](#two-page-example) · [Upgrade an older layout](#upgrade-an-older-layout) · [Actions](#actions)

## The layout file

Edit `~/.config/ledge/layout.json` to change the dashboard. `XDG_CONFIG_HOME` doesn't change that folder. The same folder holds `state.json` and `ledge.sock`, so keep those two files out of any dotfiles repo.

On first launch, Ledge creates the folder and a single page named `Main`. The only tile is a 6×3 **Open Layout File** button at the center of the grid. Tap it to open the file in the default macOS app for JSON.

Add your own tiles to `widgets` or start with the [two-page example](#two-page-example). You can move, replace or delete the button. For an empty page, set `"widgets": []`. **Open Layout File** stays in the menu bar.

Ledge reloads the file on each save and keeps it on upgrade. To restore the default page, quit Ledge, move `layout.json` to a backup folder and start Ledge again.

The default layout has no web tile, shell command, key event or external URL. Ledge makes no network request of its own on first launch.

The grid is always 32 columns by 9 rows, and every layout must say so with `"grid": { "columns": 32, "rows": 9 }`. Any other grid is an error: "The grid must be 32 columns and 9 rows." Each widget has a frame `[x, y, w, h]` in grid cells, with the origin at the top left cell. Each widget type supports specific sizes.

### Widget sizes

| Type | Sizes (columns × rows) | Config |
|---|---|---|
| [`core.button`](#buttons-and-icons) | 1×1, 2×2, 3×3, 4×4, 4×2, 6×3 | `icon` (an SF Symbol name, or `app`), `iconApp`, `iconFile`, `label`, `color`, `action` (necessary), `holdAction`, `stateTopic` |
| [`core.status-list`](automation.md#topic-widgets) | 6×4 or larger | `topic` (necessary), `placeholder` |
| [`core.web`](web.md#web-widget) | 4×2 or larger | `url` (necessary), `refreshSeconds`, `zoom`, `autoplay`, `keepData`, `keyboard`, `sideScroll` |
| [`core.weather`](widgets.md#weather) | 2×2 or larger | `city` (necessary), `country`, `units` |
| [`core.calendar`](widgets.md#calendar) | 4×4 or larger | `calendars` |
| [`core.world-clock`](widgets.md#world-clock) | 4×3 or larger | `zones` (1 to 6 entries, each with `timeZone` and optional `label`) |
| [`core.timer`](widgets.md#timer) | 2×2 or larger | `label`, `minutes` |
| [`core.slider`](widgets.md#slider) | 1×3, 2×4 or larger, or 4×2 or larger | `control` (necessary), `label`, `muteTap` |
| [`core.system-graph`](widgets.md#system-graph) | 4×2 or larger | none |
| [`core.github`](widgets.md#github-pull-requests) | 4×4 or larger | `showApproved` |
| [`core.attention`](sessions.md#session-inbox) | 8×4 or larger | `showAll` |
| [`claude.pet`](sessions.md#session-pet) | 3×3 or larger, or 4×2 or larger | none |
| [`core.usage`](usage.md#usage-widget) | 4×4 or larger | `topic` (necessary), `placeholder` |

### Buttons and icons

Every grid cell is a square, 80 px on each side on the Edge. A 1×1, 2×2, 3×3 or 4×4 button is square, and a 4×2 or 6×3 button uses the wide look: the tile fills all its cells, with the icon and label centered in it. Buttons with 3 or more rows draw a larger symbol, app icon and label. A 1×1 shortcut with an icon has room for one short line of text. An empty grid cell shows a faint square.

The icon `app` shows the icon of the app that an `open-app` action opens. For any other action, set `iconApp` to a bundle identifier to show that app's icon. If there's no `icon`, you can set `iconFile` to the path of an image file to show that image instead. The path is absolute or starts with `~/`, and the file can be at most 5 MiB.

A button can also have an optional `holdAction`, which is an action just like `action`. See [Touch](dashboard.md#touch) for how a hold works.

VoiceOver reads a button by its `label`, with the badge as its value. A button with no `label` gets a name from its `action` instead, such as "Open Mail" for an `open-app` action, "Open github.com" for a web address or "Press Shift-Command-4" for a `keystroke`. A `shell` button is only "Run shell command", so give it a `label`. The default VoiceOver action runs `action`, and the `holdAction` is in the actions menu.

```json
{ "id": "mail", "type": "core.button", "frame": [10, 0, 2, 2],
  "config": { "icon": "envelope", "label": "Mail",
              "action": { "kind": "open-app", "bundleId": "com.apple.mail" },
              "holdAction": { "kind": "open-url", "url": "mailto:" } } }
```

See [Actions](#actions) for tap and hold commands. See [Topic widgets](automation.md#topic-widgets) for dynamic button states.

### Two-page example

For a complete dashboard, see the [README layout](../assets/readme-layout.json). It loads YouTube Music and keeps its site data. Replace any app shortcuts that do not match your Mac.

```json
{
  "version": 1,
  "grid": { "columns": 32, "rows": 9 },
  "pages": [
    {
      "name": "Work",
      "widgets": [
        { "id": "system", "type": "core.system-graph", "frame": [0, 0, 6, 4] },
        { "id": "safari", "type": "core.button", "frame": [6, 0, 2, 2],
          "config": { "icon": "safari", "label": "Safari",
                      "action": { "kind": "open-app", "bundleId": "com.apple.Safari" } } },
        { "id": "docs", "type": "core.button", "frame": [8, 0, 2, 2],
          "config": { "icon": "book", "label": "Docs",
                      "action": { "kind": "open-url", "url": "https://developer.apple.com/documentation/" } } },
        { "id": "next", "type": "core.button", "frame": [30, 7, 2, 2],
          "config": { "icon": "arrow.right", "action": { "kind": "page", "to": "next" } } }
      ]
    },
    {
      "name": "Home",
      "widgets": [
        { "id": "volume", "type": "core.slider", "frame": [0, 0, 8, 2],
          "config": { "control": "volume" } },
        { "id": "timer", "type": "core.timer", "frame": [8, 0, 2, 2] },
        { "id": "back", "type": "core.button", "frame": [30, 7, 2, 2],
          "config": { "icon": "arrow.left", "action": { "kind": "page", "name": "Work" } } }
      ]
    }
  ]
}
```

### App icons

The `icon` value `app` shows the real icon of the app that an `open-app` action with a `bundleId` opens:

```json
{ "id": "mail", "type": "core.button", "frame": [10, 0, 2, 2],
  "config": { "icon": "app", "label": "Mail",
              "action": { "kind": "open-app", "bundleId": "com.apple.mail" } } }
```

- `app` always means the app icon, so you can't use the SF Symbol named `app`.
- The app icon keeps its own colors, and the tile color stays the same.
- The button doesn't launch the app to get the icon.
- A `stateTopic` value can set `icon` to `app`. The app is always the one from the config `action`, though; a state value can't pick a different app.
- The button shows no icon with any other action kind, with an `open-app` action that only has a `path`, or when the app isn't installed. It then shows the `label`, or the action kind if there's no `label`.

### Layout errors

A mistake in the file never stops the app.

- If the file doesn't load, the app keeps the last good layout, and the menu bar item shows a warning symbol and the error.
- If one widget has a problem, an error tile with the cause takes its place, and the other widgets keep working.

### Upgrade an older layout

Ledge keeps your layout file on upgrade. Run `ledgectl layout problems` to find old tiles.

- Remove the old Clock (`core.clock`), Text (`core.text`) and Progress (`core.progress`) tiles. Each reports `unknown-type`. Other tiles still work. Ledge keeps the values of custom topics.
- To show local times, add a [world clock](widgets.md#world-clock). The new tile takes a list of zones and needs at least three rows.
- To display custom data, use [Status List](automation.md#topic-widgets) with a frame of at least 6×4. Publish an `items` array with a label and optional detail for each row. A change to the widget type alone will not convert the data.
- Remove Now Playing (`core.now-playing`) tiles and `media` actions. Check `action`, `holdAction` and each step in `multi`. Ledge marks the affected button as invalid and skips all its steps. The `ledgectl media` command is no longer available. App shortcuts for Music and audio in web tiles still work.
- Replace `claude.sessions` with [`core.attention`](sessions.md#session-inbox) to keep session details. Keep the same frame and Claude hooks. The [session pet](sessions.md#session-pet) still uses the same hooks.

To replace just one page, copy the `widgets` array from the [default layout](../Sources/LedgeCore/DefaultLayout.swift) into that page. Check for duplicate widget IDs across pages.

Older versions used a grid of 16 columns and 4 rows. The app doesn't convert those layouts for you. A 16×4 layout now doesn't load, and the menu bar item shows the error "The grid must be 32 columns and 9 rows." To convert one by hand:

- Set `grid` to `{ "columns": 32, "rows": 9 }`.
- Double every `x` and every `w`. An old width of N columns becomes 2N columns.
- Lay out the rows again for 9 rows. A tile that used the full old height of 4 rows becomes 9 rows high. Two half-height tiles stacked on each other become 4 rows and 5 rows, or you can use three bands of 3 rows each.
- Check each new size against the table above.

## Actions

A button runs its `action` when you tap it. An action is an object with a `kind`:

| Kind | Example | What it does |
|---|---|---|
| `open-app` | `{"kind": "open-app", "bundleId": "com.apple.Safari"}` or `{"kind": "open-app", "path": "/Applications/Safari.app"}` | Opens an app. |
| `open-layout` | `{"kind": "open-layout"}` | Opens the active `layout.json` in the default app for JSON. It takes no path or URL. |
| `open-url` | `{"kind": "open-url", "url": "https://example.com"}` | Opens a URL. A `file://` URL opens a file. |
| `page` | `{"kind": "page", "name": "Work"}`, `{"kind": "page", "index": 0}` or `{"kind": "page", "to": "next"}` | Shows a page. `to` is `next` or `previous`. |
| `keystroke` | `{"kind": "keystroke", "keys": "cmd+shift+p"}` | Sends a key chord to the app in front. It needs the Accessibility permission. |
| `shortcut` | `{"kind": "shortcut", "name": "Toggle Mic"}` | Runs a shortcut of the Shortcuts app. |
| `shell` | `{"kind": "shell", "command": "make deploy", "cwd": "~/code/app"}` | Runs the command with `/bin/zsh -lc`. `cwd` is optional. The app stops the command after 30 s, together with the processes that it started. A process that moved to its own process group or session keeps running. A non-zero exit code is a failure. |
| `timer` | `{"kind": "timer", "id": "focus", "op": "toggle"}` | Controls a `core.timer` by its widget id. `op` is `toggle` or `reset`. It works only from the layout: the socket gets `forbidden`. An unknown `id` fails with `no timer`. See [Timer](widgets.md#timer). |
| `level` | `{"kind": "level", "control": "volume", "op": "set", "value": 0.4}` or `{"kind": "level", "control": "volume", "op": "toggle-mute"}` | Sets or mutes the system volume, or sets the brightness of the Edge. `control` is `volume` or `edgeBrightness`. `op` is `set` or `toggle-mute`. `set` needs `value`, a number from 0 to 1. `final` is optional and `true` by default. `toggle-mute` works only with `volume`. A bad `level` action is a layout error. It works only from the layout: the socket gets `forbidden`. See [Slider](widgets.md#slider). |
| `multi` | `{"kind": "multi", "actions": [{"kind": "open-app", "bundleId": "com.apple.Terminal"}, {"kind": "keystroke", "keys": "cmd+t"}], "delayMs": 300}` | Runs the actions in sequence, with `delayMs` (0 to 10000) between them. It stops at the first failure. |

The modifiers for `keys` are `cmd`, `shift`, `opt`, `ctrl` and `fn`. The key is a single character, `f1` to `f20`, or one of `return`, `tab`, `space`, `escape`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown` and `plus`.

When an action fails, the button flashes red and the cause goes to the log.
