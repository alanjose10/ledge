# Ledge

Ledge is a macOS app for the Corsair Xeneon Edge, a 2560×720 touch strip. It fills that display with a panel that holds a grid of widgets and shortcut buttons. The panel stays on every Space unless **Unlock Edge** is on, and it never takes focus away from the app you're using. If you want to lend the Edge to another app for a while, see [Unlock the Edge](#unlock-the-edge).

![The Main page: the system graph, the session pet, the Claude Code sessions, the usage tile, app buttons, the calendar, now playing and the clock, all with sample data](assets/page-main.png)

The Main page, with sample data.

![The Weather & focus page: weather tiles, timers, and the volume and brightness sliders, all with sample data](assets/page-weather-focus.png)

The Weather & focus page, with sample data.

## Build and run

For new widgets and changes to existing tiles, see the [widget style guide](WIDGET_STYLE.md).

You need macOS 15 or later and a Swift 6 toolchain.

```sh
make test     # run the unit tests
make app      # build and sign build/Ledge.app
make run      # stop the app, build it, then open it
make stop     # stop the app
make install  # put a link to ledgectl in ~/.local/bin
make clean    # remove the build output
```

`make run` stops a running instance first, because otherwise `open` would only bring the old instance to the front. `make stop` sends `SIGTERM`, and the app then saves its state and removes the socket file, the same as **Quit**.

