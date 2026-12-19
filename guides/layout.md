# Layouts and actions

[← Ledge](../README.md) · [Widget sizes](#widget-sizes) · [Buttons](#buttons-and-icons) · [Example](#two-page-example) · [Upgrade a 16×4 layout](#upgrade-an-older-layout) · [Actions](#actions)

## The layout file

Edit `~/.config/ledge/layout.json` to change the dashboard. `XDG_CONFIG_HOME` doesn't change that folder. The same folder holds `state.json` and `ledge.sock`, so keep those two files out of any dotfiles repo.

On the first start, the app creates the folder and writes a default layout. It never replaces a `layout.json` that already exists, so to get the default layout back, delete the file and start the app. The app reloads the file every time you save it.

The default layout has one page, `Main`, on the grid of 32 columns and 9 rows:

```
0       4       8              20                 30 32
+---------------+--------------+---------------------+
|     clock     |              |     now playing     |
|               |  Claude Code |                     |
+-------+-------+  sessions    +------------------+--+
|  b1   |  b2   |              |   text (note)    |b3|
|       |       |              |                  |b4|
+-------+-------+--------------+------------------+--+
```

- The top band is 5 rows high and the bottom band is 4 rows high. The Claude Code sessions use all 9 rows.
- A clock, the [Claude Code sessions](sessions.md#claude-code-sessions) and [Now playing](widgets.md#now-playing).
- Buttons that open macOS apps: Safari (b1), Terminal (b2), Music (b3) and System Settings (b4). b1 and b2 are 4×4, and b3 and b4 are 2×2.
- A `core.text` tile on the topic `note`. Its placeholder is the command that sets the text:
  `ledgectl publish note '"Hello"'`.

The default layout has no web widget and no `shell`, `keystroke` or `open-url` action. A first start therefore runs no command, and the app makes no network request of its own.

The grid is always 32 columns by 9 rows, and every layout must say so with `"grid": { "columns": 32, "rows": 9 }`. Any other grid is an error: "The grid must be 32 columns and 9 rows." Each widget has a frame `[x, y, w, h]` in grid cells, with the origin at the top left cell. Each widget type supports specific sizes.

### Widget sizes

| Type | Sizes (columns × rows) | Config |
|---|---|---|
| `core.clock` | 4×2 or larger | `hour24`, `showSeconds`, `showDate`, `timeZone` |
| [`core.button`](#buttons-and-icons) | 1×1, 2×2, 3×3, 4×4, 4×2, 6×3 | `icon` (an SF Symbol name, or `app`), `iconApp`, `iconFile`, `label`, `color`, `action` (necessary), `holdAction`, `stateTopic` |
| [`core.text`](automation.md#topic-widgets) | 2×2 or larger | `topic` (necessary), `placeholder` |
| [`core.progress`](automation.md#topic-widgets) | 4×2 or larger | `topic` (necessary), `placeholder` |
| [`core.status-list`](automation.md#topic-widgets) | 6×4 or larger | `topic` (necessary), `placeholder` |
| [`claude.sessions`](sessions.md#claude-code-sessions) | 8×4 or larger | none |
| [`core.now-playing`](widgets.md#now-playing) | 6×4 or larger | none |
| [`core.web`](web.md#web-widget) | 4×2 or larger | `url` (necessary), `refreshSeconds`, `zoom`, `autoplay`, `keepData`, `keyboard`, `sideScroll` |
| [`core.weather`](widgets.md#weather) | 2×2 or larger | `city` (necessary), `country`, `units` |
| [`core.calendar`](widgets.md#calendar) | 4×4 or larger | `calendars` |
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
        { "id": "clock", "type": "core.clock", "frame": [0, 0, 6, 4] },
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
        { "id": "home-clock", "type": "core.clock", "frame": [0, 0, 8, 4] },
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
| `open-url` | `{"kind": "open-url", "url": "https://example.com"}` | Opens a URL. A `file://` URL opens a file. |
| `page` | `{"kind": "page", "name": "Work"}`, `{"kind": "page", "index": 0}` or `{"kind": "page", "to": "next"}` | Shows a page. `to` is `next` or `previous`. |
| `keystroke` | `{"kind": "keystroke", "keys": "cmd+shift+p"}` | Sends a key chord to the app in front. It needs the Accessibility permission. |
| `shortcut` | `{"kind": "shortcut", "name": "Toggle Mic"}` | Runs a shortcut of the Shortcuts app. |
| `shell` | `{"kind": "shell", "command": "make deploy", "cwd": "~/code/app"}` | Runs the command with `/bin/zsh -lc`. `cwd` is optional. The app stops the command after 30 s. A non-zero exit code is a failure. |
| `media` | `{"kind": "media", "command": "toggle"}` | Sends a media command to the music source. `command` is `toggle`, `next` or `previous`. It needs the Accessibility permission. See [Now playing](widgets.md#now-playing). |
| `timer` | `{"kind": "timer", "id": "focus", "op": "toggle"}` | Controls a `core.timer` by its widget id. `op` is `toggle` or `reset`. It works only from the layout: the socket gets `forbidden`. An unknown `id` fails with `no timer`. See [Timer](widgets.md#timer). |
| `level` | `{"kind": "level", "control": "volume", "op": "set", "value": 0.4}` or `{"kind": "level", "control": "volume", "op": "toggle-mute"}` | Sets or mutes the system volume, or sets the brightness of the Edge. `control` is `volume` or `edgeBrightness`. `op` is `set` or `toggle-mute`. `set` needs `value`, a number from 0 to 1. `final` is optional and `true` by default. `toggle-mute` works only with `volume`. A bad `level` action is a layout error. It works only from the layout: the socket gets `forbidden`. See [Slider](widgets.md#slider). |
| `multi` | `{"kind": "multi", "actions": [{"kind": "open-app", "bundleId": "com.apple.Terminal"}, {"kind": "keystroke", "keys": "cmd+t"}], "delayMs": 300}` | Runs the actions in sequence, with `delayMs` (0 to 10000) between them. It stops at the first failure. |

The modifiers for `keys` are `cmd`, `shift`, `opt`, `ctrl` and `fn`. The key is a single character, `f1` to `f20`, or one of `return`, `tab`, `space`, `escape`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown` and `plus`.

When an action fails, the button flashes red and the cause goes to the log.
