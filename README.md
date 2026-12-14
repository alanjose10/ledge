# Ledge

Ledge is a macOS app for the Corsair Xeneon Edge, a 2560×720 touch strip.
It shows a grid of widgets and shortcut buttons in a panel that covers the full display.
The panel stays on all Spaces, unless **Unlock Edge** is on. It never takes the focus from the active app.
To lend the Edge to another app for a short time, see [Unlock the Edge](#unlock-the-edge).

![The dashboard with the system graph, the session pet, the Claude Code sessions, the usage tile, the music tile, app buttons, the clock and the weather](assets/dashboard.png)

The picture shows sample data.

## Build and run

You need macOS 15 or later and a Swift 6 toolchain.

```sh
make test     # run the unit tests
make app      # build and sign build/Ledge.app
make run      # stop the app, build it, then open it
make stop     # stop the app
make install  # put a link to ledgectl in ~/.local/bin
make clean    # remove the build output
```

`make run` stops a running instance first. Otherwise `open` only brings the old instance to the front.
Use `make stop` to stop the app.
`make stop` sends `SIGTERM`. The app then saves the state and removes the socket file, as for **Quit**.
Only one instance runs at a time for each config folder. A second start finds the socket of the first instance and quits.
To run a second instance for a check, see [Run an isolated instance](#run-an-isolated-instance).

The app has no Dock icon. Use the menu bar item to control it.

The panel needs a second display: the Edge or any other display. The app never puts the panel on the main display.
On a Mac with one display, the simulator window is the surface. It shows the same grid at half size.
The simulator is a panel at the normal window level. A tap in it does not activate the app,
so the app in front keeps the focus, as with the panel.

`make app` signs the app with an ad-hoc signature.
To use a different identity, set `CODESIGN_IDENTITY`. See [Signature and permissions](#signature-and-permissions).

## The layout file

The layout is in the config folder, `~/.config/ledge`, as `layout.json`. The variable `XDG_CONFIG_HOME` does not change this folder.
The folder also holds `state.json` and `ledge.sock`. Do not put these two files in a dotfiles repo.
On the first start, the app makes the folder and writes a default layout.
The app never replaces a `layout.json` that exists. To get the default layout again, delete the file and start the app.
The app loads the file again each time you save it.

The default layout has one page, `Main`, on a grid of 16 columns and 4 rows:

```
 0         4               10                 15 16
+---------+---------------+------------------+--+
|  clock  |               |   now playing    |b3|
|         |  Claude Code  |                  |b4|
+----+----+  sessions     +------------------+--+
| b1 | b2 |               |   text (note)       |
|    |    |               |                     |
+----+----+---------------+---------------------+
```

- A clock, the [Claude Code sessions](#claude-code-sessions) and [Now playing](#now-playing).
- Buttons that open apps of macOS: Safari (b1), Terminal (b2), Music (b3) and System Settings (b4).
- A `core.text` tile on the topic `note`. Its placeholder is a command that sets the text:
  `ledgectl publish note '"Hello"'`.

The default layout has no web widget and no `shell`, `keystroke` or `open-url` action.
So a first start runs no command, and the app makes no network request of its own.

The grid has columns and rows. Each widget has a frame `[x, y, w, h]` in cells; the origin is the top left cell.
Each widget type supports only some sizes:

| Type | Sizes (columns × rows) | Config |
|---|---|---|
| `core.clock` | 2×1, 3×2, 4×2 | `hour24`, `showSeconds`, `showDate`, `timeZone` |
| `core.button` | 1×1, 2×1, 2×2 | `icon` (an SF Symbol name, or `app`), `iconApp`, `iconFile`, `label`, `color`, `action` (necessary), `holdAction`, `stateTopic` |
| `core.text` | any | `topic` (necessary), `placeholder` |
| `core.progress` | 2×1 or larger | `topic` (necessary), `placeholder` |
| `core.status-list` | 3×2 or larger | `topic` (necessary), `placeholder` |
| `claude.sessions` | 4×2, 4×4, 6×4 | none |
| `core.now-playing` | 3×2, 4×2, 5×2, 6×2, 6×4 | none |
| `core.web` | 2×1 or larger | `url` (necessary), `refreshSeconds`, `zoom`, `autoplay`, `keepData`, `keyboard` |
| `core.weather` | any | `city` (necessary), `country`, `units` |
| `core.calendar` | 2×2 or larger | `calendars` |
| `core.timer` | any | `label`, `minutes` |
| `core.slider` | 1×2 or larger, or 2×1 or larger | `control` (necessary), `label`, `muteTap` |

A grid cell is higher than it is wide. A 1×1 or 2×2 button is drawn as a square in the middle of its cells.
A grid cell with no widget shows a faint square of the same shape.

The icon `app` shows the icon of the app that an `open-app` action opens.
For another action, set `iconApp` to a bundle identifier to show the icon of that app.
With no `icon`, set `iconFile` to the path of an image file to show that image. The path is absolute or starts with `~/`.
The file can have at most 5 MiB.

A button can also have a `holdAction`. It is optional, and it is an action like `action`.
See [Touch](#touch) for the rules of a hold.

```json
{ "id": "mail", "type": "core.button", "frame": [5, 0, 1, 1],
  "config": { "icon": "envelope", "label": "Mail",
              "action": { "kind": "open-app", "bundleId": "com.apple.mail" },
              "holdAction": { "kind": "open-url", "url": "mailto:" } } }
```

The button actions are in [Actions](#actions). The topic widgets are in [Topic widgets](#topic-widgets).
The other widgets are in [Claude Code sessions](#claude-code-sessions), [Now playing](#now-playing),
[Web widget](#web-widget), [Weather](#weather), [Calendar](#calendar) and [Timer](#timer).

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

The `icon` value `app` shows the real icon of the app that an `open-app` action with a `bundleId` opens:

```json
{ "id": "mail", "type": "core.button", "frame": [5, 0, 1, 1],
  "config": { "icon": "app", "label": "Mail",
              "action": { "kind": "open-app", "bundleId": "com.apple.mail" } } }
```

- The value `app` always means the app icon. You cannot use the SF Symbol with the name `app`.
- The app icon has its own colors. The tile color does not change.
- The button does not start the app to get the icon.
- A `stateTopic` value can set `icon` to `app`. The app is always the app of the config `action`; a state value cannot select an app.
- With a different action kind, an `open-app` action with only a `path`, or an app that is not installed, the button shows no icon.
  The button then shows the `label`, or the action kind when there is no `label`.

A fault in the file never stops the app:

- If the file does not load, the app keeps the last good layout. The menu bar item shows a warning symbol and the error.
- If one widget has a problem, an error tile with the cause replaces that widget. The other widgets work.

## ledgectl

`ledgectl` is a command line client for the app. It is in `build/Ledge.app/Contents/MacOS/ledgectl`.
Run `make app`, then `make install`. This puts a link to it in `~/.local/bin`.
Make sure that `~/.local/bin` is in your `PATH`.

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

`ledgectl claude-hook` with no other argument is the hook command for Claude Code. Do not run it yourself.
See [Claude Code sessions](#claude-code-sessions).

The value is JSON. A bare word is not JSON, so put a string in double quotes: `'"hello"'`.
`state list` prints one line for each topic: the topic name, a tab, and the value.
A reply is at most 1 MiB. If the list is larger, `state list` fails with `too_large`. Give a prefix to list fewer topics.
A request is also at most 1 MiB. A larger publish fails with `too_large`.
`state watch` prints `set`, the topic and the value, or `removed` and the topic, with tabs between them.
The pattern of `state watch` is one topic, a prefix that ends with `.*`, or `*` for all topics.

Exit codes:

| Code | Meaning |
|---|---|
| `0` | The command succeeded. |
| `1` | The command failed. `ledgectl` prints the error code and a message, for example `ledgectl: not_found: topic not found`. |
| `2` | The app does not run. |

`layout problems` prints one line for each widget problem: the widget id, the page index (from 0) and a code, with tabs between them.
The codes are `unknown-type`, `out-of-bounds`, `unsupported-size`, `overlap` and `bad-config`.
If the layout file does not load, the only line is `-`, `-` and a code that starts with `file-`.
Before the first load, the line has the code `not-loaded`.
The list stops after 500 problems, and a last line `-`, `-`, `more` then shows that it was cut.
In the id, each character that is not printable ASCII shows as `?`. An id longer than 256 bytes is cut and ends with `...`.
It exits with `0` and prints nothing when the layout has no problems, and with `1` when it has problems.

Set `LEDGE_SOCKET` to use a different socket path.

## Run an isolated instance

Set `LEDGE_HOME` to an absolute path to run a second instance next to your own, for example for an automated check.
The app and `ledgectl` then use that folder for all files: `layout.json`, `state.json`, `ledge.sock` and `instance.lock`.
If the socket path in that folder is too long for a socket address, the socket goes to `ledge-<hash>.sock` in the temporary folder of your user.
`ledgectl` finds the same path. Two spellings of one folder give one path.
These values are an error: an empty value, a relative path, and a path to the default folder, also with another case,
a double slash or a symlink. `ledgectl` then exits with `2`, and the app quits at start. Neither uses the default folder.
The app also quits with `2` when the folder is a file or a symlink, or when it cannot make the folder.

In this private mode the app:

- makes no panel and no menu bar item, so nothing covers a display;
- shows no simulator window, unless `LEDGE_SIMULATOR=1`;
- never changes the login item, and never reads or writes its saved settings;
- never asks for a permission, has the now-playing poll off, and sends no weather request;
- does not read the calendar, so a calendar tile shows `No calendar access`, and sends no timer notification (a timer still works);
- refuses the `keystroke`, `media`, `shell`, `shortcut`, `open-app` and `open-url` actions with `off in private mode`,
  also inside a `multi`. The socket gets the same error for `media`, and `forbidden` for the other kinds, as always;
- brings no app to the front when you tap a Claude Code session;
- loads no web page. A web widget shows the text `Web pages are off in private mode.`

The `page` action, the layout store, the state store and the socket server run.
Run `swift build` first. The app binary is `.build/debug/LedgeShell`.

```sh
home=$(mktemp -d)
LEDGE_HOME=$home .build/debug/LedgeShell & pid=$!
sleep 1
LEDGE_HOME=$home .build/debug/ledgectl ping
LEDGE_HOME=$home .build/debug/ledgectl layout problems
kill $pid
```

## Draw the pages to PNG files

To examine a style change with no panel, draw each page of a layout into a PNG file.
The window is never shown. The web widget loads no page, and the tiles show fixed sample state.

```sh
LEDGE_SNAPSHOT_DIR=/tmp/ledge-pages swift test --filter SnapshotTests
```

Make the folder first. The test writes one file for each page, with the name `page-<index>-<name>.png`.
Without `LEDGE_SNAPSHOT_LAYOUT`, the test uses the default layout. Set it to the path of a layout file to draw that file.
Without `LEDGE_SNAPSHOT_DIR`, the test does not run.

## State

The app keeps a store of topics. Each topic has a JSON value. Widgets show the values of topics.

- A topic name has segments of `a-z`, `0-9`, `_` and `-`, with a dot between them, for example `build.status`.
- A topic name has at most 128 characters.
- A value is at most 262,144 bytes as JSON text.
- A value has at most 32 levels of arrays and objects. A request also has at most 32 levels, and its outer object is one of them. Thus a value from `ledgectl` has at most 31 levels.
- The store holds at most 1000 topics.
- A value with a TTL (`--ttl <seconds>`) expires after that time. A new publish replaces the value and the TTL.
- A TTL is at most 315,360,000 s (10 years). If `state.json` has an expiry that is later, the app changes it to 10 years from the start.
- The topics `core.volume` and `core.edge-brightness` hold the level of the volume and of the Edge brightness. Scripts can read them. See [Slider](#slider).
- The `core.`, `claude.`, `weather.` and `timer.` prefixes are reserved for the app. `ledgectl` cannot write or delete a topic in them. It gets the error `reserved_topic`. Only `ledgectl claude-hook` writes a `claude.` topic. The one exception: `ledgectl state delete` can remove a session row, `claude.session.<id>`.
  `ledgectl state get`, `list` and `watch` can still read `weather.` and `timer.` topics.
- The topic `calendar` and each topic under `calendar.` are private. The app uses `calendar.today` for the events of your calendars. A private topic is in memory only and never goes into `state.json`.
  `ledgectl` cannot get, watch, write or delete a private topic. It gets the error `forbidden`. `state list` and a wide `state watch` pattern skip private topics.
- The app saves the store in `state.json` in the config folder (without private topics). The file has mode `0600`. The app writes it at most 1 s after a change, and when it quits.
- At start, the app loads `state.json` and drops the expired values. If the file is not valid, the app renames it to `state.json.bad` and starts with an empty store. A file with more than 34 levels (the list, the entry and 32 levels of value) is not valid.

## Topic widgets

Each topic widget shows the value of its `topic`. When the topic has no value, the widget shows the `placeholder` text, dimmed.

`core.text` shows a string, or an object with `text` and optional `title` and `color`:

```json
{ "id": "build", "type": "core.text", "frame": [0, 2, 3, 2],
  "config": { "topic": "build.status", "placeholder": "No build" } }
```

```sh
ledgectl publish build.status '{"title":"Build","text":"green","color":"#34C759"}'
ledgectl publish build.status '"green"'
```

`core.progress` shows a bar. `value` is from 0 to 1. `state` is `running`, `ok` or `failed`:

```json
{ "id": "tests", "type": "core.progress", "frame": [3, 2, 4, 1],
  "config": { "topic": "tests.progress", "placeholder": "No test run" } }
```

```sh
ledgectl publish tests.progress '{"label":"api tests","value":0.4,"state":"running"}'
```

`core.status-list` shows one row for each item. `state` is `ok`, `warn`, `error`, `running` or `idle`:

```json
{ "id": "services", "type": "core.status-list", "frame": [7, 2, 4, 2],
  "config": { "topic": "services.status", "placeholder": "No services" } }
```

```sh
ledgectl publish services.status '{"items":[{"label":"api","state":"ok"},{"label":"db","state":"warn","detail":"slow"}]}'
```

A `core.button` with a `stateTopic` changes its look from the value of that topic.
The value is an object with optional `icon`, `label`, `color` and `badge` fields:

```json
{ "id": "mute", "type": "core.button", "frame": [11, 2, 1, 1],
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

Each value has a time limit of 300 seconds, so a stopped script leaves no old data.
The script uses the network only with `LEDGE_GITHUB=1`, through `gh`.
Set `LEDGE_DRY_RUN=1` to print each command and publish nothing.

## Usage widget

`core.usage` shows how much of a limit is used, when the limit resets, and if the rate is too high.
Its config has a `topic` and an optional `placeholder`. The size is at least 2×2.
A tile of 2 rows and 4 or more columns puts the windows side by side. Other sizes put them in a column.

The value is an object with a `windows` array of 1 to 4 windows, and an optional `title`:

```json
{"title": "Usage", "windows": [
  {"label": "Current", "used": 34, "resetsAt": 1800008040, "period": 18000},
  {"label": "Weekly", "used": 22, "resetsAt": 1800388800, "period": 604800}
]}
```

- `used` is a percentage from 0 to 100.
- `resetsAt` is in seconds since 1970. After that time the window shows 0%.
- `period` is the length of the window in seconds. With `resetsAt`, it gives the pace.

The white mark on the bar shows the part of the window that is over.
The number is green while the used part is at or below the mark.
It is orange when the limit comes before the reset at the same rate, and the tile shows `Runs out in …`.
It is red from 90%. A value older than 15 minutes shows its age at the top right.

### Claude Code plan usage

Claude Code gives the plan usage only to a status line command, and only to subscribers.
`examples/claude-usage.sh` reads that JSON from stdin and publishes the two windows to `usage.claude`.
It sends four numbers and no other field. It needs `jq`.
Add one line to your status line script, after the line that reads stdin into `input`:

```sh
printf '%s' "$input" | sh /path/to/examples/claude-usage.sh >/dev/null 2>&1 &
```

Then add the widget to the layout:

```json
{"id": "usage", "type": "core.usage", "frame": [8, 0, 2, 4], "config": {"topic": "usage.claude"}}
```

The numbers change only while a Claude Code session is in operation, because only then does the status line run.
Claude Code gives no separate number for one model.

### Claude account usage, with the limit of one model

`examples/claude-account-usage.py` gets each limit of your account, also a limit for one model, and needs no session in operation.
It publishes to the same topic, `usage.claude`, so use only one of the two scripts. It needs Python 3.9 or later and `curl`.

This script reads the sign-in token of Claude Code from the macOS keychain and sends it to `api.anthropic.com`.
That endpoint has no documentation and can change with no notice.
The token goes to no other host, to no file and to no command line.
The script never renews the token. When the token is expired, the script keeps the limits of its last run, and the title says `Usage (old limits)`.

The script also reads the session logs of Claude Code on this Mac to count the tokens of today.
It takes only the token counts, the model name, the time and two identifiers from each record. Nothing from the logs leaves this Mac.

Run it on a timer, for example each 5 minutes from a launchd agent, with `LEDGECTL` set to the path of `ledgectl`.

Besides the limits, the script publishes:

- **The window `Today`:** the use since midnight, as a part of one seventh of the week. At 100% you have used the share of one day.
- **`Burn`:** the use of the last hour, in percent of the week for each hour. The text below compares it with the rate that lasts to the weekly reset: `Low`, `On track`, `High` or `Too high`. It needs 10 minutes of samples.
- **`Tokens`:** all tokens of today in the session logs, with the cache reads.
- **`API value`:** what those tokens cost at the API prices of 2026-12-10, which are a table in the script. It is not a charge on a subscription plan. `Today, in part` means that a model had no price in the table.
- **`7 days`:** one bar for each of the last 7 days, in percent of the week, with a line at one seventh. The script only knows the days on which it ran.

The script keeps its history in the topic `usage.claude-state`.

### Facts and bars in the usage widget

The value of a `core.usage` widget can also have `stats` and `series`. A tile with 3 or more rows shows them below the windows.

```json
{"windows": [{"label": "Weekly", "used": 22}],
 "stats": [{"label": "Burn", "value": "0.8%/h", "detail": "On track", "color": "#30D158"}],
 "series": {"label": "7 days", "values": [4, 11, 19, 8, 0, 13, 9], "labels": ["F", "S", "S", "M", "T", "W", "T"], "mark": 14.29}}
```

- `stats` has at most 4 items. Each has a `label` and a `value` as text, and an optional `detail` and `color`.
- `series` has at most 31 `values`. The `labels` are optional, one for each value, with at most 3 characters.
- A bar above the `mark` is orange. The last bar is green.

## System graph

`core.system-graph` shows the CPU load and the memory in use of this Mac as two lines over the last minute.
It has no config. The size is at least 2×1. It reads the counters of the kernel one time in a second.
It starts no process and needs no permission.
The memory value is app memory, wired memory and compressed memory, as a part of the physical memory.

## Session pet

`claude.pet` is a small pixel animal that shows the state of all Claude Code sessions at a glance.
It has no config. The size is at least 2×1.

| Sessions | The animal | The line below |
|---|---|---|
| One or more need you | jumps, with an orange `!` | `1 needs you` |
| One or more work, none needs you | runs | `2 working` |
| None works, one or more are done | sits and blinks | `All done` |
| All idle, or no session | sleeps | `Asleep` |

A tap goes to the terminal of the first session that needs you, as a tap on its row does. In the other states a tap does nothing.
The line below has counts only, and no text from a session.

## Weather

`core.weather` shows the weather of one city. It has no script and no account. The data comes from Open-Meteo.

```json
{ "id": "weather", "type": "core.weather", "frame": [0, 2, 2, 2],
  "config": { "city": "London", "country": "GB", "units": "fahrenheit" } }
```

| Field | Meaning |
|---|---|
| `city` | Necessary. The name of the city, at most 100 characters. |
| `country` | Optional. A country name or an ISO code, for a city name that several countries have. |
| `units` | Optional. `celsius` (the default) or `fahrenheit`. |

The tile has any size. The content grows with the size:

| Size | Content |
|---|---|
| 1 column | The icon and the temperature now. |
| 2 or more columns, 1 row | Also the condition and the high and low of today. |
| 2 or more columns, 2 or more rows | Also the city, the chance of rain for the rest of today, and the next 6 hours. |

- A service reads the cities from the layout and gets the data each 15 minutes, and at once after a wake.
  It publishes the data to the topic `weather.<city key>`. Scripts can read this topic. They cannot write it.
- The city key is the city and the `country`, in lowercase. Each group of other characters becomes one `-`.
  `New York` gives `weather.new-york`, and `London` with `CA` gives `weather.london-ca`. Tiles with the same key share one topic.
- The service finds the position of the city one time and keeps it in the topic. Without `country`, it takes the first match.
- The temperature is in °C in the topic. The tile converts it, so two tiles can show different units for one city.
- The chance of rain is the highest chance from now to midnight.
- A failed request keeps the last value. After 20 minutes the tile shows `Updated HH:MM`.
  After 3 hours, or with no value, it shows `No weather data`. An unknown city shows `City not found`.
- A tap does nothing.
- Only the city name (one time, to find the position) and the position (to get the forecast) leave the Mac. See [Security](#security).

## Calendar

`core.calendar` shows the events of macOS Calendar from now to midnight.

```json
{ "id": "today", "type": "core.calendar", "frame": [12, 0, 4, 4],
  "config": { "calendars": ["Work", "Home"] } }
```

- The size is 2×2 or larger.
- `calendars` is optional. It is a list of calendar titles, and it cannot be empty. Without it, the tile shows all calendars.
- All-day events are one line at the top, for example `Holiday · Sam's birthday`.
- Each event has a bar in the color of its calendar, the start and end time, and the title.
  An event in progress also has a highlight, and it goes away at its end.
- The tile shows as many events as fit, then `+N more`. With no event, it shows `Nothing left today`.
- The tile hides an event that you declined and a cancelled event.
- Without access, or with no data, the tile shows `No calendar access`.
- A tap does nothing.

The app needs the Calendar permission (full access to events):

- At the first start with a `core.calendar` in the layout, macOS asks for the permission.
- While the app has no access and the layout has a calendar tile, the menu bar item shows **Grant Calendar Access…**.
  If you did not decide yet, it asks. If you denied the access, it opens **System Settings > Privacy & Security > Calendars**.
  Turn on **Ledge** there.
- The app reads the calendars at each change and each minute. Nothing from the calendars leaves this Mac.
- The data is in the private topic `calendar.today`. See [State](#state).

## Timer

`core.timer` is a countdown for a fixed time, for example a focus block.

```json
{ "id": "focus", "type": "core.timer", "frame": [2, 2, 2, 1],
  "config": { "label": "Focus", "minutes": 25 } }
```

| Field | Meaning |
|---|---|
| `label` | Optional. The name of the timer, at most 40 characters. The default is `Timer`. |
| `minutes` | Optional. From 1 to 1440. The default is 25. |

- The tile has any size. A 1×1 tile shows a ring with the time that is left. A larger tile also shows the label and a bar.
- The `id` of the widget names the timer. It has only `a-z`, `0-9`, `_` and `-`, or the tile is an error tile. Use one tile for each timer.
- A tap starts the timer, pauses it, and continues it. A tap on a finished timer resets it.
- A hold of 0.5 s resets the timer at any time. The release after the hold runs nothing.
- The timer follows the wall clock, so a page change, a sleep and a restart of the app do not stop it.
  A timer that ends while the app does not run or the Mac sleeps shows as finished, and sends no notification.
  The app sends no notification for an end that it finds more than 10 s late.
- At the end, the tile pulses until you tap it or hold it. The app also shows one notification with a sound.
  The app asks for the notification permission at the first start of a timer. Without it, only the tile pulses.
- A change of `minutes` resets the timer. A timer keeps its state while its widget is in the layout.
- The app saves the state in the topic `timer.<widget id>`. Scripts can read it. They cannot write it.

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

The modifiers of `keys` are `cmd`, `shift`, `opt`, `ctrl` and `fn`. The key is one character, `f1` to `f20`,
or one of `return`, `tab`, `space`, `escape`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown` and `plus`.

When an action fails, the button flashes red. The log gets the cause.

## Touch

The Edge sends touch to the app, and the app operates the panel. Five gestures work:

- **Tap:** a short touch runs the widget under the finger, as a mouse click does.
- **Hold:** keep the finger still for 0.5 s.
  - A button with a `holdAction` runs that action at 0.5 s and pulses. The release then runs nothing.
  - A button with no `holdAction` runs nothing after 0.5 s, also at the release.
  - Any other widget acts at the release, as for a tap.
- **Swipe:** a horizontal drag anywhere on the page changes the page. It works also on a web widget.
  A finger that moves to the left shows the next page. A finger that moves to the right shows the previous page.
  A swipe is at least 120 points long. A swipe never fires a button or a link.
- **Scroll:** a vertical drag scrolls the content under the finger.
  Only the web widget scrolls today.
  - A fast flick goes on after the finger leaves the screen, and it slows down. This is momentum.
  - A scroll past the top or the bottom stretches the page. The page then springs back, as with a trackpad.
  - A page that scrolls an inner part, as YouTube Music does, scrolls that part.
  - A slow drag that stops before the lift does not go on.
  - A new touch stops the momentum at once. That touch does not open a link, and it does not tap.
  - A swipe to another page stops the momentum, and the page changes.
  - A page change, a lock or a screen sleep also stops the momentum.
- **Slider drag:** a drag that starts on a [slider](#slider) moves its value. It never changes the page.
  A drag that starts beside a slider and goes over it changes the page, not the slider.

The cursor does not move, and the frontmost app does not change. A touch does not activate the app.
The one exception is a tap that starts typing mode in a web tile. See [Type in a web tile](#type-in-a-web-tile).
The experimental item **Touch Other Apps** also sends a touch to another app. See [Touch in other apps](#touch-in-other-apps).

The app drops each touch in these states:

- The screen is locked, or the screen saver shows, or another user session is active.
- The displays sleep. The first touch only wakes them.
- **Unlock Edge** is on, and the Edge shows a Space without the panel.
- The **Dashboard** switch is off.

With **Touch Other Apps** on, the app sends a touch in the last two states to the app under the finger. See [Touch in other apps](#touch-in-other-apps).
The app still drops the touch in the first two states.

The app opens the touch device at start and keeps it, so macOS does not map touch to the main display.
This needs the Input Monitoring permission.
Without it, macOS maps touch on the Edge to the main display, and a touch moves the cursor there.
See [Signature and permissions](#signature-and-permissions).

The touch device of the Edge is a USB device. A video-only link, as DisplayPort or HDMI alone, gives no touch.
The `touch` log category shows the state of the device:

- `device match` shows that the app found the touch device.
- `no touch device` shows that macOS sees no touch device of the Edge, at start or after a removal.
  Connect a USB-C cable that carries data from the Edge to the Mac. The app then finds the device without a restart.

When the panel is on the Edge and the touch device is absent for 5 s, the [menu bar item](#the-menu-bar-item) shows a warning.
The 5 s let the USB device come up after the display, at a plug-in. The warning goes away when the app finds the device.
There is no warning before the app has the Input Monitoring permission, or when the Edge is not connected.

In [private mode](#run-an-isolated-instance) (`LEDGE_HOME`), the app never opens the touch device.

### Mouse and trackpad

A horizontal drag with the mouse changes the page, as a swipe does.
The direction, the length and the rules for a button, a web widget and a slider are the same as for a swipe.
A press of 0.5 s or more, then a drag, does not change the page.
A horizontal scroll with a thumb wheel or a trackpad changes one page for each gesture.
A scroll that moves the content to the left shows the next page.
A vertical scroll still scrolls a web widget.

### Page indicator

A page change shows a small pill at the bottom center of the dashboard.
The pill has one dot for each page and the name of the page. The dot of the current page is filled.
A layout with more than 10 pages shows a text such as `3 / 12` in place of the dots.
The pill shows for 1.5 s, then it fades out. A new page change starts the 1.5 s again.
Each source of a page change shows the pill: touch, mouse, scroll, `ledgectl page`, the `page` action and the menu.
The pill does not show for a layout with one page, or when the app starts.
The pill takes no touch and no focus. A tap under the pill goes to the tile below it.

### Page slide

A page change slides. The old page goes out and the new page comes in.
The slide takes 0.3 s. It is a spring with no bounce. The two pages touch.
Each source of a page change slides: touch, mouse, scroll, `ledgectl page`, the `page` action and the menu.
The next page comes in from the right. This is also true from the last page to the first page.
The previous page comes in from the left. This is also true from the first page to the last page. A page name or an index uses the page order.
The page pill stays above the pages and does not move.
During a slide, the new page takes taps and swipes at once. The old page takes no input.
A second page change during a slide goes in the direction of the new change.
A layout reload does not slide.
With **Reduce motion** on in macOS, no page change slides.
The slide adds no config field. Nothing new leaves the Mac.

## Slider

`core.slider` sets the system volume or the brightness of the Edge with a finger drag. The whole tile is a rounded pill, as in Control Center.

```json
{ "id": "volume", "type": "core.slider", "frame": [10, 3, 3, 1],
  "config": { "control": "volume", "label": "Volume" } }
```

| Field | Meaning |
|---|---|
| `control` | Necessary. `volume` or `edgeBrightness`. Another value makes an error tile. |
| `label` | Optional. The name for VoiceOver, at most 40 characters. The default is `Volume` or `Edge`. The tile shows no label. |
| `muteTap` | Optional. `true` or `false`. The default is `true` for `volume`. `true` with `edgeBrightness` makes an error tile. |

- The tile has the size 1×2 or larger, or 2×1 or larger. A 1×1 tile is an error tile.
- The shape of the tile sets the direction. A tile that is taller than wide is vertical.
  The fill grows from the bottom, and a drag up raises the value.
  Any other tile is horizontal. The fill grows from the left, and a drag right raises the value.
- At rest, the tile shows an icon and the fill. During a drag, it also shows the percent.
- The value changes by the distance of the drag, not by the place of the finger. The value never jumps to the finger.
  A drag of 4 points or less changes nothing.
- A tap on the pill changes nothing. A still hold, then a lift, also changes nothing.
- After the lift, the pill keeps the value of the drag until the tile gets the new value, for at most 1 s.
- A tap on the speaker icon of a `volume` slider mutes the volume. A second tap unmutes it. `"muteTap": false` turns this off.
  A drag that starts on the icon changes the level, as on the rest of the pill.
  A muted slider shows the icon `speaker.slash`. A drag on a muted slider changes the level and unmutes.
- The mouse works in the same way: drag on the pill.
- Volume:
  - The slider follows the default output device. It shows each change, also from a volume key or another app.
  - If the device has no volume control, the tile shows `No volume control`. A drag then does nothing.
  - The app uses the public CoreAudio API.
- Edge brightness:
  - The app sets the brightness of the Edge with DDC/CI, VCP code `0x10`.
  - The tile shows the value that the Edge reports, also after a change with the buttons of the Edge. It reads the value again at a wake, at a display change and when the page shows.
  - If the Edge does not answer, the tile shows `Edge does not answer`. A drag then does nothing.
  - During a drag, the app sends at most one value each 50 ms.
- A `core.button` can send the same change with a `level` action in `action` or `holdAction`. See [Actions](#actions).
- The app starts the volume service and the brightness service only when the layout needs them: a slider, or a `level` action of a button.
- In [private mode](#run-an-isolated-instance), a `level` action fails with the cause `not available`.

The services publish two topics. Scripts can read them with `ledgectl state get`. They cannot write them.

| Topic | Value |
|---|---|
| `core.volume` | `{"level": 0.42, "muted": false}`, or `{"problem": "no-volume-control"}` |
| `core.edge-brightness` | `{"level": 0.95, "raw": 95, "max": 100}`, or `{"problem": "no-answer"}` |

`level` is a number from 0 to 1. `raw` and `max` are the numbers that the Edge reports.
The app deletes both topics at start, so an old value never shows.

## Claude Code sessions

The `claude.sessions` widget shows one row for each Claude Code session.
A row shows the project, the title of the session, the state, and the time since the state changed.
The project is the last part of the first session folder that the app sees. It does not change when the session
moves to another folder. In tmux, the row starts with the tmux session name: `[work] project`.

| State | Color | Meaning |
|---|---|---|
| `needs-you` | orange | Claude Code waits for you: a permission dialog, a question, or an input request. |
| `working` | accent color | Claude Code works on a prompt. |
| `done` | green | Claude Code stopped and waits for the next prompt. |
| `idle` | gray | The session started and has no prompt yet. |

The rows go in this order: `needs-you`, `working`, `done`, `idle`. In each state, the row with the most recent change
is first. Rows with the same state and the same time go in the order of the session id.
A `needs-you` row has an orange tint behind the full row and a bold project name.
In `needs-you`, the row shows the message of Claude Code, if one exists. In the 6×4 size, the row also shows the
text `needs you` before the time.
The 4×4 and 6×4 sizes use larger rows than 4×2, so you can read them from a distance. On a 2560×720 display with
4 grid rows, 4×2 shows 6 rows and the other sizes show 10 rows. If more sessions exist, the last row shows `+N more`.
Tap a row to bring the terminal app of the session to the front. The app only brings forward a terminal app
that is open. It never opens an app, and it never brings the dashboard itself to the front.
macOS can refuse the activation.

```json
{ "id": "sessions", "type": "claude.sessions", "frame": [0, 0, 4, 4] }
```

### Add the hooks

The hooks come in a Claude Code plugin, `ledge`, in `claude-plugin/`.
The repository root is a local plugin marketplace with the same name.
Neither the app nor `ledgectl` writes the Claude Code settings.

1. Run `make app` and `make install`. The plugin runs `$HOME/.local/bin/ledgectl`, so keep the default `BINDIR`.
2. Add the marketplace and install the plugin:

   ```sh
   claude plugin marketplace add /path/to/this/repository
   claude plugin install ledge@ledge
   ```

   These commands add `extraKnownMarketplaces` and `enabledPlugins` to `~/.claude/settings.json`.
   If that file is a symlink, they write the target file, and the symlink stays.
   You can also add the two keys yourself. Claude Code installs the plugin at the next session start:

   ```json
   "extraKnownMarketplaces": {
     "ledge": {"source": {"source": "directory", "path": "/path/to/this/repository"}}
   },
   "enabledPlugins": {"ledge@ledge": true}
   ```

3. If your settings have the `ledgectl claude-hook` entries of an older version, remove them.
   Claude Code does not merge a plugin hook with the same hook in the settings, so each event would run twice.
4. Start a new Claude Code session. `/plugin` shows `ledge` with 13 hooks.

Claude Code reads the plugin from the repository and does not copy it.
A change to `claude-plugin/` applies at the next session start.

Each hook entry runs `"$HOME/.local/bin/ledgectl" claude-hook 2>/dev/null || true`.
The entry has `"async": true`, so Claude Code does not wait for it.
While the binary is absent, for example during `make app`, the hook prints nothing and exits with `0`.
`ledgectl claude-hook` never prints, always exits with `0`, and stops after 400 ms. When the app does not run,
the hook does nothing.

### What leaves the hook

`ledgectl claude-hook` reads the hook payload on stdin and sends only these eight fields to the app:
`session_id`, `hook_event_name`, `cwd`, `tool_name`, `notification_type`, `message`, `session_title`
and `source`. It cuts each field to a maximum length. An empty `session_id` or `hook_event_name` sends nothing.
It also sends the time and the bundle identifier of the terminal app.
In tmux (`TMUX` and `TMUX_PANE` are set), it also runs `tmux display-message -p -t "$TMUX_PANE" '#S'` and sends the
session name, up to 64 characters. The call has a limit of 150 ms. If it fails or takes longer, the hook sends no name.
If `tmux` is not on `PATH`, the hook looks in `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`.
The prompt text, the tool input, the tool output and the transcript path do not leave `ledgectl`.

Each session has the topic `claude.session.<id>`. The `claude.` namespace is reserved.
Only `ledgectl claude-hook` writes these topics. `SessionEnd` removes the row.
A row with no event for 6 hours expires.
After a crash of Claude Code, no `SessionEnd` comes and the row stays. To remove it,
run `ledgectl state list claude.session` to find its topic, then `ledgectl state delete claude.session.<id>`.

### Known limits

- When you deny a permission dialog, Claude Code sends no event. The row stays in `needs-you` until the next prompt.
- When Claude Code runs two calls of one tool at the same time, the end of one call can clear `needs-you`
  while the dialog of the other call is still open.

## Now playing

The `core.now-playing` widget shows what plays in Google Chrome.
The only music source is a YouTube Music tab (`music.youtube.com`) or a YouTube video tab (`www.youtube.com/watch`).
A YouTube Music tab comes before a YouTube tab.
The app reads the tab title each 5 s. It skips incognito windows.

```json
{ "id": "music", "type": "core.now-playing", "frame": [4, 0, 4, 2] }
```

The widget shows a text and three controls: previous, play/pause and next.
The widget has the sizes 4×2, 5×2, 6×2 and 6×4. A wider tile gives the text and the controls more width.
A title that is too long ends in "…". It has one line when a second line is under it, else two lines.
For a YouTube video, the text is the video title.
For YouTube Music, the text is the song name. In some states that site gives no song name in its tab title, and the text is then `YouTube Music`.
Chrome does not tell if the tab plays, so the widget shows no play state, no artwork and no progress bar.

The app reads the tab title through Apple Events, so it needs the Automation permission for Google Chrome:

- The app never asks for the permission when it reads the title. Until you answer the prompt, the widget shows
  "Tap play/pause to allow Ledge to control Google Chrome".
- Tap play/pause one time. macOS then asks for the permission. Click **Allow**.
- If you denied it, the widget shows "Allow Ledge to control Google Chrome" and the settings path.
  Open **System Settings > Privacy & Security > Automation**. Under **Ledge**, turn on **Google Chrome**.

The controls send the system media keys. The media keys need the Accessibility permission.
Without the permission, macOS drops the keys with no error. Thus the app sends no key, and the command fails.
`ledgectl media` then prints `action_failed`. The widget shows "Allow Accessibility to use the controls" under the title.
The controls stay on, so a tap tries again.

To grant the permission, select **Grant Accessibility Permission…** in the menu bar item.
Then turn on **Ledge** in the Accessibility settings.
An ad-hoc build can lose the permission at each build.
See [Signature and permissions](#signature-and-permissions).

A media key goes out only when the app saw a YouTube tab with a title in the last 15 s.
Without that tab, the command fails, and `ledgectl media` prints `action_failed`.
The reason: with no media app, macOS starts the Music app when it gets a media key.
The app never opens Chrome or a music app.

To control the music from a script or a button, use `ledgectl media toggle|next|previous`,
or a button with the `media` action. The app publishes the track to the topic `core.now-playing`.

## Web widget

The `core.web` widget shows a web page in a tile.

```json
{ "id": "status-page", "type": "core.web", "frame": [8, 0, 4, 2],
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

The tile identifies itself as Safari, so pages that check the browser load.
By default, a page plays no sound or video until a tap.
Set `autoplay` to `true` to let the page start media itself.
A music player needs this to go from an ad to the song, and from one song to the next.
The widget gets taps, drags and scrolls. It gets keyboard input only in typing mode, on a tile with `keyboard` set to `true`.
Its page also gets keyboard input in its **Open Web Tile** window.
To sign in to a tile with `keepData`, use **Open Web Tile** in the menu bar item. See [Open a web tile in a window](#open-a-web-tile-in-a-window).

A web tile stays loaded when its page does not show.
Its media continues, and its page does not load again when you come back.
The tile then gets no touch, and the 120 s return to `url` and `refreshSeconds` continue.
WebKit treats the hidden page as a background tab, so it can slow the timers of the page.
A layout change to the `config` or the `id` of a tile gives the tile a new page.

The navigation limits:

- A link in the page can go to any `https` or `http` page.
- A `file://` page can only go to files in the folder of the `url` file.
- A link that opens a new window does nothing. The widget refuses downloads, pop-ups, page dialogs and other URL schemes.
- After 120 s with no input, a tile on a different host goes back to `url`.
- The page has no context menu.
- By default, the widget keeps no site data: no cookies and no cache stay after the app stops.
- With `keepData`, the tile keeps its cookies and site data after a restart, in a store of its own.
  For example, a consent page that you answer one time does not show again.
- No two tiles share a store. The `id` of the tile selects its store, so a new `id` gets a new, empty store.

WebKit keeps each store in a folder with a UUID name:
`~/Library/WebKit/io.github.alanjose10.Ledge/WebsiteDataStore/<UUID>/`.
The UUID comes from the tile `id`.
The app does not remove a store when you remove its tile or change its `id`.
To remove the site data of all tiles, stop the app, and then remove the `WebsiteDataStore` folder.
- When the `url` page does not load, the tile shows "Page not available" and a **Retry** button.

### Type in a web tile

Set `keyboard` to `true` on a tile to type in its page, for example to search for a song in YouTube Music.
The dashboard then takes the keyboard in "typing mode", and only for that tile.

```json
{ "id": "music", "type": "core.web", "frame": [0, 0, 6, 4],
  "config": { "url": "https://music.youtube.com", "keepData": true, "autoplay": true, "keyboard": true } }
```

Typing mode starts when you tap a text field of the page: a text `input`, a `textarea` or an editable element.
The tap must be on the field itself. A tap on a label or an icon that then moves the focus to a field does not start typing mode.
The focus of the field must come 1 s or less after your tap on the same tile.
The app records the time of the tap itself. A page that moves the focus to a field with no tap gets no keyboard.
A tap starts typing mode one time only.

When typing mode starts, the app notes the app in front and makes the panel the key window.
The dashboard does not become the active app. The panel takes the keyboard while the noted app stays the active app.

Typing mode ends at each of these events:

- The text field loses the focus.
- You press Esc or Return. The page gets the key first, so a search runs, and then typing mode ends.
- You tap or click outside the tile: on another tile, on another window or on another display.
- The page of the dashboard changes, or the tile loads a new web page.
- The screen locks, the screen saver starts, the Mac or the displays sleep, or another user session becomes active.
- A layout reload removes the tile, or sets `keyboard` to `false`.
- 60 s go by with no key press.

When typing mode ends, the page loses the keyboard, and the panel stops being the key window.
Your keys then go to the app in front.

While typing mode is on, the tile has a blue border and a keyboard symbol at its top right corner.
When you see them, your keys go to the dashboard.

A tap on a `keystroke` button during typing mode first ends typing mode.
The app waits until the noted app is in front again, for at most 0.5 s. Then the button sends its keys to that app.
A button up to 2 s after the end of typing mode also waits.
If a dashboard window still has the keyboard after the wait, the button sends no key. The action fails with the cause `dashboard has the keyboard`.

A layout change to `keyboard` gives the tile a new page.
The simulator window takes the keyboard in typing mode as the panel does.

### Open a web tile in a window

Out of typing mode the panel takes no keyboard input.
To sign in, search or type in a page, open the tile in a window.

1. Set `keepData` to `true` on the tile.
2. In the menu bar item, select **Open Web Tile**, and then the tile.
   Each entry shows `<page name> · <widget id> (<host of the url>)`.
3. Use the page in the window that opens.
4. Close the window. The page goes back into the tile.

What moves:

- The window comes to the front and takes the keyboard, but the dashboard does not become the active app.
  The menu bar stays with the app in front. A touch from the Edge cannot activate the dashboard, so this is necessary.
- The live page of the tile on the panel moves into the window. It is the same page, not a copy.
  Media continues, and the page does not load again.
- While the page is in the window, the tile shows **In a window · tap to bring back**.
  A tap on the tile closes the window and puts the same page back in the tile. This is the same as the close button.
  To bring the window to the front, pick **Open Web Tile** again.
- In the window, the page zoom is 1. In the tile, the page has the `zoom` of the tile again.
- The 120 s return to `url` and `refreshSeconds` stop while the page is in the window. They start again when it comes back.
- Typing mode of the tile does not start while the page is in the window. The window itself takes typing.
- The simulator has its own pages. A page in the simulator never moves.
- When the panel has no page for a tile, its entry shows "not loaded", and you cannot select it.

The toolbar of the window has these items:

- **Back**, **Forward** and **Reload**.
- The address field. Press Return to load the address. An address with no scheme gets `https://`.
  The field accepts only `https` and `http` addresses.
- **Clear Site Data**. It asks for confirmation. Then it removes all cookies and site data of the tile, and loads `url` again.
  You are then signed out of the sites of the tile.

Pop-ups:

- In the window, a page can open a pop-up, for example a Google sign-in. The pop-up opens in a second window above the first.
- The pop-up shares the store of the tile, so `window.opener` works.
- When the page of the pop-up closes itself, the pop-up window closes.
- A pop-up opens only for an `https`, `http` or `about:blank` address. The tile itself still opens no pop-ups.
- A window has at most 4 pop-ups at a time. The page cannot open a fifth pop-up.

Close:

- When the window closes, the same page goes back into the tile. The page stays where the window left it, and does not load again.
- When the window closes, your keys go to the app in front.
- A `keystroke` button sends its keys to the app in front, also while the window has the keyboard.
  The window and its pop-ups then lose the keyboard. To type in the window again, click it, or pick **Open Web Tile** again.
- If a window of the dashboard keeps the keyboard, the button sends no key. The action fails with the cause `dashboard has the keyboard`.
- A second selection of the same tile brings its open window to the front.
- When a layout change removes the tile, or changes its `config` or its `id`, the window closes. The tile then gets a new page.

Other limits:

- The window uses the store of the tile. The sign-in stays in that store only. No other tile and no Safari profile gets it.
- The window identifies itself as Safari, as the tile does.
- The sign-in stays after a restart, until the site ends it. A new tile `id` gets a new, empty store, so you sign in again.
- The window refuses downloads, file uploads, the camera, the microphone, the location and other URL schemes.
- When the web content process of the window stops, the page loads again. After a second stop within 10 s, the window shows the stopped page and does not load it.

## Security

- `LEDGE_HOME` comes from the environment of the process that starts the app. That process is trusted, as the layout file is. No socket request can change it.
- The app has no network port. `ledgectl` talks to the app through a Unix socket, `ledge.sock`, in the config folder.
- The socket has mode `0600`, and the config folder has mode `0700`. Only your user can connect.
- If the config folder is a symlink or is not a folder, the app does not use it. The app then runs with no socket and no `state.json`, and the menu bar item shows the error.
- The socket accepts at most 64 connections at the same time. The app closes a new connection above that number at once.
- The socket can run only the `page` and `media` actions. It refuses all other kinds, also `timer` and `level`, with the error `forbidden`.
  A `level` action from a script could wear out the memory of the Edge.
- `shell` and `keystroke` actions come only from `layout.json`. A process that can write `layout.json` can already run code as your user.
- The `core.`, `claude.`, `weather.` and `timer.` prefixes are reserved for the app. The socket cannot publish to them or delete from them. Only the `claude-hook` operation writes a `claude.` topic. The one exception: the socket can delete a session row, `claude.session.<id>`.
- The app never edits the Claude Code settings. Only eight fields of a hook payload, the terminal and the tmux session name go to the app.
  See [What leaves the hook](#what-leaves-the-hook).
- The app runs one fixed AppleScript. It reads the tab URLs and titles of Google Chrome and changes nothing.
  No socket request, state value or web page can change the script or start an app.
- The socket cannot read or write the private topics, `calendar` and each topic under `calendar.`. They are not in `state.json`.
- The brightness service writes only the VCP code `0x10`, and only to the Edge. It checks the EDID of the monitor before the first write.
  It loads the three private `IOAVService` functions of IOKit at run time. If a macOS update removes one, the Edge brightness is not available. The app still runs.
- **Touch Other Apps** uses the private function `CGEventSetWindowLocation` and the event field 51 (the window number).
  It posts events only to one app, never to the system event tap. If the function is absent, the app drops the touch.
- The weather service sends requests to Open-Meteo (`geocoding-api.open-meteo.com` and `api.open-meteo.com`).
  Only the city name (one time) and the position of the city leave the Mac. They go with no account and no key.
  Private mode sends no request. The app has no other network call of its own.
  The sliders, the **Dashboard** switch and **Touch Other Apps** send nothing off the Mac.
- The web widget gets keyboard input only in two places. See [Type in a web tile](#type-in-a-web-tile) and [Open a web tile in a window](#open-a-web-tile-in-a-window).
  - Typing mode, on a tile with `keyboard: true`. Only a real tap on a text field starts it.
  - The **Open Web Tile** window of a tile, and its pop-ups. A `keystroke` button takes the keyboard from them before it sends its keys.
- On a tile with `keyboard: true`, a script of the app reports the focus of text fields to the app. It runs in a content world of its own, so the page cannot post to the app.
  The app accepts only the two messages `in` and `out`. The web widget has no other bridge to the app. A page cannot open a window or a URL in another app.

## Signature and permissions

A `keystroke` action, the now-playing controls and **Touch Other Apps** need the Accessibility permission.
The Calendar tile needs the Calendar permission, and the timer notification needs the Notifications permission.
See [Calendar and Notifications](#calendar-and-notifications).
macOS binds the Accessibility permission to the signature of the app.
An ad-hoc signature changes at each build, so the app loses the permission after each `make app`.
To keep the permission, sign the app with a stable identity.

Make a self-signed code signing certificate one time:

1. Open Keychain Access.
2. Select **Keychain Access > Certificate Assistant > Create a Certificate…**.
3. Type a name, for example `Ledge Signing`.
4. Set **Identity Type** to **Self Signed Root**.
5. Set **Certificate Type** to **Code Signing**.
6. Click **Create**.

Build the app with that identity:

```sh
CODESIGN_IDENTITY="Ledge Signing" make app
```

Grant the permission:

1. Start the app with `open build/Ledge.app`.
2. Tap a `keystroke` button, or select **Grant Accessibility Permission…** in the menu bar item.
   **Grant Accessibility Permission…** also shows while **Touch Other Apps** is on.
3. In **System Settings > Privacy & Security > Accessibility**, turn on **Ledge**.
4. If Ledge is not in the list, click **+** and select `build/Ledge.app`.

If you build with a different identity, macOS asks for the permission again.

### Input Monitoring

Touch on the Edge needs the Input Monitoring permission. See [Touch](#touch).

- The app asks once, at the first start with the Edge connected.
- To grant it later, select **Grant Input Monitoring Permission…** in the menu bar item.
  Then turn on **Ledge** in **System Settings > Privacy & Security > Input Monitoring**.
- After a grant, open the menu bar item. The app then tries again to open the touch device.
- The stable signature keeps the permission over a build. An ad-hoc build loses it, as for the Accessibility permission.

### Calendar and Notifications

- **Calendar:** `core.calendar` needs full access to events. The app asks at the first start with a calendar tile in the layout.
  To grant it later, select **Grant Calendar Access…** in the menu bar item. See [Calendar](#calendar).
- **Notifications:** the timer end notification needs alert and sound. The app asks at the first start of a timer.
  No menu item exists for it. To change it, use **System Settings > Notifications > Ledge**.
  Without the permission, the timer works and only the tile pulses.
- The stable signature keeps both permissions over a build. An ad-hoc build can lose them.
- In [private mode](#run-an-isolated-instance), the app asks for neither.

## The menu bar item

The menu bar item shows a grid symbol. It shows a warning symbol when the layout file has an error, or when the Edge has no touch device.
The menu has these items:

- The layout error, if one exists.
- **Socket not available**, if the socket did not start. `ledgectl` then cannot connect.
- **Edge touch not connected: connect the USB-C cable again**, if the panel is on the Edge but the Edge has no touch device for 5 s. See [Touch](#touch).
- **Grant Input Monitoring Permission…** opens the Input Monitoring settings. It shows only when the app does not have the permission.
  It does not show in private mode. See [Touch](#touch).
- **Grant Calendar Access…** asks for the Calendar permission when you did not decide yet. If you denied it, it opens the Calendars settings.
  It shows only when the app does not have full access and the layout has a `core.calendar` widget.
- **Grant Accessibility Permission…** opens the Accessibility settings. It shows only when the app does not have the permission, and the layout has a `keystroke` action, a `media` action or a `core.now-playing` widget, or **Touch Other Apps** is on.
- **Dashboard** shows or hides the dashboard. A switch on the right of the row shows that it is on. See [Dashboard On/Off](#dashboard-onoff). It is above **Reload Layout**, with a separator below it.
- **Reload Layout** loads the layout file again.
- **Open Layout File** opens `layout.json` in its default app.
- **Reveal Config Folder** shows the file in the Finder.
- **Page** selects the page.
- **Open Web Tile** moves the page of a `core.web` tile with `keepData` into a window. It shows only when the layout has such a tile. See [Open a web tile in a window](#open-a-web-tile-in-a-window).
- **Display** selects the display for the panel. **Automatic** selects a display named `XENEON EDGE`, or else a 2560×720 display. The main display is not available.
- **Unlock Edge** puts the panel on one Space of the Edge only. See [Unlock the Edge](#unlock-the-edge).
- **Experimental: Touch Other Apps** sends a tap and a scroll on the Edge to the app under the finger. It is off by default. See [Touch in other apps](#touch-in-other-apps).
- **Show Simulator** shows or hides the simulator window.
- **Start at Login** starts the app when you log in. See [Start at login](#start-at-login).
- **Quit Ledge** stops the app.

## Dashboard On/Off

Use this to turn the dashboard off for a time, so that the Edge shows a normal desktop.
Use the **Dashboard** switch in the menu bar item. The switch shows that the dashboard is on. A click on the title also moves the switch. The menu stays open after the click.
The app saves the setting. It is on by default. In [private mode](#run-an-isolated-instance), the item does not apply.

When you turn the dashboard off, the app does these steps in this order:

1. It ends typing mode of a web tile.
2. It closes each **Open Web Tile** window. The page goes back to its tile.
3. It hides the panel.

While the dashboard is off:

- The web tiles stay loaded. Music in a web tile plays on.
- The socket, the state, the services, the timers and the timer notifications run as before.
- A display change does not show the panel.
- The app keeps the touch device. A touch never moves the cursor on the main display.
- A touch does nothing. With **Touch Other Apps** on, it goes to the app under the finger. See [Touch in other apps](#touch-in-other-apps).
- A momentum that runs stops.

When you turn the dashboard on, the panel shows on the Edge. With **Unlock Edge** on, it shows on the Space that the Edge shows now.
If no Edge is connected, the panel shows when the Edge comes back.
A restart keeps the setting. The log category `display` shows `dashboard on=<true|false>`.

## Unlock the Edge

Use this to show a normal app on the Edge for a short time, for example a video call.
The app saves the setting. It is off by default.

1. Make sure that **System Settings > Desktop & Dock > Displays have separate Spaces** is on. This is the default.
   Without it, a Space switch changes all displays.
   Unlock needs at least two desktops on the Edge. To add one, quit the dashboard or unlock it.
   Then move the pointer to the Edge, open Mission Control, and click **+**.
2. Select **Unlock Edge** in the menu bar item. The panel stays on the Space that the Edge shows now.
3. Move the pointer to the Edge, and press Ctrl-→ or swipe on the trackpad. The Edge shows a normal desktop.
4. Open the app on that desktop.
5. To go back, move the pointer to the Edge, and press Ctrl-←.
6. To put the panel on all Spaces again, select **Unlock Edge** again.

While unlocked, Mission Control works on the Edge. It shows the desktops of the Edge and their windows.
Drag a window to a different desktop or display there. While locked, the panel covers Mission Control on the Edge.

Locking covers every app on the Edge. To get to an app again, do one of these:

- Switch the Edge to the desktop that you use for the panel, not the desktop of the app.
  The panel covers both, so use Ctrl-← or Ctrl-→ with the pointer on the Edge.
  Then select **Unlock Edge**, and switch to the desktop of the app.
- Select **Unlock Edge**, open Mission Control, and move the window of the app.

On a Space without the panel, a touch on the Edge does nothing. The app still holds the touch device,
so a touch does not move the cursor. The dashboard never takes the focus, also when it is unlocked.

If the panel is on a wrong Space after a display change, switch the Edge to the Space that you want for the panel.
Then select **Unlock Edge** two times. The panel goes on the Space that the Edge shows now.

### Touch in other apps

This feature is experimental. Select **Experimental: Touch Other Apps** in the menu bar item. A check mark shows that it is on.
The app saves the setting. It is off by default.

- It acts only while **Unlock Edge** is on and the Edge shows a Space without the panel, or while the dashboard is off.
- It needs the Accessibility permission. Without it, the app drops each touch and the item **Grant Accessibility Permission…** shows.
  See [Signature and permissions](#signature-and-permissions).
- What works:
  - A tap clicks in the window under the finger.
  - A vertical drag scrolls that window, with momentum.
- What does not work: a drag that is not a scroll, a hold, a horizontal swipe, a menu and hover.
- Each tap brings the app of that window to the front. The dashboard itself never becomes active.
- The cursor does not move.
- The app drops a touch on the desktop, on a menu, on a pop-up, on the menu bar and on a window of the dashboard.
- Use `/usr/bin/log` with the category `touch` to see each dropped touch.

## Start at login

Select **Start at Login** in the menu bar item. A check mark shows that it is on. Select it again to turn it off.
The app reads the setting each time you open the menu.

- macOS registers the path of the app. Put the app in a stable place first, for example `/Applications`.
  If you turn it on for `build/Ledge.app`, macOS starts that build, and `make app` replaces it.
- If macOS needs your approval, the item shows **Start at Login (Approve in System Settings)**.
  Open **System Settings > General > Login Items** and turn on **Ledge**.
- If macOS refuses the change, the item is not available until the app starts again. The log gets the cause.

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
- [ ] A page change shows the page pill for about 1.5 s. A tap under the pill reaches the tile below it.
- [ ] Each source slides in the correct direction: touch, mouse, wheel, trackpad, `ledgectl page`, an action and the menu.
- [ ] The last page slides to the first page, and the first page slides to the last page.
- [ ] Music in a web tile does not stop during a slide.
- [ ] Do three fast swipes. The motion is smooth and ends on the correct page. On two pages, the second swipe moves in the swipe direction.
- [ ] The page pill stays above the pages and does not move during a slide.
- [ ] No tile shows outside the canvas during a slide.
- [ ] A web tile does not show outside the canvas during a slide.
- [ ] A tap or a scroll on a web tile of the old page during a slide does nothing.
- [ ] A web tile on the new page is not blank at the start of a slide.
- [ ] The text of a tile moves together with its tile background during a slide.
- [ ] With **Reduce motion** on in macOS, the page changes at once.

Weather, calendar and timer checks, on the Edge:

- [ ] The weather tile shows the right content at 1×1, 2×1 and 2×2, and °F with `"units": "fahrenheit"`.
- [ ] With no network for 20 minutes, the weather tile shows `Updated HH:MM`. After a wake it refreshes at once.
- [ ] A new event in Calendar shows in a few seconds. An event in progress has the highlight and goes away at its end. An all-day event shows in the top line.
- [ ] With `calendars` set to one calendar, the events of other calendars go away.
- [ ] Remove the Calendar access. The tile shows `No calendar access`, and the menu item shows.
- [ ] `ledgectl state get calendar.today` fails, and `state.json` has no calendar data.
- [ ] Tap a timer to start, pause and continue it. Hold it to reset it.
- [ ] After a page change or a restart of the app, the time of a timer is right.
- [ ] At the end, the timer tile pulses and one notification with a sound shows. Without the permission, only the tile pulses.
- [ ] Start a 2-minute timer, put a different app in front, and do not touch the dashboard. The notification comes 2 s or less after the end.

Touch checks, on the Edge, with the Input Monitoring permission:

- [ ] A tap on each widget type operates it. The cursor does not move.
- [ ] Disconnect the USB-C data link of the Edge, but keep the video. After 5 s the menu bar item shows a warning symbol, and the menu shows **Edge touch not connected**. Connect the link again: both go away, and touch works with no restart.
- [ ] Unplug the Edge, with video and USB. No warning shows. Plug it in again: no warning flashes.
- [ ] A hold on a button with a `holdAction` runs that action. The release runs nothing.
- [ ] A hold on a button with no `holdAction` runs nothing.
- [ ] A swipe changes the page in both directions.
- [ ] A swipe that starts on a button does not fire it, and changes the page.
- [ ] A swipe that starts on a web widget changes the page.
- [ ] A swipe changes one page only, also when the finger moves a long way.
- [ ] A drag with the mouse on a button changes the page. The button does not fire.
- [ ] A drag with the mouse on a web widget changes the page. No text is selected.
- [ ] A drag with the mouse on a slider moves the slider. The page does not change.
- [ ] One move of the thumb wheel of the mouse on the Edge changes one page. A two-finger trackpad swipe changes one page.
- [ ] In the simulator window, the mouse drag, the wheel and the trackpad swipe change the page as on the Edge.
- [ ] A vertical wheel scroll or trackpad scroll still scrolls a web widget.
- [ ] Press a button with a hold action for 0.5 s, then drag. The hold action runs. The page does not change.
- [ ] A vertical drag scrolls the web widget. The 120 s return to `url` counts the touch as input.
- [ ] A `core.web` tile with `keepData` on `https://music.youtube.com`: answer the consent page, restart the app. The consent page does not show again.
- [ ] **Open Web Tile** shows only when the layout has a `core.web` tile with `keepData`. It lists each such tile.
- [ ] Play music in a `https://music.youtube.com` tile with `autoplay`. Open the tile in a window: the music continues. Close the window: the music continues.
- [ ] Open the tile in a window. The tile shows **In a window · tap to bring back**.
- [ ] Tap **In a window · tap to bring back** on the Edge. The window closes, the same page shows in the tile at its zoom, and the music continues. The keys go back to the front app. The log shows "A web tile window closed". With `--debug`, the log also shows "A tap on the placeholder".
- [ ] Cover the window with other app windows. Pick **Open Web Tile** for the tile again. The window comes to the front, and you can type in it.
- [ ] Click the window with the mouse. It comes to the front and takes the keys. The menu bar stays with the other app.
- [ ] In the window, Command-V pastes, and Command-W closes the window.
- [ ] Open a Google sign-in pop-up from the window. You can type in the pop-up.
- [ ] In the window, type in the search field of the page. The search runs.
- [ ] In an "Open Web Tile" window, open the YouTube Music search and press Esc. The search closes, and the window stays open. Do the same in a pop-up.
- [ ] Sign in to Google in the window of a `https://music.youtube.com` tile. Write down the result: Google accepts the sign-in, or shows "This browser or app may not be secure". If a pop-up opens, it closes itself after the sign-in.
- [ ] Close the window. The tile shows the same page, signed in, at the tile zoom. The page does not load again.
- [ ] Type an address with no scheme in the address field, and press Return. The page loads with `https://`.
- [ ] Select **Clear Site Data**, and confirm. The page loads again, signed out. Restart the app: it is still signed out.
- [ ] Restart the app. The tile is still signed in.
- [ ] After the window closes, a `keystroke` button sends its keys to the app in front, not to the dashboard.
- [ ] Open the tile in a window, and type in its search field. Then tap a `keystroke` button with Command-V. The keys go to the app in front, and the page gets no paste.
- [ ] After that, type on the keyboard. No key reaches the window. Click the window: you can type in it again.
- [ ] Do the two checks above with a Google sign-in pop-up as the key window.
- [ ] With the window as the key window, tap a `keystroke` button. The log shows no "Keystroke refused" line.
- [ ] While the window shows, a tap on the panel does not make the panel the key window.
- [ ] While the window shows, remove the tile from `layout.json`. The window closes.
- [ ] A `core.web` tile with `autoplay` plays music. Swipe to the next page: the music continues. Swipe back: the page shows as before, with no reload.
- [ ] On the next page, a tap at the place of the hidden web tile operates the tile that shows, not the web page.

Typing mode checks, on the Edge, with a `core.web` tile on `https://music.youtube.com` with `keyboard: true`:

- [ ] Tap the search field. The tile shows the blue border and the keyboard symbol. Type a song name, press Return. The search runs, and the border goes away.
- [ ] Tap the search field and press Esc. Typing mode ends, and the app that was in front gets the keys again.
- [ ] Note if the Return key and the Esc key reach the page before typing mode ends, also when the page keeps the field focused.
- [ ] In typing mode, tap a `keystroke` button. Typing mode ends, and the keys go to the app that was in front, not to the dashboard.
- [ ] Out of typing mode, a `keystroke` button sends its keys to the frontmost app, as before.
- [ ] Load a page that focuses a text field on its own, for example with `autofocus`. No border shows, and the keys stay with the app in front.
- [ ] A tile with no `keyboard` field: a tap on its search field shows no border, and the keys stay with the app in front.
- [ ] In typing mode, click a window on the main display. Typing mode ends.
- [ ] In typing mode, swipe to the next page. Typing mode ends.
- [ ] In typing mode, lock the screen. After the unlock, typing mode is off.
- [ ] In typing mode, wait 60 s with no key. Typing mode ends.
- [ ] In typing mode, quit the app that was in front. At the end of typing mode, no dashboard window keeps the keyboard.
- [ ] After typing mode ends, type in the front app. No key reaches the tile.
- [ ] Do the check above for each end: Esc, Return, a tap outside, a `keystroke` button and 60 s idle.
- [ ] Stream the log with `--debug`. Note the lines "Typing mode start" and "Typing mode end". They show `appActive`, `windowKey` and the front app.
  The front app shows as `<private>` when the log hides private data.
- [ ] End typing mode, then tap a song row of the tile. No border shows.
- [ ] In typing mode, tap the search field of a second web tile with `keyboard: true`. At the end, the first noted app gets the keys again.
- [ ] End typing mode with Esc, and then with a `keystroke` button. The Edge screen does not flash black.
- [ ] A touch at each of the four corners hits within a few points of the corner.
- [ ] Touch works again after you unplug and plug in the Edge.
- [ ] Touch works again after sleep and wake.
- [ ] With the screen locked, a touch on a button runs nothing.
- [ ] With the screen saver on, a touch runs nothing.
- [ ] With the displays asleep, a touch wakes them and runs nothing.
- [ ] The frontmost app and the key window do not change after each gesture.
- [ ] With the permission removed, the menu item shows, and touch moves the cursor as before.

Unlock checks, on the Edge, with **Displays have separate Spaces** on and two Spaces on the Edge:

- [ ] With **Unlock Edge** off, the panel shows on each Space of the Edge.
- [ ] Turn **Unlock Edge** on. The panel stays on the current Space of the Edge.
- [ ] With the pointer on the Edge, Ctrl-→ shows a normal desktop on the Edge. The main display does not change.
- [ ] An app window on that desktop works with the mouse and the keyboard.
- [ ] On that desktop, a touch on the Edge does nothing. The log shows `drop`.
- [ ] Ctrl-← shows the dashboard again, and a tap on a button works.
- [ ] A keystroke button still sends its keys to the frontmost app.
- [ ] With **Unlock Edge** on and the pointer on the Edge, Mission Control shows the desktops of the Edge and their windows.
  The panel does not cover it. Drag an app window to a different desktop.
- [ ] With **Unlock Edge** off, the panel does not show as a window in Mission Control.
- [ ] With one desktop on the Edge, unlock, open Mission Control on the Edge, and click **+**. A second desktop shows.
- [ ] Put an app on the second desktop, and turn **Unlock Edge** off. The panel covers the app.
  Then switch the Edge to the other desktop, unlock, and switch to the desktop of the app. The app shows.
- [ ] Repeat the step above, but unlock and move the app window in Mission Control instead.
- [ ] Turn **Unlock Edge** off while the Edge shows the normal desktop. The panel shows at once.
- [ ] Start the app with **Unlock Edge** on. The panel shows on the current Space of the Edge.
- [ ] While unlocked, on the normal desktop, sleep and wake, then unplug and plug in the Edge. The Edge does not jump to the panel Space.
- [ ] While unlocked, after an unplug and replug, or a wake that disconnects the Edge, note if the panel goes on the Space of the app.
  It can: the panel orders in on the Space that the Edge shows at that time. Then use the recovery above.
- [ ] While unlocked, select a different display in the **Display** menu. The panel shows on the current Space of that display.

Momentum checks, on the Edge:

- [ ] A flick in a long web page goes on after the lift and slows down. The web view follows the momentum events.
  Check a local page and the YouTube Music tile.
- [ ] A slow drag that stops before the lift does not go on.
- [ ] A touch during a fling stops it at once. It does not open the link under the finger. The log shows `momentum stop`.
- [ ] In a long local page, flick to the bottom and to the top. Let the fling end by itself, and also stop it with a touch.
  Each time, the page springs back to the last row or the first row. No dark gap stays.
- [ ] In the YouTube Music tile, a finger drag and a flick scroll the page. The page springs back at each end.
- [ ] A swipe to the next page during a fling stops the fling, and the page changes.
- [ ] Lock the screen during a fling. After the unlock, the page does not move.
- [ ] Start a fling, then put the displays to sleep with `pmset displaysleepnow`. After the wake, the page does not move.
- [ ] Change the page with `ledgectl` during a fling. The fling ends. A touch that is down gives no tap on the new page.
- [ ] A fling runs smoothly at the refresh rate of the Edge. It goes on while a menu of the menu bar item is open.
- [ ] A fling does not make a dashboard window key or main. A `keystroke` button still sends its keys to the front app.
- [ ] The log shows `fling` at the info level, with no speed. The speed shows only with `--debug`.

Slider checks, on the Edge:

- [ ] Drag the volume slider. The volume changes with the finger, and the macOS volume shows the same value. The value at the lift stays.
- [ ] Tap the volume pill. The value does not change.
- [ ] Set the volume to 5 %. Drag up from the bottom of the vertical pill, and right from the left of the horizontal pill.
  The fill follows the finger, and the volume changes. A tap on the speaker icon still mutes.
- [ ] Hold a finger still on a slider for 1 s, then lift. The value does not change. Do this on a vertical and on a horizontal pill.
- [ ] Hold the speaker icon for 1 s, then lift. The mute does not change, and the value does not change.
- [ ] Hold a finger still on a slider, and change the page with `ledgectl`. The value of the slider does not change.
- [ ] Tap the speaker icon. The volume mutes. Tap again to unmute. The icon shows `speaker.slash` while muted.
- [ ] Press a volume key. The slider shows the new value in 1 s or less.
- [ ] Change the output to headphones. The slider shows the volume of the headphones.
- [ ] Select an output with no volume control, for example a display over HDMI. The tile shows `No volume control`.
- [ ] Check a device with no main volume, only channels 1 and 2. The slider sets both channels.
- [ ] Drag the Edge brightness slider from 100 % to 10 % and back. The Edge follows with no visible lag, and the value at the lift stays.
  The pill does not jump back to the old value after the lift.
- [ ] Change the brightness with the buttons of the Edge, then change the page and come back. The slider shows the new value.
- [ ] After a sleep and wake, and after an unplug and replug of the Edge, the brightness slider shows the right value.
- [ ] With the Edge not connected, the brightness slider shows `Edge does not answer`.
- [ ] The log shows "The Edge display service is found." at the start with the Edge connected.
- [ ] The brightness of another monitor does not change during any brightness check.
- [ ] A horizontal drag that starts on a slider does not change the page. This holds for a vertical and for a horizontal slider.
- [ ] A drag that starts beside a slider and goes over it changes the page, not the slider.
- [ ] On a vertical pill, a drag up raises the value. On a horizontal pill, a drag right raises it.
- [ ] A button with a `level` action sets the value. Check `set` and `toggle-mute`.
- [ ] With the mouse, a drag on a slider works, and a click on the pill does nothing.
- [ ] A drag shows the percent at the far end of the pill. The icon and the percent have the right color on the fill and on the track.
- [ ] VoiceOver reads the `label` and the percent of a slider.
- [ ] No dashboard window becomes key or main during a slider drag. A `keystroke` button then still sends its keys to the front app.

Dashboard On/Off checks, on the Edge:

- [ ] The menu item is above **Reload Layout**. The switch shows its color at once when the menu opens. The title lines up with the other titles. A click on the title toggles the switch. VoiceOver reads "Dashboard" with its state and can toggle it. The switch shows that the dashboard is on. The state stays after a quit and a start.
- [ ] Turn the dashboard off. The Edge shows a normal desktop. No dashboard window becomes key or main, and the front app stays active.
- [ ] With the dashboard off, a touch does nothing, and the log shows `drop`. A touch never clicks on the main display.
- [ ] Turn the dashboard off in typing mode of a web tile. Typing mode ends, and the keys go back to the front app.
- [ ] Open a web tile in a window, then turn the dashboard off. The window closes. After **On**, the page shows in its tile.
- [ ] Play music in a web tile, then turn the dashboard off. The music plays on. If it stops, note it. The fallback is to keep the panel in, with alpha 0.
- [ ] Start a 1-minute timer, then turn the dashboard off. The notification shows at the end.
- [ ] With the dashboard off, publish a topic with `ledgectl`. After **On**, the tile shows the value.
- [ ] Start the app with the dashboard off. The panel never shows, not even for one frame. The switch is off.
- [ ] With the dashboard off, unplug and plug in the Edge, change the **Display** choice, and toggle **Unlock Edge**. The panel stays out.
- [ ] Turn the dashboard on. The panel shows on the Edge. With **Unlock Edge** on, it shows on the Space that the Edge shows now.
- [ ] Turn the dashboard on with no Edge connected. Nothing shows. The panel shows when the Edge comes back.
- [ ] Turn the dashboard off during a fling, and during a slider drag. The page does not move after **On**. Note what the slider drag does up to the lift.
- [ ] The log shows `dashboard on=<true|false>` in the category `display` at each change and at the start.

Touch checks for other apps, on the Edge, with **Unlock Edge** on and an app on another Space of the Edge:

- [ ] With **Experimental: Touch Other Apps** off, a touch there does nothing. The log shows `drop`.
- [ ] Turn it on. A tap on a button of the app operates it, and the app comes to the front. The cursor does not move.
- [ ] Watch the cursor during 20 taps and 10 scrolls. It does not move, also for one frame.
- [ ] Start the app from the Finder or with **Start at Login**, not only with `make run`. The activation works. If it does not, check that the Accessibility fallback brings the app to the front.
- [ ] A tap in a text field of TextEdit, Safari and Chrome puts the caret there. Type: the keys go to that app.
- [ ] A vertical drag scrolls the app under the finger, with momentum. The fling coasts and ends.
- [ ] A still touch during a fling in the other app stops it, with no click.
- [ ] A horizontal swipe and a hold do nothing.
- [ ] A touch on an open menu, on a pop-up and on the desktop does nothing.
- [ ] Open an **Open Web Tile** window over an app on another Space. A tap on the window does nothing, and the app behind it gets no touch.
- [ ] After a tap in the other app, no dashboard window is key. A `keystroke` button on the dashboard sends its keys to that app.
- [ ] Do a fling in the other app, then switch the Edge to the panel and touch. The fling ends, and the dashboard gets no tap from that touch.
- [ ] A tap on the dashboard Space operates the dashboard, and no event reaches the other app.
- [ ] Lock the screen, also during a fling in the other app. The fling ends, and a touch does nothing.
- [ ] Restart the app. The switch is still on.
- [ ] Remove the Accessibility permission. A touch on the other Space does nothing, the app does not crash, and **Grant Accessibility Permission…** shows.
- [ ] With the dashboard off and the item on, a tap and a scroll on an app on the Edge operate it, and the cursor does not move.