Only one instance runs per config folder. A second one finds the socket of the first and quits. To run a second instance for a check, see [Run an isolated instance](#run-an-isolated-instance).

The app has no Dock icon. You control it from the menu bar item.

The panel needs a second display, which can be the Edge or any other display. The app never puts the panel on the main display. On a Mac with only one display, the simulator window takes its place and shows the same grid at half size. The simulator is a panel at the normal window level, and a tap in it doesn't activate the app, so the app in front keeps focus just as it does with the real panel.

`make app` signs the app with an ad-hoc signature. To use a different identity, set `CODESIGN_IDENTITY`. See [Signature and permissions](#signature-and-permissions).

## The layout file

The layout lives in the config folder, `~/.config/ledge`, as `layout.json`. `XDG_CONFIG_HOME` doesn't change that folder. The same folder holds `state.json` and `ledge.sock`, so keep those two files out of any dotfiles repo.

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
- A clock, the [Claude Code sessions](#claude-code-sessions) and [Now playing](#now-playing).
- Buttons that open macOS apps: Safari (b1), Terminal (b2), Music (b3) and System Settings (b4). b1 and b2 are 4×4, and b3 and b4 are 2×2.
- A `core.text` tile on the topic `note`. Its placeholder is the command that sets the text:
  `ledgectl publish note '"Hello"'`.

The default layout has no web widget and no `shell`, `keystroke` or `open-url` action. A first start therefore runs no command, and the app makes no network request of its own.

The grid is always 32 columns by 9 rows, and every layout must say so with `"grid": { "columns": 32, "rows": 9 }`. Any other grid is an error: "The grid must be 32 columns and 9 rows." Each widget has a frame `[x, y, w, h]` in grid cells, with the origin at the top left cell. Each widget type supports only some sizes:

| Type | Sizes (columns × rows) | Config |
|---|---|---|
| `core.clock` | 4×2 or larger | `hour24`, `showSeconds`, `showDate`, `timeZone` |
| `core.button` | 1×1, 2×2, 3×3, 4×4, 4×2, 6×3 | `icon` (an SF Symbol name, or `app`), `iconApp`, `iconFile`, `label`, `color`, `action` (necessary), `holdAction`, `stateTopic` |
| `core.text` | 2×2 or larger | `topic` (necessary), `placeholder` |
| `core.progress` | 4×2 or larger | `topic` (necessary), `placeholder` |
| `core.status-list` | 6×4 or larger | `topic` (necessary), `placeholder` |
| `claude.sessions` | 8×4 or larger | none |
| `core.now-playing` | 6×4 or larger | none |
| `core.web` | 4×2 or larger | `url` (necessary), `refreshSeconds`, `zoom`, `autoplay`, `keepData`, `keyboard`, `sideScroll` |
| `core.weather` | 2×2 or larger | `city` (necessary), `country`, `units` |
| `core.calendar` | 4×4 or larger | `calendars` |
| `core.timer` | 2×2 or larger | `label`, `minutes` |
| `core.slider` | 1×3, 2×4 or larger, or 4×2 or larger | `control` (necessary), `label`, `muteTap` |

Every grid cell is a square, 80 px on each side on the Edge. A 1×1, 2×2, 3×3 or 4×4 button is square, and a 4×2 or 6×3 button uses the wide look: the tile fills all its cells, with the icon and label centered in it. Buttons with 3 or more rows draw a larger symbol, app icon and label. A 1×1 shortcut with an icon has room for one short line of text. An empty grid cell shows a faint square.

The icon `app` shows the icon of the app that an `open-app` action opens. For any other action, set `iconApp` to a bundle identifier to show that app's icon. If there's no `icon`, you can set `iconFile` to the path of an image file to show that image instead. The path is absolute or starts with `~/`, and the file can be at most 5 MiB.

A button can also have an optional `holdAction`, which is an action just like `action`. See [Touch](#touch) for how a hold works.

```json
{ "id": "mail", "type": "core.button", "frame": [10, 0, 2, 2],
  "config": { "icon": "envelope", "label": "Mail",
              "action": { "kind": "open-app", "bundleId": "com.apple.mail" },
              "holdAction": { "kind": "open-url", "url": "mailto:" } } }
```

Button actions are described in [Actions](#actions), and the topic widgets in [Topic widgets](#topic-widgets). The other widgets have their own sections: [Claude Code sessions](#claude-code-sessions), [Now playing](#now-playing), [Web widget](#web-widget), [Weather](#weather), [Calendar](#calendar) and [Timer](#timer).

Here's a full example:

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

A mistake in the file never stops the app:

- If the file doesn't load, the app keeps the last good layout, and the menu bar item shows a warning symbol and the error.
- If one widget has a problem, an error tile with the cause takes its place, and the other widgets keep working.

### Upgrade a 16×4 layout

Older versions used a grid of 16 columns and 4 rows. The app doesn't convert those layouts for you. A 16×4 layout now doesn't load, and the menu bar item shows the error "The grid must be 32 columns and 9 rows." To convert one by hand:

- Set `grid` to `{ "columns": 32, "rows": 9 }`.
- Double every `x` and every `w`. An old width of N columns becomes 2N columns.
- Lay out the rows again for 9 rows. A tile that used the full old height of 4 rows becomes 9 rows high. Two half-height tiles stacked on each other become 4 rows and 5 rows, or you can use three bands of 3 rows each.
- Check each new size against the table above.

## ledgectl

`ledgectl` is the command line client for the app. It lives at `build/Ledge.app/Contents/MacOS/ledgectl`. Run `make app` and then `make install` to put a link to it in `~/.local/bin`, and make sure `~/.local/bin` is on your `PATH`.

```sh
ledgectl ping                                         # prints ok when the app runs
ledgectl publish build.status '{"text":"green"}'      # sets the value of a topic
ledgectl publish build.status '{"text":"busy"}' --ttl 60  # the value expires after 60 s
echo '"from stdin"' | ledgectl publish note.text -    # reads the value from stdin
ledgectl state get build.status                       # prints the value as JSON
ledgectl state list build                             # prints each topic that starts with "build"
ledgectl state delete build.status                    # removes the topic
ledgectl state watch 'build.*'                        # prints each change until you stop it
ledgectl page Work                                    # shows the page "Work"
ledgectl page next                                    # shows the next page (or "previous")
ledgectl reload                                       # loads layout.json again
ledgectl media toggle                                 # play or pause (also next or previous)
ledgectl layout problems                              # prints each problem of the layout
ledgectl help                                         # prints the usage
```

`ledgectl claude-hook` with no other argument is the hook command for Claude Code, so don't run it yourself. See [Claude Code sessions](#claude-code-sessions).

Values are JSON. A bare word isn't JSON, so wrap a string in double quotes: `'"hello"'`.

`state list` prints one line per topic: the topic name, a tab, and the value. A reply is at most 1 MiB, and if the list is larger, `state list` fails with `too_large`. Give a prefix to list fewer topics. Requests are capped at 1 MiB too, and a larger publish fails with `too_large`.

`state watch` prints `set`, the topic and the value, or `removed` and the topic, separated by tabs. Its pattern is a single topic, a prefix that ends with `.*`, or `*` for all topics.

Exit codes:

| Code | Meaning |
|---|---|
| `0` | The command succeeded. |
| `1` | The command failed. `ledgectl` prints the error code and a message, for example `ledgectl: not_found: topic not found`. |
| `2` | The app does not run. |

`layout problems` prints one line per widget problem: the widget id, the page index (from 0) and a code, separated by tabs. The codes are `unknown-type`, `out-of-bounds`, `unsupported-size`, `overlap` and `bad-config`. If the layout file doesn't load, the only line is `-`, `-` and a code that starts with `file-`. Before the first load, the line has the code `not-loaded`.

The list stops after 500 problems, and a last line `-`, `-`, `more` shows that it was cut. In the id, any character that isn't printable ASCII shows as `?`, and an id longer than 256 bytes is cut and ends with `...`. The command exits with `0` and prints nothing when the layout has no problems, and exits with `1` when it has some.

Set `LEDGE_SOCKET` to use a different socket path.

## Run an isolated instance

Set `LEDGE_HOME` to an absolute path to run a second instance next to your own, for example for an automated check. The app and `ledgectl` then keep all their files in that folder: `layout.json`, `state.json`, `ledge.sock` and `instance.lock`. If the socket path in that folder is too long for a socket address, the socket goes to `ledge-<hash>.sock` in your user's temporary folder instead. `ledgectl` finds the same path, and two spellings of the same folder give the same path.

These values are errors: an empty value, a relative path, and a path to the default folder, including one with different case, a double slash or a symlink. In those cases `ledgectl` exits with `2` and the app quits at start, and neither of them falls back to the default folder. The app also quits with `2` when the folder is a file or a symlink, or when it can't create the folder.

In this private mode the app:

- creates no panel and no menu bar item, so nothing covers a display;
- shows no simulator window, unless `LEDGE_SIMULATOR=1`;
- never changes the login item, and never reads or writes its saved settings;
- never asks for a permission, keeps the now-playing poll off, and sends no weather request;
- doesn't read the calendar, so a calendar tile shows `No calendar access`, and sends no timer notification (timers still work);
- refuses the `keystroke`, `media`, `shell`, `shortcut`, `open-app` and `open-url` actions with `off in private mode`,
  including inside a `multi`. The socket gets the same error for `media`, and `forbidden` for the other kinds, as always;
- brings no app to the front when you tap a Claude Code session;
- loads no web pages. A web widget shows the text `Web pages are off in private mode.`

The `page` action, the layout store, the state store and the socket server still run. Run `swift build` first; the app binary is `.build/debug/LedgeShell`.

```sh
home=$(mktemp -d)
LEDGE_HOME=$home .build/debug/LedgeShell & pid=$!
sleep 1
LEDGE_HOME=$home .build/debug/ledgectl ping
LEDGE_HOME=$home .build/debug/ledgectl layout problems
kill $pid
```

## Draw the pages to PNG files

To look at a style change without a panel, you can draw each page of a layout into a PNG file. The window never shows on screen. The web widget loads no page, and the tiles show fixed sample state.

```sh
LEDGE_SNAPSHOT_DIR=/tmp/ledge-pages swift test --filter SnapshotTests
```

Create the folder first. The test writes one file per page, named `page-<index>-<name>.png`. Without `LEDGE_SNAPSHOT_LAYOUT`, it draws the default layout; set that variable to the path of a layout file to draw that file instead. Without `LEDGE_SNAPSHOT_DIR`, the test doesn't run.

The images at the top of this README come from the sample layout `assets/readme-layout.json`. The 60-second wait lets the system graph fill its history, so the run takes about two minutes:

```sh
LEDGE_SNAPSHOT_DIR=/tmp/ledge-pages LEDGE_SNAPSHOT_LAYOUT=assets/readme-layout.json LEDGE_SNAPSHOT_WAIT_MS=60000 swift test --filter SnapshotTests/drawPages
```

## State

The app keeps a store of topics, each with a JSON value, and widgets show those values.

- A topic name is made of segments of `a-z`, `0-9`, `_` and `-`, joined by dots, for example `build.status`. It has at most 128 characters.
- A value is at most 262,144 bytes as JSON text.
- A value can nest arrays and objects at most 32 levels deep. A request has the same limit, and its outer object counts as one of the levels, so a value from `ledgectl` can have at most 31 levels.
- The store holds at most 1000 topics.
- A value with a TTL (`--ttl <seconds>`) expires after that time. A new publish replaces both the value and the TTL.
- A TTL is at most 315,360,000 s (10 years). If `state.json` has a later expiry, the app changes it to 10 years from the start.
- The topics `core.volume` and `core.edge-brightness` hold the volume level and the Edge brightness level, and scripts can read them. See [Slider](#slider).
- The prefixes `core.`, `claude.`, `weather.` and `timer.` are reserved for the app. `ledgectl` can't write or delete a topic under them, and gets the error `reserved_topic` if it tries. Only `ledgectl claude-hook` writes `claude.` topics. The one exception is that `ledgectl state delete` can remove a session row, `claude.session.<id>`.
  `ledgectl state get`, `list` and `watch` can still read `weather.` and `timer.` topics.
- The topics `core.github`, `core.attention`, `calendar` and every topic under `calendar.` are private. The app keeps the events of your calendars in `calendar.today`. A private topic lives only in memory and never goes into `state.json`.
  `ledgectl` can't get, watch, write or delete a private topic, and gets the error `forbidden` if it tries. `state list` and a broad `state watch` pattern skip private topics.
- The app saves the store, minus private topics, to `state.json` in the config folder. The file has mode `0600`. The app writes it at most 1 s after a change, and when it quits.
- At start, the app loads `state.json` and drops expired values. If the file isn't valid, the app renames it to `state.json.bad` and starts with an empty store. A file with more than 34 levels (the list, the entry and 32 levels of value) isn't valid.

## Topic widgets

Each topic widget shows the value of its `topic`. When the topic has no value, the widget shows its `placeholder` text, dimmed.

`core.text` shows a string, or an object with `text` and optional `title` and `color`:

```json
{ "id": "build", "type": "core.text", "frame": [0, 5, 6, 4],
  "config": { "topic": "build.status", "placeholder": "No build" } }
```

```sh
ledgectl publish build.status '{"title":"Build","text":"green","color":"#34C759"}'
ledgectl publish build.status '"green"'
```

`core.progress` shows a bar. `value` goes from 0 to 1, and `state` is `running`, `ok` or `failed`:

```json
{ "id": "tests", "type": "core.progress", "frame": [6, 5, 8, 2],
  "config": { "topic": "tests.progress", "placeholder": "No test run" } }
```

```sh
ledgectl publish tests.progress '{"label":"api tests","value":0.4,"state":"running"}'
```

`core.status-list` shows one row per item, where `state` is `ok`, `warn`, `error`, `running` or `idle`:

```json
{ "id": "services", "type": "core.status-list", "frame": [14, 5, 8, 4],
  "config": { "topic": "services.status", "placeholder": "No services" } }
```

```sh
ledgectl publish services.status '{"items":[{"label":"api","state":"ok"},{"label":"db","state":"warn","detail":"slow"}]}'
```

A `core.button` with a `stateTopic` changes its look based on the value of that topic. The value is an object with optional `icon`, `label`, `color` and `badge` fields:

```json
{ "id": "mute", "type": "core.button", "frame": [22, 5, 2, 2],
  "config": { "icon": "mic", "label": "Mic", "stateTopic": "mic.state",
              "action": { "kind": "shortcut", "name": "Toggle Mic" } } }
```

```sh
ledgectl publish mic.state '{"icon":"mic.slash","label":"Muted","color":"#FF3B30"}'
ledgectl publish mic.state '{"badge":3}'
```

### Status page example

`examples/status-feed.sh` publishes local data for a `Status` page:

| Topic | Widget | Data |
|---|---|---|
| `mac.power` | `core.text` | The battery charge and the power source. |
| `mac.disk` | `core.progress` | The used part of the data volume. |
| `dev.services` | `core.status-list` | One row for each local port in `LEDGE_PORTS`. |
| `github.reviews` | `core.text` | The pull requests that wait for your review. Only with `LEDGE_GITHUB=1`. |

```sh
LEDGE_PORTS="db:5432 api:8080" examples/status-feed.sh --loop 60
```

Each value has a time limit of 300 seconds, so a stopped script doesn't leave old data behind. The script only uses the network with `LEDGE_GITHUB=1`, and then through `gh`. Set `LEDGE_DRY_RUN=1` to print each command and publish nothing.

## Usage widget

`core.usage` shows how much of a limit you've used, when the limit resets, and whether you're using it too fast. Its config has a `topic` and an optional `placeholder`, and the size is at least 4×4. A tile that is 8 or more columns wide and at most 6 rows high puts the windows side by side. Other sizes stack them in a column.

The value is an object with a `windows` array of 1 to 4 windows, and an optional `title`:

```json
{"title": "Usage", "windows": [
  {"label": "Current", "used": 34, "resetsAt": 1800008040, "period": 18000},
  {"label": "Weekly", "used": 22, "resetsAt": 1800388800, "period": 604800}
]}
```

- `used` is a percentage from 0 to 100.
- `resetsAt` is in seconds since 1970. After that time, the window shows 0%.
- `period` is the length of the window in seconds. Together with `resetsAt`, it gives the pace.

The white mark on the bar shows how much of the window has passed. The number is green while the used part is at or below the mark. It turns orange when, at the same rate, you'd hit the limit before the reset, and the tile then shows `Runs out in …`. From 90% it's red. A value older than 15 minutes shows its age at the top right.

### Claude and Codex side by side

The [session dashboard example](examples/session-dashboard.json) puts both providers above six app shortcuts. It includes the session inbox, system graph, smaller pet, calendar and a web tile. Replace the example.com URL with your preferred page.

Use a 6×9 tile for stacked providers or an 8×5 or larger tile for two columns. A 12×7 tile gives the model names and forecasts more room.

```json
{"id":"limits","type":"core.usage","frame":[0,0,12,7],"config":{"topic":"usage.ai"}}
```

Run `python3 examples/provider-usage.py` with Python 3.9 or later to publish once. Set `LEDGE_DRY_RUN=1` to print the JSON without a publish. The example does not install a background job. Refresh it before the 15-minute topic expiry.

- The script reads `usage.claude` from Ledge. Keep one of the Claude feeds below active. The account feed can supply Fable. The check time is the time of the combined report, not the time of the last Claude request.
- The installed Codex CLI requests account limits from OpenAI through `account/rateLimits/read`. The script uses the CLI's existing account. It never sends Claude or T3 data to OpenAI.
- The script reads the latest daily summary from `$T3CODE_HOME/userdata/usage-summary-cache-v1.json` (default home `~/.t3`). This internal format can change. Open Usage in T3 to refresh the source. The footer shows the summary date and local scan time. Totals cover that calendar day up to the scan, not a rolling 24 hours.
- The tile shows up to three models per provider. Fable and Astra take priority, then estimated API cost. These estimates are not subscription charges. The normal socket and state rules apply to the published percentages, reset times, model names, counts and costs. See [State](#state).

The `providers` object has `claude` and `codex` entries. Each accepts `windows` as above, an optional `stale` flag and a `models` list with `name`, `tokens` and optional `cost` in USD. The optional top-level `historyLabel` identifies the source date.

A dash means the provider did not report that limit or the reset passed. The white tick marks the fraction of the period that has passed. A bar past the tick means usage exceeds an even pace. The tile waits for 5% of the period before it projects exhaustion or spare quota. The projection assumes a constant rate.

### Claude Code plan usage

Claude Code only gives plan usage to a status line command, and only to subscribers. `examples/claude-usage.sh` reads that JSON from stdin and publishes the two windows to `usage.claude`. It sends four numbers and no other field, and it needs `jq`. Add one line to your status line script, after the line that reads stdin into `input`:

```sh
printf '%s' "$input" | sh /path/to/examples/claude-usage.sh >/dev/null 2>&1 &
```

Then add the widget to the layout:

```json
{"id": "usage", "type": "core.usage", "frame": [16, 0, 4, 9], "config": {"topic": "usage.claude"}}
```

The numbers only change while a Claude Code session is active, because that's the only time the status line runs. Claude Code gives no separate number for a single model.

### Claude account usage, with the limit of one model

`examples/claude-account-usage.py` gets every limit on your account, including a limit for a single model, and doesn't need an active session. It publishes to the same topic, `usage.claude`, so use only one of the two scripts. It needs Python 3.9 or later and `curl`.

This script reads the Claude Code sign-in token from the macOS keychain and sends it to `api.anthropic.com`. That endpoint is undocumented and can change without notice. The token goes to no other host, and never into a file or onto a command line. The script never renews the token. When the token has expired, the script keeps the limits from its last run, and the title says `Usage (old limits)`.

The script also reads the Claude Code session logs on this Mac to count today's tokens. From each record it takes only the token counts, the model name, the time and two identifiers. Nothing from the logs leaves the Mac.

Run it on a timer, for example every 5 minutes from a launchd agent, with `LEDGECTL` set to the path of `ledgectl`.

Besides the limits, the script publishes:

- A window named `Today`, with the usage since midnight as a share of one seventh of the week. At 100% you've used one day's share.
- `Burn`, the usage of the last hour, in percent of the week per hour. The text below it compares that with the rate that would last until the weekly reset: `Low`, `On track`, `High` or `Too high`. It needs 10 minutes of samples.
- `Tokens`, all of today's tokens in the session logs, including cache reads.
- `API value`, what those tokens would cost at the API prices of 2026-12-10, which are kept as a table in the script. This isn't a charge on a subscription plan. `Today, in part` means that some model had no price in the table.
- `7 days`, one bar for each of the last 7 days in percent of the week, with a line at one seventh. The script only knows about the days on which it ran.

The script keeps its history in the topic `usage.claude-state`.

### Facts and bars in the usage widget

The value of a `core.usage` widget can also have `stats` and `series`. A tile with 7 or more rows shows them below the windows. So does a 5- or 6-row tile that puts the windows side by side, which means 8 or more columns.

```json
{"windows": [{"label": "Weekly", "used": 22}],
 "stats": [{"label": "Burn", "value": "0.8%/h", "detail": "On track", "color": "#30D158"}],
 "series": {"label": "7 days", "values": [4, 11, 19, 8, 0, 13, 9], "labels": ["F", "S", "S", "M", "T", "W", "T"], "mark": 14.29}}
```

- `stats` has at most 4 items. Each one has a `label` and a `value` as text, and an optional `detail` and `color`.
- `series` has at most 31 `values`. The `labels` are optional, one per value, with at most 3 characters each.
- A bar above the `mark` is orange, and the last bar is green.

## System graph

`core.system-graph` draws the CPU load and memory use of this Mac as two lines over the last minute. It has no config, and the size is at least 4×2. It reads the kernel counters once a second, starts no process and needs no permission. It keeps reading while another page shows, so the line is still full when you come back. The memory value is app memory, wired memory and compressed memory, as a share of physical memory.

## Session pet

`claude.pet` is a small pixel animal that shows the state of all your Claude Code sessions at a glance. It has no config. Use a 3×3 square or larger, or a wide tile of at least 4×2.

| Sessions | The animal | The line below |
|---|---|---|
| One or more need you | jumps, with an orange `!` | `1 needs you` |
| One or more work, none needs you | runs | `2 working` |
| None works, one or more are done | sits and blinks | `All done` |
| All idle, or no session | sleeps | `Asleep` |

A tap goes to the terminal of the first session that needs you, the same as a tap on its row. In the other states a tap does nothing. The line below the animal only has counts, never text from a session.

## Weather

`core.weather` shows the weather for one city, with no script and no account. The data comes from Open-Meteo.

```json
{ "id": "weather", "type": "core.weather", "frame": [0, 5, 4, 4],
  "config": { "city": "London", "country": "GB", "units": "fahrenheit" } }
```

| Field | Meaning |
|---|---|
| `city` | Necessary. The name of the city, at most 100 characters. |
| `country` | Optional. A country name or an ISO code, for a city name that several countries have. |
| `units` | Optional. `celsius` (the default) or `fahrenheit`. |

The tile is 2×2 or larger, and it shows more as it grows:

| Size | Content |
|---|---|
| 2 or 3 columns | The icon and the temperature now. |
| 4 or more columns, 2 or 3 rows | Also the condition and the high and low of today. |
| 4 or more columns, 4 or more rows | Also the city, the chance of rain for the rest of today, and the next 6 hours. |

- A service reads the cities from the layout and fetches the data every 15 minutes, and right away after a wake. It publishes the data to the topic `weather.<city key>`, which scripts can read but not write.
- The city key is the city plus the `country`, in lowercase, with each run of other characters turned into one `-`. `New York` gives `weather.new-york`, and `London` with `CA` gives `weather.london-ca`. Tiles with the same key share one topic.
- The service looks up the position of the city once and keeps it in the topic. Without `country`, it takes the first match.
- The topic holds the temperature in °C. The tile converts it, so two tiles for the same city can show different units.
- The chance of rain is the highest chance between now and midnight.
- A failed request keeps the last value. After 20 minutes the tile shows `Updated HH:MM`. After 3 hours, when the update time is more than 5 minutes in the future, or when there's no value at all, it shows `No weather data`. An unknown city shows `City not found`.
- A tap does nothing.
- Only the city name (once, to find the position) and the position (to get the forecast, rounded to 4 decimal places) leave the Mac. See [Security](#security).

## Calendar

`core.calendar` shows the rest of today and the next six days in your local time zone. It groups events by date and skips empty days.

```json
{ "id": "today", "type": "core.calendar", "frame": [24, 0, 8, 9],
  "config": { "calendars": ["Work", "Home"] } }
```

- The size is 4×4 or larger.
- `calendars` is optional. It's a list of calendar titles, and it can't be empty. Without it, the tile shows all calendars.
- Each tile applies its calendar filter before it counts up to 100 timed events and 20 all-day events. The private topic keeps up to 1,000 of each type across all calendars, with the same 100 and 20 limits per calendar. On very busy weeks, later events can still drop out if the topic reaches these limits or its 256 KiB size limit.
- All-day events share one line at the top of each date they cover, for example `Holiday · Sam's birthday`.
- Each timed event has a bar in the color of its calendar, the start and end time, and the title. An event in progress is also highlighted, and the highlight goes away when the event ends.
- An overnight event appears once, on its start date or under Today if it already started. The end time includes the day offset, such as `23:00–01:00 +1d`.
- If the events don’t fit, the tile puts each time and title on one line. It shows as many rows as fit, then `+N more` for the hidden rows. An empty week shows `No events in the next 7 days`.
- Events you declined and cancelled events are hidden.
- Without access, or with no data, the tile shows `No calendar access`.
- A tap does nothing.

The app needs the Calendar permission (full access to events):

- macOS asks for it on the first start with a `core.calendar` in the layout.
- While the app has no access and the layout has a calendar tile, the menu bar item shows **Grant Calendar Access…**. If you haven't decided yet, it asks. If you denied access, it opens **System Settings > Privacy & Security > Calendars**, where you turn on **Ledge**.
- The app reads the calendars on every change and every minute. Nothing from your calendars leaves the Mac.
- The data lives in the private topic `calendar.today`. See [State](#state).

## Timer

`core.timer` is a countdown for a fixed time, such as a focus block.

```json
{ "id": "focus", "type": "core.timer", "frame": [4, 5, 4, 2],
  "config": { "label": "Focus", "minutes": 25 } }
```

| Field | Meaning |
|---|---|
| `label` | Optional. The name of the timer, at most 40 characters. The default is `Timer`. |
| `minutes` | Optional. From 1 to 1440. The default is 25. |

- The tile is 2×2 or larger. A 2×2 tile shows a ring with the time left, and a larger tile also shows the label and a bar.
- The `id` of the widget names the timer. It can contain only `a-z`, `0-9`, `_` and `-`, or the tile becomes an error tile. Use one tile per timer.
- A tap starts the timer, pauses it, and resumes it. A tap on a finished timer resets it.
- A hold of 0.5 s resets the timer at any time, and the release after the hold does nothing.
- The timer follows the wall clock, so page changes, sleep and app restarts don't stop it. A timer that ends while the app isn't running or the Mac is asleep shows as finished and sends no notification. The app also sends no notification for an end that it notices more than 10 s late.
- When the timer ends, the tile pulses until you tap or hold it, and the app shows one notification with a sound. The app asks for the notification permission the first time a timer starts. Without it, only the tile pulses.
- Changing `minutes` resets the timer. A timer keeps its state as long as its widget is in the layout.
- The app saves the state in the topic `timer.<widget id>`, which scripts can read but not write.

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
| `media` | `{"kind": "media", "command": "toggle"}` | Sends a media command to the music source. `command` is `toggle`, `next` or `previous`. It needs the Accessibility permission. See [Now playing](#now-playing). |
| `timer` | `{"kind": "timer", "id": "focus", "op": "toggle"}` | Controls a `core.timer` by its widget id. `op` is `toggle` or `reset`. It works only from the layout: the socket gets `forbidden`. An unknown `id` fails with `no timer`. See [Timer](#timer). |
| `level` | `{"kind": "level", "control": "volume", "op": "set", "value": 0.4}` or `{"kind": "level", "control": "volume", "op": "toggle-mute"}` | Sets or mutes the system volume, or sets the brightness of the Edge. `control` is `volume` or `edgeBrightness`. `op` is `set` or `toggle-mute`. `set` needs `value`, a number from 0 to 1. `final` is optional and `true` by default. `toggle-mute` works only with `volume`. A bad `level` action is a layout error. It works only from the layout: the socket gets `forbidden`. See [Slider](#slider). |
| `multi` | `{"kind": "multi", "actions": [{"kind": "open-app", "bundleId": "com.apple.Terminal"}, {"kind": "keystroke", "keys": "cmd+t"}], "delayMs": 300}` | Runs the actions in sequence, with `delayMs` (0 to 10000) between them. It stops at the first failure. |

The modifiers for `keys` are `cmd`, `shift`, `opt`, `ctrl` and `fn`. The key is a single character, `f1` to `f20`, or one of `return`, `tab`, `space`, `escape`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown` and `plus`.

When an action fails, the button flashes red and the cause goes to the log.

## Touch

The Edge sends touch input to the app, and the app handles it on the panel. Five gestures work:

- A tap is a short touch. It runs the widget under your finger, like a mouse click.
- A hold means keeping your finger still for 0.5 s.
  - A button with a `holdAction` runs that action at 0.5 s and pulses. The release then does nothing.
  - A button without a `holdAction` does nothing after 0.5 s, and nothing at the release either.
  - Any other widget acts at the release, as it does for a tap.
- A swipe is a horizontal drag anywhere on the page, and it changes the page. This also works on a web widget,
  except on a web widget with `sideScroll` set to `true`, where a horizontal drag scrolls the page sideways.
  See [Scroll sideways in a web tile](#scroll-sideways-in-a-web-tile).
  Moving your finger to the left shows the next page, and moving it to the right shows the previous page.
  A swipe is at least 120 points long, and it never fires a button or a link.
- A scroll is a vertical drag, and it scrolls the content under your finger. Today only the web widget scrolls.
  - A fast flick keeps going after your finger leaves the screen, and slows down. This is momentum.
  - Scrolling past the top or the bottom stretches the page, which then springs back, as with a trackpad.
  - On a page that scrolls an inner part, as YouTube Music does, that part scrolls.
  - A slow drag that stops before you lift your finger doesn't keep going.
  - A new touch stops momentum at once. That touch doesn't open a link and doesn't count as a tap.
  - A swipe to another page stops the momentum, and the page changes.
  - A page change, a lock or a screen sleep also stops momentum.
- A slider drag starts on a [slider](#slider) and moves its value. It never changes the page.
  A drag that starts beside a slider and then crosses it changes the page and leaves the slider alone.

A touch doesn't move the cursor, doesn't change the frontmost app, and doesn't activate the app. The one exception is a tap that starts typing mode in a web tile; see [Type in a web tile](#type-in-a-web-tile). The experimental **Touch Other Apps** item can also send a touch to another app; see [Touch in other apps](#touch-in-other-apps).

The app drops every touch in these states:

- The screen is locked, the screen saver is showing, or another user session is active.
- The displays are asleep. The first touch only wakes them.
- **Unlock Edge** is on, and the Edge shows a Space without the panel.
- The **Dashboard** switch is off.

With **Touch Other Apps** on, a touch in the last two states goes to the app under your finger instead. See [Touch in other apps](#touch-in-other-apps). The app still drops touches in the first two states.

The app opens the touch device at start and holds on to it, so that macOS doesn't map touch to the main display. That needs the Input Monitoring permission. Without it, macOS maps touch on the Edge to the main display, and a touch moves the cursor there. See [Signature and permissions](#signature-and-permissions).

The touch device of the Edge is a USB device, so a video-only link, such as DisplayPort or HDMI alone, gives no touch. The `touch` log category shows the state of the device:

- `device match` means the app found the touch device.
- `no touch device` means macOS sees no touch device for the Edge, at start or after it was removed.
  Connect a USB-C cable that carries data from the Edge to the Mac, and the app finds the device without a restart.

When the panel is on the Edge and the touch device has been missing for 5 s, the [menu bar item](#the-menu-bar-item) shows a warning. The 5 s give the USB device time to come up after the display when you plug the Edge in. The warning goes away once the app finds the device. There's no warning before the app has the Input Monitoring permission, or when the Edge isn't connected.

In [private mode](#run-an-isolated-instance) (`LEDGE_HOME`), the app never opens the touch device.

### Mouse and trackpad

A horizontal mouse drag changes the page, just like a swipe. The direction, the minimum length and the rules for buttons, web widgets and sliders are the same as for a swipe. Pressing for 0.5 s or more before you drag doesn't change the page.

A horizontal scroll with a thumb wheel or a trackpad changes one page per gesture. A scroll that moves the content to the left shows the next page. A vertical scroll still scrolls a web widget.

On a web widget with `sideScroll` set to `true`, a mouse drag goes to the page, as in a browser, and a horizontal scroll scrolls the page sideways. Neither changes the page. See [Scroll sideways in a web tile](#scroll-sideways-in-a-web-tile).

### Page indicator

When the page changes, a small pill shows at the bottom center of the dashboard. It has one dot per page, with the dot of the current page filled, and the name of the page. A layout with more than 10 pages shows text such as `3 / 12` instead of dots. The pill shows for 1.5 s and then fades out, and another page change starts the 1.5 s again.

Every source of a page change shows the pill: touch, mouse, scroll, `ledgectl page`, the `page` action and the menu. The pill doesn't show for a layout with only one page, or when the app starts. It takes no touch and no focus, so a tap under the pill goes to the tile below it.

### Page slide

Page changes slide: the old page moves out as the new page comes in. The slide takes 0.3 s and uses a spring with no bounce, and the two pages stay edge to edge. Every source of a page change slides: touch, mouse, scroll, `ledgectl page`, the `page` action and the menu.

The next page comes in from the right, also when you go from the last page to the first. The previous page comes in from the left, also when you go from the first page to the last. For a change by page name or index, the page order sets the direction. The page pill stays above the pages and doesn't move.

During a slide, the new page takes taps and swipes right away, and the old page takes no input. A second page change during a slide goes in the direction of the new change. A layout reload doesn't slide, and with **Reduce motion** on in macOS, no page change slides. The slide adds no config field, and nothing new leaves the Mac.

## Slider

`core.slider` sets the system volume or the brightness of the Edge with a finger drag. The whole tile is a rounded pill, like the ones in Control Center.

```json
{ "id": "volume", "type": "core.slider", "frame": [20, 7, 6, 2],
  "config": { "control": "volume", "label": "Volume" } }
```

| Field | Meaning |
|---|---|
| `control` | Necessary. `volume` or `edgeBrightness`. Another value makes an error tile. |
| `label` | Optional. The name for VoiceOver, at most 40 characters. The default is `Volume` or `Edge`. The tile shows no label. |
| `muteTap` | Optional. `true` or `false`. The default is `true` for `volume`. `true` with `edgeBrightness` makes an error tile. |

- Use 1×3 for a compact vertical pill. Full-size pills require at least 2×4 or 4×2. Other sizes, such as 2×2 or 3×3, show an error tile.
- The shape of the tile sets the direction. A tile that is taller than it is wide is vertical: the fill grows from the bottom, and dragging up raises the value. Any other tile is horizontal: the fill grows from the left, and dragging right raises the value.
- The volume pill has a cyan speaker and a pale blue fill. Edge brightness has an amber sun and a pale gold fill. Both use a charcoal track.
- The small handle marks the level. It grows during a drag, and the percentage appears at the far end. At high levels the percentage moves to the center to stay clear of the handle.
- The value moves by the distance of your drag, so it never jumps to where your finger is. A drag of 4 points or less changes nothing.
- A tap on the pill changes nothing, and neither does a still hold followed by a lift.
- After you lift your finger, the pill keeps the dragged value until the tile gets the new value, for at most 1 s.
- On a `volume` slider, a tap on the speaker icon mutes the volume, and a second tap unmutes it. `"muteTap": false` turns this off.
  A drag that starts on the icon changes the level, the same as anywhere else on the pill. If the handle crosses the speaker, tap the visible part of the speaker to mute. A tap on the handle does nothing.
  A muted slider shows a dimmer fill and a white `speaker.slash` icon, and dragging a muted slider changes the level and unmutes.
- The mouse works the same way: drag on the pill.
- Volume:
  - The slider follows the default output device and shows every change, including ones from a volume key or another app.
  - If the device has no volume control, the tile shows `No volume control`, and a drag does nothing.
  - The app uses the public CoreAudio API.
- Edge brightness:
  - The app sets the brightness of the Edge over DDC/CI, with VCP code `0x10`.
  - The tile shows the value that the Edge reports, including after a change with the buttons on the Edge. It reads the value again on wake, on a display change and when the page shows.
  - If the Edge doesn't answer, the tile shows `Edge does not answer`, and a drag does nothing.
  - During a drag, the app sends at most one value every 50 ms.
- A `core.button` can make the same change with a `level` action in `action` or `holdAction`. See [Actions](#actions).
- The app only starts the volume and brightness services when the layout needs them, which means a slider or a `level` action on a button.
- In [private mode](#run-an-isolated-instance), a `level` action fails with the cause `not available`.

The services publish two topics. Scripts can read them with `ledgectl state get`, but can't write them.

| Topic | Value |
|---|---|
| `core.volume` | `{"level": 0.42, "muted": false}`, or `{"problem": "no-volume-control"}` |
| `core.edge-brightness` | `{"level": 0.95, "raw": 95, "max": 100}`, or `{"problem": "no-answer"}` |

`level` is a number from 0 to 1, and `raw` and `max` are the numbers that the Edge reports. The app deletes both topics at start, so an old value never shows.

## GitHub pull requests

```json
{"id":"github","type":"core.github","frame":[4,5,4,4]}
```

This 4×4 or larger tile uses the active GitHub CLI account on github.com. Install `gh` in `/opt/homebrew/bin`, `/usr/local/bin` or `/usr/bin` and run `gh auth login` if needed. The [sample dashboard](examples/session-dashboard.json) puts it beside the system graph.

- **Review** lists open PRs that request your review, oldest first. The age starts when the author opened the PR.
- **Approved** lists your open PRs with approval, newest update first. Each row shows the checks on the latest commit. Approval alone does not mean a PR can merge.
- Both tabs exclude drafts. Counts show all matches. Each tab loads up to 50 PRs, three per page. Swipe vertically or tap the branch icon to advance. Tap a row to open the PR in your browser. No tap submits a review. Set `"config":{"showApproved":true}` to start on Approved.

The tile refreshes every two minutes. If GitHub is unavailable, check `gh auth status` and the account's repository access. The feed uses the private `core.github` topic. See [State](#state).

## Session inbox

```json
{"id":"inbox","type":"core.attention","frame":[6,0,8,4]}
```

The minimum size is 8×4. **Needs you** shows requests first. Tap **All** for open sessions, or tap the quiet state. Swipe vertically or tap the range for another page of three rows. Set `"config":{"showAll":true}` to start on All. A rise in the request count returns the tile to Needs you. No extra permission is required.

The tile checks these sources every five seconds outside private mode:

- T3 Code. Ledge reads `~/.t3/userdata/statev2.sqlite` and `environment-id` in read-only mode. It shows up to 24 unresolved Claude and Codex runtime requests and up to 64 running or unsettled threads. Approvals and blockers come first, then questions, then explicit reviews. The tile excludes archived and deleted threads. A T3 schema change can break this source.
- Local sessions. Ledge checks process names, IDs, terminals and elapsed times with `ps`. It matches Claude Code metadata from `~/.claude/sessions` and the existing Claude hooks. It reads up to 256 directory entries and 64 KiB per file. Claude Desktop Code sessions need a live session record. The tile checks the default tmux server for pane IDs, folder names and session names. It includes up to 64 local sessions. It does not read terminal contents or command arguments.
- **Open** means the session exists but the source has no confirmed activity state. Standalone Codex terminals need the optional approval hook below. The tile excludes desktop chat history, Codex Desktop and headless helper processes. Times show request age, the last T3 update, the last Claude state change or process age when no state is available.

The private feed stays on the Mac. If it exceeds the state size limit, the tile drops sessions before requests. Tap a T3 row to open its HTTPS thread link via macOS. The link includes the environment and thread IDs and can reach `app.t3.codes`. A local row with a chevron activates the terminal or Claude Desktop app, which may open on another conversation. With one attached tmux client and a known terminal, a tap selects the exact pane. The tile never answers a request.

### Standalone Codex approvals

Copy [codex-approval.py](examples/codex-approval.py) to `~/.config/ledge/codex-approval.py`. Merge [codex-hooks.json](examples/codex-hooks.json) into `~/.codex/hooks.json`. Adjust the Python 3 path if necessary. Review and trust the six entries with `/hooks` in Codex. Restart existing clients if necessary.

The hook observes permission requests in local Codex terminals. It never grants or denies access. It reads at most 1 MiB of input. A private file per process in `~/Library/Caches/io.github.alanjose10.Ledge/approvals` holds the category, time and a digest of the session, turn and tool identifiers. No command, arguments or prompt text go into the file. Nothing leaves the Mac.

Codex has no separate hook for the decision. The row clears on a matching tool result, turn end, interrupt, session end or next prompt. A long command can keep the row visible after approval. Concurrent requests in one process share one marker. Ledge ignores markers after one hour or when the process exits.

## Claude Code sessions

The `claude.sessions` widget shows one row per Claude Code session. A row shows the project, the title of the session, the state, and the time since the state changed. The project is the last part of the first session folder that the app sees, and it stays the same if the session moves to another folder. In tmux, the row starts with the tmux session name: `[work] project`.

| State | Color | Meaning |
|---|---|---|
| `needs-you` | orange | Claude Code waits for you: a permission dialog, a question, or an input request. |
| `working` | accent color | Claude Code works on a prompt. |
| `done` | green | Claude Code stopped and waits for the next prompt. |
| `idle` | gray | The session started and has no prompt yet. |

Tiles at least five rows tall show the title below the project and the elapsed time below the state when all sessions fit. Longer lists switch to compact rows.

Rows are sorted by state: `needs-you`, `working`, `done`, `idle`. Within a state, the row with the most recent change comes first, and rows with the same state and the same time are sorted by session id.

A `needs-you` row has an orange tint across the whole row and a bold project name. It also shows the message from Claude Code, if there is one. At 10 or more columns, it shows the text `needs you` before the time too.

Tiles with 5 or more rows use larger rows than 4-row tiles, so you can read them from further away. On the Edge, an 8×4 or 8×5 tile shows 5 rows, and an 8×9 or 12×9 tile shows 10 rows. If there are more sessions than that, the last row shows `+N more`.

Tap a row to bring the terminal app of that session to the front. The app only brings forward a terminal app that is already open. It never opens an app, and it never brings the dashboard itself to the front. macOS can refuse the activation.

```json
{ "id": "sessions", "type": "claude.sessions", "frame": [0, 0, 8, 9] }
```

### Add the hooks

The hooks ship as a Claude Code plugin, `ledge`, in `claude-plugin/`. The repository root is a local plugin marketplace with the same name. Neither the app nor `ledgectl` writes your Claude Code settings.

1. Run `make app` and `make install`. The plugin runs `$HOME/.local/bin/ledgectl`, so keep the default `BINDIR`.
2. Add the marketplace and install the plugin:

   ```sh
   claude plugin marketplace add /path/to/this/repository
   claude plugin install ledge@ledge
   ```

   These commands add `extraKnownMarketplaces` and `enabledPlugins` to `~/.claude/settings.json`.
   If that file is a symlink, they write to the target file and leave the symlink in place.
   You can also add the two keys yourself, and Claude Code installs the plugin at the next session start:

   ```json
   "extraKnownMarketplaces": {
     "ledge": {"source": {"source": "directory", "path": "/path/to/this/repository"}}
   },
   "enabledPlugins": {"ledge@ledge": true}
   ```

3. If your settings still have `ledgectl claude-hook` entries from an older version, remove them.
   Claude Code doesn't merge a plugin hook with the same hook in your settings, so each event would run twice.
4. Start a new Claude Code session. `/plugin` shows `ledge` with 13 hooks.

Claude Code reads the plugin straight from the repository and doesn't copy it, so a change to `claude-plugin/` takes effect at the next session start.

Each hook entry runs `"$HOME/.local/bin/ledgectl" claude-hook 2>/dev/null || true` and has `"async": true`, so Claude Code doesn't wait for it. While the binary is missing, for example during `make app`, the hook prints nothing and exits with `0`. `ledgectl claude-hook` never prints, always exits with `0`, and stops after 400 ms. When the app isn't running, the hook does nothing.

### What leaves the hook

`ledgectl claude-hook` reads the hook payload on stdin and sends only these eight fields to the app: `session_id`, `hook_event_name`, `cwd`, `tool_name`, `notification_type`, `message`, `session_title` and `source`. It cuts each field to a maximum length. If `session_id` or `hook_event_name` is empty, it sends nothing. It also sends the time and the bundle identifier of the terminal app.

In tmux (when `TMUX` and `TMUX_PANE` are set), it also runs `tmux display-message -p -t "$TMUX_PANE" '#S'` and sends the session name, up to 64 characters. That call has a limit of 150 ms, and if it fails or takes longer, the hook sends no name. If `tmux` isn't on `PATH`, the hook looks in `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`.

The prompt text, the tool input, the tool output and the transcript path never leave `ledgectl`.

Each session has the topic `claude.session.<id>`. The `claude.` namespace is reserved, and only `ledgectl claude-hook` writes these topics. `SessionEnd` removes the row, and a row with no event for 6 hours expires. If Claude Code crashes, no `SessionEnd` arrives and the row stays. To remove it, run `ledgectl state list claude.session` to find its topic, then `ledgectl state delete claude.session.<id>`.

### Known limits

- When you deny a permission dialog, Claude Code sends no event, so the row stays in `needs-you` until the next prompt.
- When Claude Code runs two calls of the same tool at once, the end of one call can clear `needs-you` while the dialog of the other call is still open.

## Now playing

The `core.now-playing` widget shows what's playing in Google Chrome. The only music sources are a YouTube Music tab (`music.youtube.com`) and a YouTube video tab (`www.youtube.com/watch`), and a YouTube Music tab comes before a YouTube tab. The app reads the tab title every 5 s and skips incognito windows.

```json
{ "id": "music", "type": "core.now-playing", "frame": [8, 0, 8, 4] }
```

The widget shows a line of text and three controls: previous, play/pause and next. The size is at least 6×4, and a wider tile gives the text and the controls more room. A tile that's 12 or more columns wide and 7 or more rows high uses the large look, with bigger artwork and a bigger title. A title that's too long ends in "…". It gets one line when there's a second line under it, and two lines otherwise.

For a YouTube video, the text is the video title. For YouTube Music, it's the song name, but in some states that site leaves the song name out of its tab title, and the text is then `YouTube Music`. Chrome doesn't say whether the tab is playing, so the widget has no play state, no artwork and no progress bar.

The app reads the tab title through Apple Events, so it needs the Automation permission for Google Chrome:

- The app never asks for the permission when it reads the title. Until you answer the prompt, the widget shows "Tap play/pause to allow Ledge to control Google Chrome".
- Tap play/pause once, and macOS asks for the permission. Click **Allow**.
- If you denied it, the widget shows "Allow Ledge to control Google Chrome" and the settings path. Open **System Settings > Privacy & Security > Automation**, and under **Ledge**, turn on **Google Chrome**.

The controls send the system media keys, which need the Accessibility permission. Without that permission, macOS drops the keys silently, so the app sends no key and the command fails. `ledgectl media` then prints `action_failed`, and the widget shows "Allow Accessibility to use the controls" under the title. The controls stay enabled, so a tap tries again.

To grant the permission, choose **Grant Accessibility Permission…** in the menu bar item, then turn on **Ledge** in the Accessibility settings. An ad-hoc build can lose the permission on every build. See [Signature and permissions](#signature-and-permissions).

A media key only goes out when the app has seen a YouTube tab with a title in the last 15 s. Without that tab, the command fails, and `ledgectl media` prints `action_failed`. The reason is that macOS starts the Music app when it gets a media key and no media app is running. The app never opens Chrome or a music app.

To control the music from a script or a button, use `ledgectl media toggle|next|previous` or a button with the `media` action. The app publishes the track to the topic `core.now-playing`.

## Web widget

The `core.web` widget shows a web page in a tile.

```json
{ "id": "status-page", "type": "core.web", "frame": [16, 0, 8, 4],
  "config": { "url": "https://example.com/status", "refreshSeconds": 300, "zoom": 0.8 } }
```

| Field | Range | Meaning |
|---|---|---|
| `url` | `https://`, `http://` or `file://` | The page. A web URL needs a host. A file URL must be a local file. |
| `refreshSeconds` | 5 to 86400 | Optional. The widget loads `url` again at this interval. |
| `zoom` | 0.25 to 4 | Optional. The page zoom. The default is 1. |
| `autoplay` | `true` or `false` | Optional. The default is `false`. `true` lets the page start media with no tap. |
| `keepData` | `true` or `false` | Optional. The default is `false`. `true` keeps the cookies and site data of the tile after a restart. |
| `keyboard` | `true` or `false` | Optional. The default is `false`. `true` lets a tap on a text field of the page start typing mode. See [Type in a web tile](#type-in-a-web-tile). |
| `sideScroll` | `true` or `false` | Optional. The default is `false`. `true` makes a sideways gesture on the tile scroll the page sideways instead of changing the page. See [Scroll sideways in a web tile](#scroll-sideways-in-a-web-tile). |

The tile identifies itself as Safari, so pages that check the browser still load. Web tiles hide their scroll bars, in the page and in its embedded frames, but the page still scrolls. By default, a page plays no sound or video until you tap it. Set `autoplay` to `true` to let the page start media on its own. A music player needs this to get from an ad to the song, and from one song to the next.

The widget gets taps, drags and scrolls. It only gets keyboard input in typing mode, on a tile with `keyboard` set to `true`. Its page also gets keyboard input in its **Open Web Tile** window. To sign in on a tile with `keepData`, use **Open Web Tile** in the menu bar item. See [Open a web tile in a window](#open-a-web-tile-in-a-window).

A web tile stays loaded when its page isn't showing. Its media keeps playing, and the page doesn't reload when you come back. While hidden, the tile gets no touch, and the 120 s return to `url` and `refreshSeconds` keep running. WebKit treats the hidden page as a background tab, so it can slow down the timers of the page. A layout change to the `config` or the `id` of a tile gives the tile a new page.

Navigation limits:

- A link in the page can go to any `https` or `http` page.
- A `file://` page can only go to files in the folder of the `url` file.
- A link that opens a new window does nothing. The widget refuses downloads, pop-ups, page dialogs and other URL schemes.
- After 120 s with no input, a tile that is on a different host goes back to `url`.
- The page has no context menu.
- By default, the widget keeps no site data, so no cookies and no cache stay after the app stops.
- With `keepData`, the tile keeps its cookies and site data after a restart, in a store of its own. For example, a consent page that you answer once doesn't show again.
- No two tiles share a store. The `id` of the tile selects its store, so a new `id` gets a new, empty store.
- When the `url` page doesn't load, the tile shows "Page not available" and a **Retry** button.

WebKit keeps each store in a folder with a UUID name, `~/Library/WebKit/io.github.alanjose10.Ledge/WebsiteDataStore/<UUID>/`, where the UUID comes from the tile `id`. The app doesn't remove a store on its own when you remove its tile or change its `id`. Use **Unused Web Data** in the menu bar item to remove those old stores. See [Remove unused web data](#remove-unused-web-data). To remove the site data of all tiles, stop the app and then remove the `WebsiteDataStore` folder.

### Remove unused web data

**Unused Web Data** in the menu bar item has a submenu with two items:

- A line that you can't click. It says how many old tile stores there are and how much space they take, for example `3 old tile stores, 42 MB`. With one store it says `1 old tile store, …`. Sizes are in decimal megabytes, rounded to the nearest whole number. Below 1 MB it shows `<1 MB`.
- **Remove Unused Web Data**. A click removes the stores on that line: the cookies, site data and sign-ins of old tiles. There's no confirmation dialog. Opening the submenu and clicking the item is the confirmation, so the front app keeps the keyboard.

A store is old when no `core.web` tile with `keepData: true` in the current layout uses it, on any page. A tile with a size or config problem still keeps its store. Only `keepData` set to the JSON value `true` counts. Folders without a UUID name are never removed. The menu can't name the old tile, because the UUID doesn't give back the tile `id`.

- With no old store, the line says `No unused web data`, and **Remove Unused Web Data** is off.
- When the layout file has an error or no layout is loaded, the line says `Fix the layout first`, and **Remove Unused Web Data** is off.
- The app reads the folders and their sizes each time the submenu opens. It doesn't keep a list.
- Just before it removes anything, the app reads the layout and the folders again. It only removes the stores from the line that are still unused, so a tile that comes back in the layout keeps its store. A layout error at that moment stops the removal.
- While a removal runs, **Remove Unused Web Data** is off.
- WebKit refuses to remove a store that a web view still uses. That store stays, and the next scan shows it again.
- The log gets the number of removed, failed and skipped stores at info level, with no UUID or path.
- The item doesn't exist in private mode, because private mode makes no menu bar item. It also doesn't show when you run the bare binary from `swift build`, which has no bundle id.

### Scroll sideways in a web tile

Normally a sideways gesture on a web tile changes the dashboard page. Set `sideScroll` to `true` on a tile whose page scrolls sideways, such as the rows of YouTube, to scroll it instead.

```json
{ "id": "videos", "type": "core.web", "frame": [0, 0, 8, 4],
  "config": { "url": "https://www.youtube.com", "keepData": true, "sideScroll": true } }
```

On such a tile:

- A horizontal touch drag scrolls the content under your finger sideways. A fast flick keeps going with momentum, the same way a vertical scroll does, and a new touch stops it.
- A vertical touch drag scrolls up and down as before. The direction of a drag is fixed once it moves past a few points, so one drag never scrolls both ways.
- A mouse drag goes to the page, as it does in a browser, so it can select text or drag a slider of the page.
- A horizontal scroll from a thumb wheel or a trackpad scrolls the page sideways, momentum included.
- A tap and a hold work as on any other web tile.
- None of these gestures change the dashboard page.

The app decides at the start of each gesture. A gesture that starts on the tile stays with the page, even when it moves off the tile. A gesture that starts outside the tile changes the page as usual, even when it moves over the tile.

To change the page, swipe, drag or scroll outside the tile. A tile that fills the whole page leaves no room for that, so use `ledgectl page`, an action, or the menu bar item instead.

`sideScroll` has no effect in **Touch Other Apps** and in the **Open Web Tile** window. A tile with a layout problem changes the page as usual. A `sideScroll` value that isn't `true` or `false` is a config error. On a tile that shows another config error, a sideways gesture does nothing.

### Type in a web tile

Set `keyboard` to `true` on a tile to type into its page, for example to search for a song in YouTube Music. The dashboard then takes the keyboard in "typing mode", for that tile only.

```json
{ "id": "music", "type": "core.web", "frame": [0, 0, 12, 9],
  "config": { "url": "https://music.youtube.com", "keepData": true, "autoplay": true, "keyboard": true } }
```

Typing mode starts when you tap a text field in the page: a text `input`, a `textarea` or an editable element. The tap has to land on the field itself. A tap on a label or an icon that then moves focus to a field doesn't start typing mode. The field has to get focus 1 s or less after your tap on the same tile. The app records the time of the tap itself, so a page that moves focus to a field without a tap gets no keyboard. Each tap starts typing mode only once.

When typing mode starts, the app notes which app is in front and makes the panel the key window. The dashboard doesn't become the active app. The panel takes the keyboard while the noted app stays active.

Typing mode ends on any of these events:

- The text field loses focus.
- You press Esc or Return. The page gets the key first, so a search runs, and then typing mode ends.
- You tap or click outside the tile: on another tile, on another window or on another display.
- The dashboard page changes, or the tile loads a new web page.
- The screen locks, the screen saver starts, the Mac or the displays sleep, or another user session becomes active.
- A layout reload removes the tile, or sets `keyboard` to `false`.
- 60 s go by without a key press.

When typing mode ends, the page loses the keyboard and the panel stops being the key window, so your keys go back to the app in front.

While typing mode is on, the tile has a blue border and a keyboard symbol in its top right corner. When you see them, your keys are going to the dashboard.

A tap on a `keystroke` button during typing mode ends typing mode first. The app then waits, for at most 0.5 s, until the noted app is in front again, and the button sends its keys to that app. A button tapped up to 2 s after typing mode ends also waits. If a dashboard window still has the keyboard after the wait, the button sends no key, and the action fails with the cause `dashboard has the keyboard`.

A layout change to `keyboard` gives the tile a new page. The simulator window takes the keyboard in typing mode the same way the panel does.

### Open a web tile in a window

Outside typing mode, the panel takes no keyboard input. To sign in, search or type in a page, open the tile in a window:

1. Set `keepData` to `true` on the tile.
2. In the menu bar item, choose **Open Web Tile**, and then the tile.
   Each entry shows `<page name> · <widget id> (<host of the url>)`.
3. Use the page in the window that opens.
4. Close the window, and the page goes back into the tile.

How the window behaves:

- The window comes to the front and takes the keyboard, but the dashboard doesn't become the active app, and the menu bar stays with the app in front. This is necessary because a touch from the Edge can't activate the dashboard.
- The live page of the tile on the panel moves into the window itself, with no copy made, so media keeps playing and the page doesn't reload.
- While the page is in the window, the tile shows **In a window · tap to bring back**. A tap on the tile closes the window and puts the same page back in the tile, the same as the close button. To bring the window to the front, choose **Open Web Tile** again.
- In the window, the page zoom is 1. Back in the tile, the page gets the `zoom` of the tile again.
- The 120 s return to `url` and `refreshSeconds` stop while the page is in the window, and start again when it comes back.
- Typing mode of the tile doesn't start while the page is in the window. The window itself takes typing.
- The simulator has its own pages, and a page in the simulator never moves.
- When the panel has no page for a tile, the entry of that tile shows "not loaded", and you can't choose it.

The toolbar of the window has these items:

- **Back**, **Forward** and **Reload**.
- The address field. Press Return to load the address. An address without a scheme gets `https://`. The field only accepts `https` and `http` addresses.
- **Clear Site Data**. It asks you to confirm, then removes all cookies and site data of the tile and loads `url` again. That signs you out of the sites of the tile.

Pop-ups:

- In the window, a page can open a pop-up, for example a Google sign-in. The pop-up opens in a second window above the first.
- The pop-up shares the store of the tile, so `window.opener` works.
- When the page of the pop-up closes itself, the pop-up window closes.
- A pop-up only opens for an `https`, `http` or `about:blank` address. The tile itself still opens no pop-ups.
- A window can have at most 4 pop-ups at a time, and the page can't open a fifth.

Closing the window:

- When the window closes, the same page goes back into the tile. It stays where the window left it and doesn't reload.
- When the window closes, your keys go to the app in front.
- A `keystroke` button sends its keys to the app in front, even while the window has the keyboard.
  The window and its pop-ups then lose the keyboard. To type in the window again, click it, or choose **Open Web Tile** again.
- If a dashboard window keeps the keyboard, the button sends no key, and the action fails with the cause `dashboard has the keyboard`.
- Choosing the same tile again brings its open window to the front.
- When a layout change removes the tile, or changes its `config` or its `id`, the window closes, and the tile gets a new page.

Other limits:

- The window uses the store of the tile. The sign-in stays in that store only, and no other tile or Safari profile gets it.
- The window identifies itself as Safari, as the tile does.
- The sign-in survives a restart until the site ends it. A new tile `id` gets a new, empty store, so you have to sign in again.
- The window refuses downloads, file uploads, the camera, the microphone, the location and other URL schemes.
- When the web content process of the window stops, the page reloads. If it stops a second time within 10 s, the window shows the stopped page and doesn't reload it.

## Security

- `LEDGE_HOME` comes from the environment of the process that starts the app. That process is trusted, as the layout file is, and no socket request can change it.
- The app has no network port. `ledgectl` talks to the app through a Unix socket, `ledge.sock`, in the config folder.
- The socket has mode `0600` and the config folder has mode `0700`, so only your user can connect.
- If the config folder is a symlink or isn't a folder, the app doesn't use it. The app then runs with no socket and no `state.json`, and the menu bar item shows the error.
- The socket accepts at most 64 connections at the same time. The app closes any new connection above that number at once.
- The socket can only run the `page` and `media` actions. It refuses every other kind, including `timer` and `level`, with the error `forbidden`.
  A `level` action from a script could wear out the memory of the Edge.
- `shell` and `keystroke` actions only come from `layout.json`. A process that can write `layout.json` can already run code as your user.
- The `core.`, `claude.`, `weather.` and `timer.` prefixes are reserved for the app, and the socket can't publish to them or delete from them. Only the `claude-hook` operation writes `claude.` topics. The one exception is that the socket can delete a session row, `claude.session.<id>`.
- The app never edits the Claude Code settings. Only eight fields of a hook payload, the terminal and the tmux session name go to the app.
  See [What leaves the hook](#what-leaves-the-hook).
- The app runs one fixed AppleScript, which reads the tab URLs and titles of Google Chrome and changes nothing.
  No socket request, state value or web page can change the script or start an app.
- The socket can't read or write the private topics, which are `core.github`, `core.attention`, `calendar` and every topic under `calendar.`. They aren't in `state.json`.
- The brightness service only writes VCP code `0x10`, and only to the Edge. It checks the EDID of the monitor before the first write.
  It loads three private `IOAVService` functions of IOKit at run time. If a macOS update removes one of them, the Edge brightness isn't available, but the app still runs.
- **Touch Other Apps** uses the private function `CGEventSetWindowLocation` and event field 51 (the window number).
  It only posts events to a single app, never to the system event tap. If the function is missing, the app drops the touch.
- The weather service sends requests to Open-Meteo (`geocoding-api.open-meteo.com` and `api.open-meteo.com`).
  Only the city name (once) and the position of the city leave the Mac, with no account and no key.
- With a GitHub tile, the GitHub CLI sends two fixed pull request searches in one authenticated GraphQL request to github.com. A tap opens the selected PR URL.
- Private mode skips GitHub and weather requests. The app makes no other network calls of its own.
  The sliders, the **Dashboard** switch and **Touch Other Apps** send nothing off the Mac.
- The web widget only gets keyboard input in two places. See [Type in a web tile](#type-in-a-web-tile) and [Open a web tile in a window](#open-a-web-tile-in-a-window).
  - Typing mode, on a tile with `keyboard: true`. Only a real tap on a text field starts it.
  - The **Open Web Tile** window of a tile, and its pop-ups. A `keystroke` button takes the keyboard away from them before it sends its keys.
- On a tile with `keyboard: true`, a script from the app reports the focus of text fields to the app. It runs in its own content world, so the page can't post to the app.
  The app only accepts the two messages `in` and `out`. The web widget has no other bridge to the app, and a page can't open a window or a URL in another app.

## Signature and permissions

A `keystroke` action, the now-playing controls and **Touch Other Apps** need the Accessibility permission. The Calendar tile needs the Calendar permission, and the timer notification needs the Notifications permission. See [Calendar and Notifications](#calendar-and-notifications).

macOS ties the Accessibility permission to the signature of the app. An ad-hoc signature changes with every build, so the app loses the permission after each `make app`. To keep the permission, sign the app with a stable identity.

Create a self-signed code signing certificate once:

1. Open Keychain Access.
2. Choose **Keychain Access > Certificate Assistant > Create a Certificate…**.
3. Type a name, for example `Ledge Signing`.
4. Set **Identity Type** to **Self Signed Root**.
5. Set **Certificate Type** to **Code Signing**.
6. Click **Create**.

Build the app with that identity:

```sh
CODESIGN_IDENTITY="Ledge Signing" make app
```

Then grant the permission:

1. Start the app with `open build/Ledge.app`.
2. Tap a `keystroke` button, or choose **Grant Accessibility Permission…** in the menu bar item.
   **Grant Accessibility Permission…** also shows while **Touch Other Apps** is on.
3. In **System Settings > Privacy & Security > Accessibility**, turn on **Ledge**.
4. If Ledge isn't in the list, click **+** and choose `build/Ledge.app`.

If you build with a different identity, macOS asks for the permission again.

### Input Monitoring

Touch on the Edge needs the Input Monitoring permission. See [Touch](#touch).

- The app asks once, on the first start with the Edge connected.
- To grant it later, choose **Grant Input Monitoring Permission…** in the menu bar item.
  Then turn on **Ledge** in **System Settings > Privacy & Security > Input Monitoring**.
- After you grant it, open the menu bar item, and the app tries again to open the touch device.
- A stable signature keeps the permission across builds. An ad-hoc build loses it, the same as the Accessibility permission.

### Calendar and Notifications

- `core.calendar` needs the Calendar permission with full access to events. The app asks on the first start with a calendar tile in the layout.
  To grant it later, choose **Grant Calendar Access…** in the menu bar item. See [Calendar](#calendar).
- The notification at the end of a timer needs the Notifications permission with alerts and sound. The app asks the first time a timer starts.
  There's no menu item for it, so to change it, use **System Settings > Notifications > Ledge**.
  Without the permission, the timer still works and only the tile pulses.
- A stable signature keeps both permissions across builds. An ad-hoc build can lose them.
- In [private mode](#run-an-isolated-instance), the app asks for neither.

## The menu bar item

The menu bar item shows a grid symbol. It shows a warning symbol instead when the layout file has an error, or when the Edge has no touch device. The menu has these items:

- The layout error, if there is one.
- **Socket not available**, if the socket didn't start. `ledgectl` then can't connect.
- **Edge touch not connected: connect the USB-C cable again**, if the panel is on the Edge but the Edge has had no touch device for 5 s. See [Touch](#touch).
- **Grant Input Monitoring Permission…** opens the Input Monitoring settings. It only shows when the app doesn't have the permission,
  and never in private mode. See [Touch](#touch).
- **Grant Calendar Access…** asks for the Calendar permission if you haven't decided yet. If you denied it, the item opens the Calendars settings.
  It only shows when the app doesn't have full access and the layout has a `core.calendar` widget.
- **Grant Accessibility Permission…** opens the Accessibility settings. It only shows when the app doesn't have the permission, and either the layout has a `keystroke` action, a `media` action or a `core.now-playing` widget, or **Touch Other Apps** is on.
- **Dashboard** shows or hides the dashboard. A switch on the right of the row shows that it's on. See [Dashboard On/Off](#dashboard-onoff). The item sits above **Reload Layout**, with a separator below it.
- **Reload Layout** loads the layout file again.
- **Open Layout File** opens `layout.json` in its default app.
- **Reveal Config Folder** shows the file in the Finder.
- **Page** chooses the page.
- **Open Web Tile** moves the page of a `core.web` tile with `keepData` into a window. It only shows when the layout has such a tile. See [Open a web tile in a window](#open-a-web-tile-in-a-window).
- **Unused Web Data** shows how many WebKit stores of old web tiles are on disk, and removes them. See [Remove unused web data](#remove-unused-web-data).
- **Display** chooses the display for the panel. **Automatic** chooses a display named `XENEON EDGE`, or else a 2560×720 display. The main display isn't available.
- **Unlock Edge** keeps the panel on only one Space of the Edge. See [Unlock the Edge](#unlock-the-edge).
- **Experimental: Touch Other Apps** sends taps and scrolls on the Edge to the app under your finger. It's off by default. See [Touch in other apps](#touch-in-other-apps).
- **Show Simulator** shows or hides the simulator window.
- **Start at Login** starts the app when you log in. See [Start at login](#start-at-login).
- **Quit Ledge** stops the app.

## Dashboard On/Off

Use this to turn the dashboard off for a while, so that the Edge shows a normal desktop. Flip the **Dashboard** switch in the menu bar item; the switch shows that the dashboard is on. A click on the title also flips the switch, and the menu stays open after the click. The app saves the setting, which is on by default. In [private mode](#run-an-isolated-instance), the item doesn't apply.

When you turn the dashboard off, the app does these steps in this order:

1. It ends typing mode in a web tile.
2. It closes every **Open Web Tile** window, and each page goes back to its tile.
3. It hides the panel.

While the dashboard is off:

- The web tiles stay loaded, and music in a web tile keeps playing.
- The socket, the state, the services, the timers and the timer notifications run as before.
- A display change doesn't show the panel.
- The app keeps the touch device, so a touch never moves the cursor on the main display.
- A touch does nothing. With **Touch Other Apps** on, it goes to the app under your finger. See [Touch in other apps](#touch-in-other-apps).
- Any momentum in progress stops.

When you turn the dashboard on, the panel shows on the Edge. With **Unlock Edge** on, it shows on the Space that the Edge shows now. If no Edge is connected, the panel shows when the Edge comes back. The setting survives a restart. The log category `display` shows `dashboard on=<true|false>`.

## Unlock the Edge

Use this to show a normal app on the Edge for a short while, for example a video call. The app saves the setting, which is off by default.

1. Make sure that **System Settings > Desktop & Dock > Displays have separate Spaces** is on. It's on by default.
   Without it, switching Spaces changes all displays.
   Unlock needs at least two desktops on the Edge. To add one, quit the dashboard or unlock it.
   Then move the pointer to the Edge, open Mission Control, and click **+**.
2. Choose **Unlock Edge** in the menu bar item. The panel stays on the Space that the Edge shows now.
3. Move the pointer to the Edge, and press Ctrl-→ or swipe on the trackpad. The Edge shows a normal desktop.
4. Open the app on that desktop.
5. To go back, move the pointer to the Edge and press Ctrl-←.
6. To put the panel back on all Spaces, choose **Unlock Edge** again.

While the Edge is unlocked, Mission Control works on it and shows the desktops of the Edge and their windows, so you can drag a window to another desktop or display there. While it's locked, the panel covers Mission Control on the Edge.

Locking covers every app on the Edge. To get back to an app, do one of these:

- Switch the Edge to the desktop that you use for the panel, not the desktop of the app.
  The panel covers both, so use Ctrl-← or Ctrl-→ with the pointer on the Edge.
  Then choose **Unlock Edge**, and switch to the desktop of the app.
- Choose **Unlock Edge**, open Mission Control, and move the window of the app.

On a Space without the panel, a touch on the Edge does nothing. The app still holds the touch device, so a touch doesn't move the cursor. The dashboard never takes focus, even when it's unlocked.

If the panel ends up on the wrong Space after a display change, switch the Edge to the Space you want for the panel. Then choose **Unlock Edge** twice, and the panel moves to the Space that the Edge shows now.

### Touch in other apps

This feature is experimental. Choose **Experimental: Touch Other Apps** in the menu bar item, and a check mark shows that it's on. The app saves the setting, which is off by default.

- It only acts while **Unlock Edge** is on and the Edge shows a Space without the panel, or while the dashboard is off.
- It needs the Accessibility permission. Without it, the app drops every touch, and the item **Grant Accessibility Permission…** shows.
  See [Signature and permissions](#signature-and-permissions).
- A tap clicks in the window under your finger, and a vertical drag scrolls that window, with momentum.
- A drag that isn't a scroll, a hold, a horizontal swipe, menus and hover don't work.
- Each tap brings the app of that window to the front. The dashboard itself never becomes active.
- The cursor doesn't move.
- The app drops a touch on the desktop, on a menu, on a pop-up, on the menu bar and on a window of the dashboard.
- Use `/usr/bin/log` with the category `touch` to see each dropped touch.

## Start at login

Choose **Start at Login** in the menu bar item, and a check mark shows that it's on. Choose it again to turn it off. The app reads the setting every time you open the menu.

- macOS registers the path of the app, so put the app somewhere stable first, such as `/Applications`.
  If you turn it on for `build/Ledge.app`, macOS starts that build, and `make app` replaces it.
- If macOS needs your approval, the item shows **Start at Login (Approve in System Settings)**.
  Open **System Settings > General > Login Items** and turn on **Ledge**.
- If macOS refuses the change, the item isn't available until the app starts again, and the cause goes to the log.

## Manual panel checklist

- [ ] Compare both GitHub tabs with the active account. Swipe through the PRs, then tap a row and check the browser URL.

- [ ] Check a real Codex permission prompt, then confirm the row clears after the tool result.
- [ ] Tap All and swipe vertically. Check that the dashboard page stays put. Tap a tmux row and verify the selected pane.
- [ ] Tap an inbox request on the Edge. Check that the correct T3 thread opens and the row disappears after an answer.

- [ ] Compare the 12×7 usage tile with the Claude and Codex limits. Check that the tick and reset times advance.

The panel behavior has no automated tests. Do these checks on a second display, after you choose it in the **Display** menu. None of these checks are done yet.

- [ ] The panel shows on all Spaces.
- [ ] The panel doesn't show in Mission Control.
- [ ] The app doesn't show in Cmd-Tab.
- [ ] The panel stays when a full-screen app is on another display.
- [ ] The panel comes back after sleep and wake.
- [ ] The panel comes back after you unplug the display and plug it in again.
- [ ] The panel covers the menu bar on the target display.
- [ ] Each grid cell on the Edge is a square.
- [ ] After a page change and back, the system graph still shows the last minute; its line does not start again.
- [ ] The active app keeps focus after a button tap.
- [ ] A page change shows the page pill for about 1.5 s, and a tap under the pill reaches the tile below it.
- [ ] Every source slides in the right direction: touch, mouse, wheel, trackpad, `ledgectl page`, an action and the menu.
- [ ] The last page slides to the first page, and the first page slides to the last page.
- [ ] Music in a web tile doesn't stop during a slide.
- [ ] Do three fast swipes. The motion is smooth and ends on the right page. With two pages, the second swipe moves in the swipe direction.
- [ ] The page pill stays above the pages and doesn't move during a slide.
- [ ] No tile shows outside the canvas during a slide.
- [ ] A web tile doesn't show outside the canvas during a slide.
- [ ] A tap or a scroll on a web tile of the old page during a slide does nothing.
- [ ] A web tile on the new page isn't blank at the start of a slide.
- [ ] The text of a tile moves together with its background during a slide.
- [ ] With **Reduce motion** on in macOS, the page changes at once.

Weather, calendar and timer checks, on the Edge:

- [ ] The weather tile shows the right content at 2×2, 4×2 and 4×4, and shows °F with `"units": "fahrenheit"`.
- [ ] After 20 minutes with no network, the weather tile shows `Updated HH:MM`. After a wake, it refreshes at once.
- [ ] A new event in Calendar shows up within a few seconds. An event in progress has the highlight, and the highlight goes away when it ends. An all-day event shows at the top of its date.
- [ ] Check that the date column skips empty days and that an event tomorrow moves to Today at midnight.
- [ ] Check that a 4×4 calendar tile shows seven timed events and the all-day line. Check that the times are easy to read.
- [ ] With `calendars` set to one calendar, the events of other calendars go away.
- [ ] Remove the Calendar access. The tile shows `No calendar access`, and the menu item shows.
- [ ] `ledgectl state get calendar.today` fails, and `state.json` has no calendar data.
- [ ] Tap a timer to start, pause and resume it, and hold it to reset it.
- [ ] After a page change or an app restart, the timer shows the right time.
- [ ] When the timer ends, the tile pulses and one notification with a sound shows. Without the permission, only the tile pulses.
- [ ] Start a 2-minute timer, put another app in front, and don't touch the dashboard. The notification comes 2 s or less after the end.

Touch checks, on the Edge, with the Input Monitoring permission:

- [ ] A tap on each widget type operates it, and the cursor doesn't move.
- [ ] Disconnect the USB-C data link of the Edge, but keep the video. After 5 s, the menu bar item shows a warning symbol, and the menu shows **Edge touch not connected**. Connect the link again: both go away, and touch works without a restart.
- [ ] Unplug the Edge, both video and USB. No warning shows. Plug it in again, and no warning flashes.
- [ ] A hold on a button with a `holdAction` runs that action, and the release does nothing.
- [ ] A hold on a button without a `holdAction` does nothing.
- [ ] A swipe changes the page in both directions.
- [ ] A swipe that starts on a button changes the page and doesn't fire the button.
- [ ] A swipe that starts on a web widget changes the page.
- [ ] A swipe changes only one page, even when the finger moves a long way.
- [ ] A mouse drag on a button changes the page, and the button doesn't fire.
- [ ] A mouse drag on a web widget changes the page, and no text gets selected.
- [ ] A mouse drag on a slider moves the slider, and the page doesn't change.
- [ ] One move of the thumb wheel of the mouse on the Edge changes one page. A two-finger trackpad swipe changes one page.
- [ ] In the simulator window, a mouse drag, the wheel and a trackpad swipe change the page the same way as on the Edge.
- [ ] A vertical wheel scroll or trackpad scroll still scrolls a web widget.
- [ ] Press a button with a hold action for 0.5 s, then drag. The hold action runs, and the page doesn't change.
- [ ] A vertical drag scrolls the web widget, and the 120 s return to `url` counts the touch as input.
- [ ] A web tile shows no scroll bars, also with a mouse connected; scrolling still works.
- [ ] On a `sideScroll` tile on `https://www.youtube.com`, a horizontal touch drag scrolls a row sideways in the direction of the finger, a flick keeps going with momentum, and the page doesn't change.
- [ ] On a `sideScroll` tile, a vertical touch drag still scrolls up and down, and a tap still opens a link.
- [ ] On a `sideScroll` tile, a mouse drag goes to the page, and the page doesn't change.
- [ ] On a `sideScroll` tile, the thumb wheel of the MX Master scrolls a row sideways, and the page doesn't change.
- [ ] On a `sideScroll` tile, a two-finger trackpad swipe scrolls a row sideways with momentum, and the page doesn't change.
- [ ] A swipe, a mouse drag, a thumb wheel scroll and a trackpad swipe outside a `sideScroll` tile still change the page, also when they move over the tile.
- [ ] A horizontal touch drag that starts on a `sideScroll` tile and ends outside it doesn't change the page.
- [ ] On a `core.web` tile with `keepData` on `https://music.youtube.com`, answer the consent page and restart the app. The consent page doesn't show again.
- [ ] **Open Web Tile** only shows when the layout has a `core.web` tile with `keepData`, and it lists each such tile.
- [ ] Sign in on two `keepData` tiles, then change the `id` of one of them. **Unused Web Data** shows `1 old tile store`. Click **Remove Unused Web Data**: the submenu then shows `No unused web data`, the other tile is still signed in, and the front app keeps the keyboard.
- [ ] Play music in a `https://music.youtube.com` tile with `autoplay`. Open the tile in a window, and the music continues. Close the window, and the music continues.
- [ ] Open the tile in a window. The tile shows **In a window · tap to bring back**.
- [ ] Tap **In a window · tap to bring back** on the Edge. The window closes, the same page shows in the tile at its zoom, and the music continues. The keys go back to the front app. The log shows "A web tile window closed", and with `--debug` it also shows "A tap on the placeholder".
- [ ] Cover the window with other app windows, then choose **Open Web Tile** for the tile again. The window comes to the front, and you can type in it.
- [ ] Click the window with the mouse. It comes to the front and takes the keys, and the menu bar stays with the other app.
- [ ] In the window, Command-V pastes, and Command-W closes the window.
- [ ] Open a Google sign-in pop-up from the window. You can type in the pop-up.
- [ ] In the window, type in the search field of the page. The search runs.
- [ ] In an "Open Web Tile" window, open the YouTube Music search and press Esc. The search closes, and the window stays open. Do the same in a pop-up.
- [ ] Sign in to Google in the window of a `https://music.youtube.com` tile. Write down the result: Google either accepts the sign-in or shows "This browser or app may not be secure". If a pop-up opens, it closes itself after the sign-in.
- [ ] Close the window. The tile shows the same page, signed in, at the tile zoom, and the page doesn't reload.
- [ ] Type an address without a scheme in the address field, and press Return. The page loads with `https://`.
- [ ] Choose **Clear Site Data**, and confirm. The page reloads, signed out. Restart the app, and it's still signed out.
- [ ] Restart the app. The tile is still signed in.
- [ ] After the window closes, a `keystroke` button sends its keys to the app in front, not to the dashboard.
- [ ] Open the tile in a window, and type in its search field. Then tap a `keystroke` button with Command-V. The keys go to the app in front, and the page gets no paste.
- [ ] After that, type on the keyboard. No key reaches the window. Click the window, and you can type in it again.
- [ ] Do the two checks above with a Google sign-in pop-up as the key window.
- [ ] With the window as the key window, tap a `keystroke` button. The log shows no "Keystroke refused" line.
- [ ] While the window shows, a tap on the panel doesn't make the panel the key window.
- [ ] While the window shows, remove the tile from `layout.json`. The window closes.
- [ ] A `core.web` tile with `autoplay` plays music. Swipe to the next page, and the music continues. Swipe back, and the page shows as before, with no reload.
- [ ] On the next page, a tap where the hidden web tile would be operates the tile that shows, not the web page.

Typing mode checks, on the Edge, with a `core.web` tile on `https://music.youtube.com` with `keyboard: true`:

- [ ] Tap the search field. The tile shows the blue border and the keyboard symbol. Type a song name and press Return. The search runs, and the border goes away.
- [ ] Tap the search field and press Esc. Typing mode ends, and the app that was in front gets the keys again.
- [ ] Note whether the Return key and the Esc key reach the page before typing mode ends, also when the page keeps the field focused.
- [ ] In typing mode, tap a `keystroke` button. Typing mode ends, and the keys go to the app that was in front, not to the dashboard.
- [ ] Outside typing mode, a `keystroke` button sends its keys to the frontmost app, as before.
- [ ] Load a page that focuses a text field on its own, for example with `autofocus`. No border shows, and the keys stay with the app in front.
- [ ] On a tile with no `keyboard` field, a tap on its search field shows no border, and the keys stay with the app in front.
- [ ] In typing mode, click a window on the main display. Typing mode ends.
- [ ] In typing mode, swipe to the next page. Typing mode ends.
- [ ] In typing mode, lock the screen. After you unlock it, typing mode is off.
- [ ] In typing mode, wait 60 s without pressing a key. Typing mode ends.
- [ ] In typing mode, quit the app that was in front. When typing mode ends, no dashboard window keeps the keyboard.
- [ ] After typing mode ends, type in the front app. No key reaches the tile.
- [ ] Do the check above for each way typing mode ends: Esc, Return, a tap outside, a `keystroke` button and 60 s idle.
- [ ] Stream the log with `--debug`, and look at the lines "Typing mode start" and "Typing mode end". They show `appActive`, `windowKey` and the front app.
  The front app shows as `<private>` when the log hides private data.
- [ ] End typing mode, then tap a song row of the tile. No border shows.
- [ ] In typing mode, tap the search field of a second web tile with `keyboard: true`. When typing mode ends, the first noted app gets the keys again.
- [ ] End typing mode with Esc, and then with a `keystroke` button. The Edge screen doesn't flash black.
- [ ] A touch at each of the four corners lands within a few points of the corner.
- [ ] Touch works again after you unplug the Edge and plug it in again.
- [ ] Touch works again after sleep and wake.
- [ ] With the screen locked, a touch on a button runs nothing.
- [ ] With the screen saver on, a touch runs nothing.
- [ ] With the displays asleep, a touch wakes them and runs nothing.
- [ ] The frontmost app and the key window stay the same after every gesture.
- [ ] With the permission removed, the menu item shows, and touch moves the cursor as before.

Unlock checks, on the Edge, with **Displays have separate Spaces** on and two Spaces on the Edge:

- [ ] With **Unlock Edge** off, the panel shows on every Space of the Edge.
- [ ] Turn **Unlock Edge** on. The panel stays on the current Space of the Edge.
- [ ] With the pointer on the Edge, Ctrl-→ shows a normal desktop on the Edge, and the main display doesn't change.
- [ ] An app window on that desktop works with the mouse and the keyboard.
- [ ] On that desktop, a touch on the Edge does nothing, and the log shows `drop`.
- [ ] Ctrl-← shows the dashboard again, and a tap on a button works.
- [ ] A keystroke button still sends its keys to the frontmost app.
- [ ] With **Unlock Edge** on and the pointer on the Edge, Mission Control shows the desktops of the Edge and their windows.
  The panel doesn't cover it. Drag an app window to another desktop.
- [ ] With **Unlock Edge** off, the panel doesn't show as a window in Mission Control.
- [ ] With one desktop on the Edge, unlock, open Mission Control on the Edge, and click **+**. A second desktop shows.
- [ ] Put an app on the second desktop, and turn **Unlock Edge** off. The panel covers the app.
  Then switch the Edge to the other desktop, unlock, and switch to the desktop of the app. The app shows.
- [ ] Repeat the step above, but unlock and move the app window in Mission Control instead.
- [ ] Turn **Unlock Edge** off while the Edge shows the normal desktop. The panel shows at once.
- [ ] Start the app with **Unlock Edge** on. The panel shows on the current Space of the Edge.
- [ ] While unlocked, on the normal desktop, sleep and wake, then unplug the Edge and plug it in again. The Edge doesn't jump to the Space of the panel.
- [ ] While unlocked, after an unplug and replug, or a wake that disconnects the Edge, note whether the panel goes onto the Space of the app.
  It can, because the panel orders in on whatever Space the Edge shows at that time. If it does, use the recovery steps above.
- [ ] While unlocked, choose another display in the **Display** menu. The panel shows on the current Space of that display.

Momentum checks, on the Edge:

- [ ] A flick in a long web page keeps going after the lift and slows down, and the web view follows the momentum events.
  Check a local page and the YouTube Music tile.
- [ ] A slow drag that stops before the lift doesn't keep going.
- [ ] A touch during a fling stops it at once, and doesn't open the link under the finger. The log shows `momentum stop`.
- [ ] In a long local page, flick to the bottom and to the top. Let the fling end on its own, and also stop it with a touch.
  Each time, the page springs back to the last row or the first row, and no dark gap stays.
- [ ] In the YouTube Music tile, a finger drag and a flick scroll the page, and the page springs back at each end.
- [ ] A swipe to the next page during a fling stops the fling, and the page changes.
- [ ] Lock the screen during a fling. After you unlock it, the page doesn't move.
- [ ] Start a fling, then put the displays to sleep with `pmset displaysleepnow`. After the wake, the page doesn't move.
- [ ] Change the page with `ledgectl` during a fling. The fling ends, and a touch that is still down gives no tap on the new page.
- [ ] A fling runs smoothly at the refresh rate of the Edge, and keeps going while a menu of the menu bar item is open.
- [ ] A fling doesn't make a dashboard window key or main, and a `keystroke` button still sends its keys to the front app.
- [ ] The log shows `fling` at the info level, without the speed. The speed only shows with `--debug`.

Slider checks, on the Edge:

- [ ] Drag the volume slider. The volume follows the finger, the macOS volume shows the same value, and the value at the lift stays.
- [ ] Tap the volume pill away from the speaker. Tap the handle where it crosses the speaker. Neither the level nor the mute state changes.
- [ ] Set the volume to 5 %. Drag up from the bottom of the vertical pill, and right from the left of the horizontal pill.
  The fill follows the finger, and the volume changes. A tap on the speaker icon still mutes.
- [ ] Hold a finger still on a slider for 1 s, then lift. The value doesn't change. Do this on a vertical pill and on a horizontal pill.
- [ ] Hold the speaker icon for 1 s, then lift. Neither the mute nor the value changes.
- [ ] Hold a finger still on a slider, and change the page with `ledgectl`. The value of the slider doesn't change.
- [ ] Tap the speaker icon, and the volume mutes. Tap again to unmute. The icon shows `speaker.slash` while muted.
- [ ] Press a volume key. The slider shows the new value within 1 s.
- [ ] Change the output to headphones. The slider shows the volume of the headphones.
- [ ] Choose an output with no volume control, for example a display over HDMI. The tile shows `No volume control`.
- [ ] Check a device with no main volume, only channels 1 and 2. The slider sets both channels.
- [ ] Drag the Edge brightness slider from 100 % to 10 % and back. The Edge follows with no visible lag, and the value at the lift stays.
  The pill doesn't jump back to the old value after the lift.
- [ ] Change the brightness with the buttons of the Edge, then change the page and come back. The slider shows the new value.
- [ ] After sleep and wake, and after you unplug and replug the Edge, the brightness slider shows the right value.
- [ ] With the Edge disconnected, the brightness slider shows `Edge does not answer`.
- [ ] The log shows "The Edge display service is found." at start with the Edge connected.
- [ ] The brightness of other monitors doesn't change during any brightness check.
- [ ] A horizontal drag that starts on a slider doesn't change the page, for both a vertical and a horizontal slider.
- [ ] A drag that starts beside a slider and then crosses it changes the page and leaves the slider alone.
- [ ] On each 1×3 pill, check that the percentage stays clear of the handle. Tap the speaker to mute and unmute.
- [ ] On a vertical pill, a drag up raises the value. On a horizontal pill, a drag right raises it.
- [ ] A button with a `level` action sets the value. Check both `set` and `toggle-mute`.
- [ ] With the mouse, a drag on a slider works, and a click on the pill does nothing.
- [ ] Drag from 0% to 100% on both axes. Check that the handle grows and stays visible at each end. Check the icon and percentage on both the fill and the track. The percentage must stay clear of the handle.
- [ ] VoiceOver reads the `label` and percentage. It also announces when the volume is muted.
- [ ] No dashboard window becomes key or main during a slider drag, and a `keystroke` button still sends its keys to the front app.

Dashboard On/Off checks, on the Edge:

- [ ] The menu item sits above **Reload Layout**. The switch shows its color as soon as the menu opens. The title lines up with the other titles, and a click on the title toggles the switch. VoiceOver reads "Dashboard" with its state and can toggle it. The switch shows that the dashboard is on, and the state survives a quit and a start.
- [ ] Turn the dashboard off. The Edge shows a normal desktop, no dashboard window becomes key or main, and the front app stays active.
- [ ] With the dashboard off, a touch does nothing, and the log shows `drop`. A touch never clicks on the main display.
- [ ] Turn the dashboard off in typing mode of a web tile. Typing mode ends, and the keys go back to the front app.
- [ ] Open a web tile in a window, then turn the dashboard off. The window closes. After **On**, the page shows in its tile.
- [ ] Play music in a web tile, then turn the dashboard off. The music keeps playing. If it stops, note it. The fallback is to keep the panel in, with alpha 0.
- [ ] Start a 1-minute timer, then turn the dashboard off. The notification shows at the end.
- [ ] With the dashboard off, publish a topic with `ledgectl`. After **On**, the tile shows the value.
- [ ] Start the app with the dashboard off. The panel never shows, not even for one frame, and the switch is off.
- [ ] With the dashboard off, unplug the Edge and plug it in again, change the **Display** choice, and toggle **Unlock Edge**. The panel stays out.
- [ ] Turn the dashboard on. The panel shows on the Edge. With **Unlock Edge** on, it shows on the Space that the Edge shows now.
- [ ] Turn the dashboard on with no Edge connected. Nothing shows, and the panel shows when the Edge comes back.
- [ ] Turn the dashboard off during a fling, and during a slider drag. The page doesn't move after **On**. Note what the slider drag does until the lift.
- [ ] The log shows `dashboard on=<true|false>` in the category `display` at every change and at the start.

Touch checks for other apps, on the Edge, with **Unlock Edge** on and an app on another Space of the Edge:

- [ ] With **Experimental: Touch Other Apps** off, a touch there does nothing, and the log shows `drop`.
- [ ] Turn it on. A tap on a button of the app operates it, and the app comes to the front. The cursor doesn't move.
- [ ] Watch the cursor during 20 taps and 10 scrolls. It doesn't move, not even for one frame.
- [ ] Start the app from the Finder or with **Start at Login**, not only with `make run`. The activation works. If it doesn't, check that the Accessibility fallback brings the app to the front.
- [ ] A tap in a text field of TextEdit, Safari and Chrome puts the caret there. When you type, the keys go to that app.
- [ ] A vertical drag scrolls the app under the finger, with momentum. The fling coasts and ends.
- [ ] A still touch during a fling in the other app stops it, with no click.
- [ ] A horizontal swipe and a hold do nothing.
- [ ] A touch on an open menu, on a pop-up and on the desktop does nothing.
- [ ] Open an **Open Web Tile** window over an app on another Space. A tap on the window does nothing, and the app behind it gets no touch.
- [ ] After a tap in the other app, no dashboard window is key, and a `keystroke` button on the dashboard sends its keys to that app.
- [ ] Do a fling in the other app, then switch the Edge to the panel and touch. The fling ends, and the dashboard gets no tap from that touch.
- [ ] A tap on the dashboard Space operates the dashboard, and no event reaches the other app.
- [ ] Lock the screen, also during a fling in the other app. The fling ends, and a touch does nothing.
- [ ] Restart the app. The switch is still on.
- [ ] Remove the Accessibility permission. A touch on the other Space does nothing, the app doesn't crash, and **Grant Accessibility Permission…** shows.
- [ ] With the dashboard off and the item on, a tap and a scroll on an app on the Edge operate it, and the cursor doesn't move.
