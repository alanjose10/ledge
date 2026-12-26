# Ledge for macOS — Design

Status: draft for approval.
Supersedes: `../archive/2026-12-draft-system-design.md`.

Items that depend on the hardware or on external behaviour have the mark **[verify]**.
Items that the author decided without input from the owner have the mark **[call]**.

## 1. Intent

The Corsair Xeneon Edge is a 2560×720 touch strip. On macOS it is only a small second
display. This app makes it a permanent dashboard: a grid of widgets and shortcut buttons
that is always there and never behaves like an open app.

Version 1 has one user: the owner, on the owner's Mac. Its purpose is to prove that the
dashboard is useful each day before more work goes into a plugin platform. The most
important information on the screen is the state of each Claude Code session,
specifically which session waits for the user.

The Edge hardware is not available yet. Version 1 must be fully usable on a simulator
window or on any second display.

## 2. Goals, non-goals, anti-goals

### Goals for version 1

- **Sticky surface.** The dashboard stays on the Edge on all Spaces. It has no Dock icon,
  no Cmd-Tab entry, and no Mission Control tile. It never takes focus from the active app.
- **Grid from a file.** `layout.json` puts each widget at a position and size on a grid.
  The app applies a changed file without a restart.
- **State from scripts.** One shell command publishes a JSON value that a widget shows.
- **Claude Code status.** A widget lists the sessions and highlights a session that waits
  for the user.
- **Now playing.** A widget shows and controls YouTube Music and YouTube tabs in Google Chrome.
- **Shortcut buttons.** A button sends a keystroke, opens an app or URL, or runs a command.
- **Seams for later.** Plugins, touch and edit mode fit later without a rewrite of the core.

### Non-goals for version 1

- Plugin manifests, provider processes, the web widget bridge, and the per-plugin trust model.
- Edit mode with drag and resize. The user edits `layout.json`.
- Direct HID touch. This is milestone 4 and needs the hardware.
- Context profiles, portrait orientation, and the MediaRemote backend.
- Notarization and distribution to other users.
- Corsair device control, App Store distribution, Windows and Linux. These stay out permanently.

### Anti-goals

- The dashboard takes focus. A "send ⌘B" button then sends the keys to the dashboard.
  One exception exists: typing mode in a `core.web` tile with `keyboard: true`. It ends with the keyboard back at the app in front, and a `keystroke` button never sends keys to the dashboard (`web-tile-media.md`).
- A local process can use the permissions of the app (see §9.3).
- A bad layout file, a bad state value or a broken web page stops the app.
- A Claude Code hook becomes slow or fails because the app does not run.
- A media query or a media key starts a music app or a browser that was closed.

## 3. Constraints

- macOS has no native touch support. Until milestone 4, all input is mouse input.
- The app cannot use the sandbox. It posts keystrokes, runs commands, and will seize a HID device.
- macOS binds the Accessibility and Automation permissions to the code signature. A build
  with an ad-hoc signature loses them at each rebuild. The build must sign with one stable
  identity (§5.2).
- The Edge is 720 pixels high. A menu bar on that display must not cover the dashboard.
- All built-in widgets must work with tap, long press and swipe only. They must not need
  hover, a right click or a keyboard. This keeps them correct when touch arrives.

## 4. Approaches

The shell is AppKit in all approaches, because the panel behaviour needs AppKit.

| Approach | Description | Trade-off |
|---|---|---|
| **A. Native widgets plus one web widget type** | Built-in widgets are SwiftUI in a type-erased registry. One built-in widget shows a URL in a `WKWebView`. | Lowest memory. Direct access to system APIs. Fewest unknowns for synthetic touch events. A new widget needs a rebuild. |
| B. One full-screen web view | The grid and all widgets are one web app. The native side is the panel, the services and a bridge. | Hot reload of all UI. Each native data source needs a bridge call. Touch must also reach web content in a different process. A second toolchain. |
| C. One web view for each widget | The Stream Deck plugin model from the first day. | Highest memory. It builds the platform that version 1 defers. |

**Picked: A.** The owner picked it on 2026-12-10. Touch is the largest risk and native
views give it the fewest unknowns. The one web widget type keeps the web path alive at a
low cost.

## 5. Architecture

```
┌───────────────────── Ledge.app (agent, no Dock icon) ─────────────────────┐
│                                                                                   │
│  LedgeShell (AppKit)          LedgeWidgets (SwiftUI)        LedgeCore (no UI)        │
│  ├ DisplayManager            ├ WidgetRegistry             ├ Layout model + checks │
│  ├ DashboardPanel            ├ GridView / PageView        ├ StateStore            │
│  ├ SimulatorWindow           └ Built-in widgets           ├ Action model          │
│  ├ StatusItem (menu bar)                                  ├ Protocol types        │
│  └ LayoutWatcher             LedgeServices                 └ JSONValue             │
│                              ├ ActionRunner + executors                           │
│                              ├ NowPlayingService                                  │
│                              ├ WeatherService, CalendarService, TimerService      │
│                              ├ ClaudeSessionMapper                                │
│                              └ SocketServer ◄──────────────┐                      │
└────────────────────────────────────────────────────────────┼──────────────────────┘
                                                             │ Unix socket, JSON lines
                 ledgectl ── Claude Code hooks, shell scripts, cron
```

Three rules carry the design:

1. All items on the grid are widgets. All data that a widget shows comes from the
   StateStore. All effects that a widget causes go through the ActionRunner.
2. A script publishes state with one shell command.
3. The host owns permissions and hardware. A caller outside the app never gets them.

### 5.1 Packages

One Swift package with these targets **[call]**:

| Target | Kind | Depends on | Content |
|---|---|---|---|
| `LedgeCore` | library | Foundation, CoreGraphics | `JSONValue`, layout model and validation, `StateStore`, action model, protocol types and codec |
| `LedgeServices` | library | `LedgeCore` | `ActionRunner`, executors, `NowPlayingService`, `ClaudeSessionMapper`, `WeatherService`, `CalendarService`, `TimerService`, `SocketServer` |
| `LedgeWidgets` | library | `LedgeCore` | `WidgetRegistry`, grid views, built-in widgets |
| `LedgeShell` | executable | all libraries | App delegate, panel, simulator, display handling, menu bar item, layout watcher |
| `ledgectl` | executable | `LedgeCore` | CLI client |

`LedgeCore` has no AppKit or SwiftUI import, so its tests run without a UI. It imports Foundation and CoreGraphics. The language
mode is Swift 6. The deployment target is macOS 15 **[call]**; one user means that older
systems give no benefit.

### 5.2 App bundle and signature

A script (`make app`) builds the package and assembles `Ledge.app` **[call]**. No
Xcode project exists. The reason is that all build steps then run from the command line.

- `Info.plist` sets `LSUIElement = true`, the bundle identifier `io.github.alanjose10.Ledge`
  **[call]**, `NSAppleEventsUsageDescription` and `NSCalendarsFullAccessUsageDescription`.
- `ledgectl` is in `Contents/MacOS/`. `make install` puts a symlink in `~/.local/bin`.
- The script signs the bundle with one stable identity, given in the `CODESIGN_IDENTITY`
  variable. An Apple Development certificate or a self-signed code-signing certificate
  are both sufficient. The README tells the user how to make one.
- The app starts at login through `SMAppService.mainApp`, with a menu bar toggle.

### 5.3 Concurrency model

- UI types and the `WidgetRegistry` are `@MainActor`. The layout store gets a copy of the size rules.
- `StateStore` is an actor. A subscriber gets an `AsyncStream`.
- `SocketServer` runs each connection as a task. It talks to the `StateStore` and to the
  `ActionRunner` only.
- Widgets read state through an `@Observable` adapter that the `WidgetContext` supplies.
  The adapter owns the subscription and cancels it when the view goes away.

## 6. Panel and display

### 6.1 The panel

The dashboard is one borderless `NSPanel` that covers the full `frame` of the target screen.

| Requirement | Mechanism |
|---|---|
| Not an open app | `LSUIElement = true`. A menu bar item gives the controls. |
| Same on all Spaces (locked, the default) | `collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]` |
| One Space of the Edge (unlocked, `edge-unlock.md`) | The menu item **Unlock Edge** removes `.canJoinAllSpaces`. The other Spaces of the Edge are then normal desktops **[verify]**. |
| Not in Mission Control | `.stationary`, and the window is a panel. |
| Never takes focus | `.nonactivatingPanel` style mask, and `canBecomeKey` returns `false`, except in typing mode of a `core.web` tile with `keyboard: true`. Typing mode has fixed start and end rules and gives the key status back at the end (`web-tile-media.md`, §6). |
| First click works | The hosting view returns `true` from `acceptsFirstMouse(for:)`. Without it, a click on a window that is not key is lost. |
| Owns the full screen | Window level `.mainMenu + 1`. With "Displays have separate Spaces" on, macOS draws a menu bar on each display. A lower level lets it cover the top of the dashboard. |
| Stays after unplug, replug, sleep | `DisplayManager` observes `NSApplication.didChangeScreenParametersNotification`, finds the target again and attaches the panel again. |

### 6.2 Target display

`DisplayManager` picks the target in this order:

1. The display that the user selected in the menu bar item. The app stores its
   display UUID (from `CGDisplayCreateUUIDFromDisplayID`) in `UserDefaults`. The
   `CGDirectDisplayID` itself is not stable after a reconnect.
2. A display whose localized name contains `XENEON EDGE`.
3. A display whose pixel size is 2560×720.
4. No target. The app shows no panel. The simulator opens if `Show Simulator` is on; it is on until the user sets it to off.

With a target, the simulator does not open at start. The menu item `Show Simulator` shows it
at any time, and its check shows whether the window is visible.

The app never puts the panel on the main display, also not when the user selected that
display earlier. The panel covers the full screen above the menu bar, so on the main
display it covers the menu bar item, which is the only control of the app. The `Display`
menu shows the main display as a disabled item. A display that the user selected and that
later becomes the main display is skipped.

### 6.3 Simulator

The simulator is a titled panel at the normal window level. It does not activate the app
and never becomes key, so a button in it behaves as a button in the dashboard panel does. Its content has an
aspect ratio of 32:9 and a default size of 1280×360 points. It shows the same `GridView`
as the panel. The menu bar item opens and closes it. It is the development surface until
the hardware arrives, and it stays as a preview after that.

### 6.4 Canvas and units

The grid always draws on a canvas with an aspect ratio of 32:9. On a target with a
different ratio, the canvas has the largest size that fits and sits in the center
**[call]**. The panel still covers the full screen, and the area outside the canvas is
black. Widgets thus have the same proportions on a second display, in the simulator and
on the Edge.

A widget must not use fixed pixel sizes, because the Edge can run at 1x (2560×720 points)
or in a HiDPI mode (1280×360 points), and the simulator is smaller. The grid gives each widget a `GridMetrics` value:

- `cell`: the size of one cell in points.
- `unit`: the canvas height divided by 720. Fonts, padding and corner radii are
  multiples of `unit`.

On a canvas of 2560×720 points, `unit` is 1. In the default simulator it is 0.5.

### 6.5 Menu bar item

Items: the layout error, if one exists; Grant Input Monitoring Permission… (only when
the touch device is in use and the permission is not granted); Grant Accessibility
Permission… (only when the layout needs it); Grant Calendar Access… (only when the layout has a
calendar tile and the access is not full; it asks if the access is not decided, else it opens the Calendars pane
of Privacy & Security); Reload Layout; Open Layout File; Reveal
Config Folder; Page (submenu); Display (submenu); Unlock Edge (`edge-unlock.md`); Experimental: Touch Other Apps; Show Simulator;
Start at Login; Quit.
The first row is **Dashboard**, with a self-drawn switch, as other macOS menu items have. Off hides the panel and keeps the touch device seized (`m6-touch-polish-sliders.md`).
Each open of the menu tries the touch seize again, so a grant takes effect with no
restart.

## 7. Grid and layout

### 7.1 Model

- The grid is uniform. The default is 16 columns × 4 rows. Each cell is 160×180 pixels at
  the native resolution.
- A widget instance has a frame `[x, y, w, h]` in cells. The origin is the top left cell.
- Each widget type declares a size rule: all sizes, a list of fixed sizes, or a minimum size.
- A layout has one or more pages. The app shows one page at a time. In version 1 the
  `page` action and the menu bar change the page. The swipe gesture arrives with touch.
- The gap between widgets is `8 × unit`. The grid draws the gap; a widget fills its frame.

### 7.2 File

Path: `~/.config/ledge/layout.json`. On the first start the
app writes a default layout with a clock, a now-playing widget, a Claude sessions widget
and two buttons.

```json
{
  "version": 1,
  "grid": { "columns": 16, "rows": 4 },
  "pages": [
    {
      "name": "Work",
      "widgets": [
        { "id": "clock",  "type": "core.clock",       "frame": [0, 0, 3, 2] },
        { "id": "music",  "type": "core.now-playing", "frame": [3, 0, 5, 2] },
        { "id": "claude", "type": "claude.sessions",  "frame": [8, 0, 4, 4] },
        { "id": "build",  "type": "core.button",      "frame": [12, 0, 1, 1],
          "config": { "icon": "hammer", "label": "Build",
                      "action": { "kind": "keystroke", "keys": "cmd+b" } } }
      ]
    }
  ]
}
```

### 7.3 Validation

The loader checks the file in two levels.

**File errors** reject the full file. The app keeps the last good layout, shows the error
in the menu bar item, and writes a log entry. File errors are: JSON that does not parse,
a `version` that the app does not know, a grid with a dimension below 1, no pages, and
two widgets with the same `id`.

**Widget errors** replace one widget with an error tile that shows the cause. The other
widgets load normally. Widget errors are: an unknown `type`, a frame outside the grid, a
size that the type does not support, a frame that overlaps an earlier widget on the same
page, and a `config` that does not decode.

On the first start with a bad file, the app shows an empty grid and the error.

### 7.4 Hot reload

`LayoutWatcher` watches the config folder, not the file, because most editors save with
an atomic rename. It waits 200 ms after the last event and then loads the file. On
The watcher loads the file only if
the inode, the size or a time stamp of `layout.json` changed, because `state.json` and the
socket are in the same folder. A layout file has at most 64 levels of nesting and is UTF-8
with no byte order mark. On
reload, an instance keeps its view state if its `id`, `type` and `config` did not change.
All other instances are made again. The current page stays selected if its name still exists.

## 8. Widget runtime

### 8.1 Registry

The registry holds type-erased descriptors. This form also fits a web or plugin widget later.

```swift
public struct WidgetDescriptor: Sendable {
    public let type: String                 // "core.clock"
    public let displayName: String
    public let sizeRule: SizeRule
    public let make: @MainActor (WidgetContext) throws -> AnyView
}

public enum SizeRule: Sendable {
    case any
    case fixed([GridSize])
    case atLeast(GridSize)                  // each dimension at or above the minimum
}

@MainActor
public struct WidgetContext {
    public let instanceID: String
    public let config: JSONValue            // raw config from layout.json; {} if absent
    public let size: GridSize
    public let metrics: GridMetrics
    public let state: StateReader           // observe(topic), observe(prefix:)
    public let actions: ActionDispatcher    // run(Action) from origin .layout
}
```

A built-in widget uses a typed helper on top of the descriptor:

```swift
public protocol BuiltInWidget {
    associatedtype Config: Decodable & Sendable
    associatedtype Body: View
    static var type: String { get }
    static var displayName: String { get }
    static var sizeRule: SizeRule { get }
    @MainActor static func body(config: Config, context: WidgetContext) -> Body
}
// registry.register(ClockWidget.self) decodes Config and wraps the body in AnyView.
```

All `Config` properties have defaults, so `"config"` can be absent. A `throw` from `make`
gives an error tile.

### 8.2 Lifecycle

- The app makes the views of the current page only. A page change removes the old views,
  and their subscriptions end.
- A widget holds no state that must persist. Persistent data is in the StateStore or in
  `layout.json`.

## 9. Core services

### 9.1 StateStore

A keyed store of JSON values with publish and subscribe.

```swift
public actor StateStore {
    public func publish(_ topic: Topic, _ value: JSONValue, ttl: Duration? = nil)
    public func delete(_ topic: Topic)
    public func get(_ topic: Topic) -> Entry?
    public func list(prefix: String?) -> [Entry]
    public func subscribe(_ pattern: TopicPattern) -> AsyncStream<Change>
}
// Entry: topic, value, updatedAt, expiresAt?
// Change: .set(Entry) | .removed(Topic)
```

- **Topic names.** Segments of `[a-z0-9_-]+` with dots between them, at most 128
  characters. Examples: `build.status`, `claude.session.3f9a…`.
- **Patterns.** An exact topic, or a prefix that ends with `.*`. A new subscriber first
  gets the current entries that match.
- **TTL.** An entry with a TTL expires at `updatedAt + ttl`. Expiry sends `.removed`. A
  new publish to the same topic replaces the value and the TTL.
- **Limits.** A value is at most 256 KB as JSON text. The store holds at most 1000
  topics. A value has at most 32 levels of arrays and objects. A TTL is at most
  315 360 000 s (10 years). A publish above a limit fails with an error.
- **Reserved namespace.** Only host services publish to `core.*`. The socket rejects it.
  The services publish `core.volume` and `core.edge-brightness`. The socket also refuses `publish` and `delete` under `weather.` and `timer.`, with `reserved_topic`, as under `claude.`. Scripts can still `get`, `list` and `subscribe` there.
- **Private topics.** `calendar.today` and the prefix `calendar.` are private. A private topic is in memory only and never goes into `state.json`. The socket refuses `get`, `subscribe`, `publish` and `delete` for it with `forbidden`. `list` and a wider `subscribe` pattern skip it.
- **Persistence.** The store writes all entries to `state.json` in the config folder, at
  most 1 s after a change. At start it loads the file and drops expired entries. A file
  that does not parse is renamed to `state.json.bad` and the store starts empty.
- **Clock.** The store takes an injected clock, so tests control TTL expiry.

### 9.2 ActionRunner

An action is a JSON object with a `kind`. Each kind has one executor behind a protocol, so
tests use fakes.

| Kind | Fields | Mechanism | Permission |
|---|---|---|---|
| `keystroke` | `keys`: `"cmd+shift+p"` | `CGEvent` key down and up, posted to the session event tap | Accessibility |
| `open-app` | `bundleId` or `path` | `NSWorkspace` | none |
| `open-url` | `url` (also `file://`) | `NSWorkspace` | none |
| `shortcut` | `name` | `/usr/bin/shortcuts run <name>` | none |
| `shell` | `command`, optional `cwd` | `/bin/zsh -lc <command>`, timeout 30 s, output to the log | none |
| `media` | `command`: `toggle`, `next`, `previous` | `NowPlayingService` | Automation |
| `page` | one of `name`, `index`, or `to` (`"next"` or `"previous"`) | Grid | none |
| `timer` | `id` (the widget id of a `core.timer`), `op`: `toggle` or `reset` | `TimerService` | none (origin `.layout` only) |
| `level` | `control`: `volume` or `edgeBrightness`; `op`: `set` (with `value` 0 to 1, optional `final`) or `toggle-mute` (`volume` only) | `VolumeService`, `EdgeBrightnessService` | none (origin `.layout` only) |
| `multi` | `actions`, optional `delayMs` between them | Runs them in sequence; stops at the first failure | per action |

- **Keys format.** Modifiers `cmd`, `shift`, `opt`, `ctrl`, `fn` plus one key: a
  character, `f1`–`f20`, or a name (`return`, `tab`, `space`, `escape`, `delete`, `up`,
  `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown`). The full key table is
  left to the builder.
- **Result.** `run` returns success or a typed error. A button shows a short failure
  flash and the log gets the cause.
- **Permission.** If Accessibility is not granted, the first `keystroke` action in a launch
  calls `AXIsProcessTrustedWithOptions` with the prompt option, and the action fails. While
  the permission is absent and the layout has a `keystroke` action, the menu bar item shows
  `Grant Accessibility Permission…`.
- Dropped from the draft: `applescript` and `open-file`. `shell` with `osascript` and
  `open-url` with `file://` do the same work **[call]**.

### 9.3 Origin rule

The draft let any local process run a `keystroke` action through the socket. That gives
the Accessibility permission of the app to all local processes.

Each action has an origin: `.layout` (a widget in `layout.json`) or `.socket`. The
`ActionRunner` accepts from `.socket` only the kinds `page` and `media`. The kinds `timer` and `level` are `.layout` only. All other kinds
fail with the error `forbidden`. A local process that wants to open an app or run a
command can do that without the dashboard.

The layout file is the trust boundary. A process that can write `layout.json` can already
run code as the user.

### 9.4 Local API

- **Socket.** A Unix domain socket at
  `~/.config/ledge/ledge.sock`, mode `0600`. The config folder
  has mode `0700`. No TCP port exists. The app does not follow a symlink at the config
  folder path. If the folder cannot be prepared, the app runs with state in memory only,
  with no `state.json` and no socket.
- **One instance.** At start the app tries to connect to the socket. If the connection
  succeeds, a second instance exits. If it fails, the app removes the stale file and binds.
- **Framing.** UTF-8 JSON, one object on each line, at most 1 MiB for each line. A line
  that is not UTF-8, or that has more than 32 levels of nesting, is `bad_request`. A reply
  that does not fit in one line becomes the error `too_large`; the client then uses a prefix.
- **Connections.** At most 64 at one time. The server closes a new connection above the limit.
- **Request.** `{"id": <number>, "op": <string>, …}`. `id` is optional; the reply repeats it.
- **Reply.** `{"id": 1, "ok": true, …}` or
  `{"id": 1, "ok": false, "error": {"code": "…", "message": "…"}}`.
- **Error codes.** `bad_request`, `unknown_op`, `invalid_topic`, `reserved_topic`,
  `too_large`, `forbidden`, `not_found`, `action_failed`.

| `op` | Fields | Reply |
|---|---|---|
| `ping` | — | `version` (protocol version, `1`) |
| `publish` | `topic`, `value`, optional `ttl` (seconds) | — |
| `delete` | `topic` | — |
| `get` | `topic` | `entry` or error `not_found` |
| `list` | optional `prefix` | `entries` |
| `subscribe` | `pattern` | `ok`, then one line for each change: `{"event":"set","entry":{…}}` or `{"event":"removed","topic":"…"}` |
| `action` | `action` | — |
| `reload` | — | — (loads `layout.json` now) |
| `claude-hook` | `event` (eight fields of the hook JSON), `at` (the time when `ledgectl` started, in seconds since 1970), `terminal`, `tmux` | — (see §10.5) |

### 9.5 `ledgectl`

```sh
ledgectl publish build.status '{"state":"running","label":"api tests"}' --ttl 600
ledgectl state get build.status
ledgectl state list [prefix]
ledgectl state delete build.status
ledgectl state watch 'claude.session.*'
ledgectl page Meetings
ledgectl media toggle
ledgectl reload
ledgectl claude-hook            # reads the hook JSON from stdin
```

- Exit codes: `0` success, `1` request error, `2` the app does not run.
- The socket path comes from the environment variable `LEDGE_SOCKET` if it is set.
- `ledgectl page next` and `ledgectl page previous` change to the adjacent page. Any other
  word is a page name.
- Dates in socket messages and in `state.json` are numbers: seconds since 1970.
- `publish` reads the value from stdin if the value argument is `-`.
- `claude-hook` always exits with `0`, prints nothing, and stops after 300 ms. A hook must
  never slow or break a Claude Code session.

## 10. Widgets in version 1

Sizes are `columns × rows`. All config fields are optional unless the text says otherwise.

### 10.1 `core.clock`

Sizes: 2×1, 3×2, 4×2. Config: `style` (`digital`), `hour24` (system default),
`showSeconds` (`false`), `showDate` (`true`), `timeZone` (system). It updates on the
minute, or on the second when `showSeconds` is on.

### 10.2 `core.button`

Sizes: 1×1, 2×1, 2×2. Config: `icon` (an SF Symbol name, or `app`), `iconApp`,
`iconFile`, `label`, `color`, `action` (necessary), `holdAction`, `stateTopic`.

The icon `app` shows the icon of the app of an `open-app` action. For another action it
shows the icon of the app that `iconApp` names with a bundle identifier. With no `icon`,
`iconFile` names an image file of at most 5 MiB, with an absolute path or a path that
starts with `~/`. These three values come only from the config: a state value must not
select an app or a file.

A grid cell is 160 by 180 units. A 1×1 or 2×2 button is drawn as a square in the middle
of its cells.

When `stateTopic` is set, the value of that topic overrides the look. The value is an
object with optional `icon`, `label`, `color` and `badge` fields. This gives a button
that shows live state, for example a mute button. A tap runs the action with the origin
`.layout`.

`holdAction` is an optional action with the same kinds and the same origin as `action`.
When a press reaches 0.5 s, a button with a `holdAction` runs it at once and gives a
short pulse; the release then runs nothing. A button with no `holdAction` runs `action`
only for a release before 0.5 s; a longer press runs nothing. The mouse and touch get
the same rule.

### 10.3 Generic topic widgets

These make tier 0 extension possible. Each has a necessary `topic` field in its config.

| Type | Sizes | Value shape | Shows |
|---|---|---|---|
| `core.text` | any | a string, or `{ "title"?, "text", "color"? }` | A title and text that fits the frame |
| `core.progress` | at least 2×1 | `{ "label"?, "value": 0…1, "state"? }` | A bar with a label; `state` is `running`, `ok` or `failed` |
| `core.status-list` | at least 3×2 | `{ "items": [ { "label", "state", "detail"? } ] }` | Rows with a state dot |
| `core.usage` | at least 2×2 | `{ "title"?, "windows": [ { "label", "used": 0…100, "resetsAt"?, "period"? } ], "stats"?, "series"? }` | For each window a percentage, a bar, the time to its reset and its pace; from 3 rows also a row of facts and a row of bars |

`core.usage` has at most 4 windows, 4 `stats` and 31 `series` values. Each text has at
most 24 characters. The pace compares the used part with the part of the window that is
over: the number is orange when the limit comes before the reset at the same rate, and
red from 90%. A window past its `resetsAt` shows 0%. A value older than 15 minutes shows
its age.

When the topic has no value, the widget shows its `placeholder` config text, dimmed.

### 10.4 `core.now-playing`

Sizes: 3×2, 4×2, 5×2, 6×2, 6×4. It shows an artwork square, a title and the previous,
play/pause and next controls. With no artwork, the square shows a note. It shows the
artist and a position bar only when the source gives them. The controls are plain
glyphs; a control that is off is dim by color.

`NowPlayingService` publishes `core.now-playing`:

```json
{ "source": "chrome", "title": "…" }
```

The optional fields are `playing`, `artist`, `album`, `artworkUrl`, `duration`, `position`
and `positionAt` (seconds since 1970). A value with `"permission": "ask"` tells the widget
that the permission is not decided yet (the widget says to tap play/pause), and
`"permission": "denied"` tells it that the user must allow it in System Settings.

- **Backend.** One backend in version 1: Google Chrome, for YouTube Music and YouTube tabs.
  It is one type behind a `NowPlayingBackend` protocol, so a different backend fits later.
  The owner uses neither Spotify nor Apple Music, so those backends are not built.
- **Text.** A fixed AppleScript, on a serial queue and never on the main thread, reads the
  title of the first `music.youtube.com` tab, else the first YouTube video tab, in windows
  of the mode `normal`. It reads a tab by its id and checks the address before and after it
  reads the title. Only the site word and that one title leave the script. For a YouTube
  video the text is the video title. For YouTube Music the text is the song name: the site
  gives the title `<song> | YouTube Music` while a song plays. In some states the title is
  only the site name, and the text is then `YouTube Music`.
- **Control.** The three commands go out as system media keys. A key goes out only when the
  last query, at most 15 s old, gave a title. Without this rule, a play key with no player
  makes macOS start the Music app.
- **Accessibility.** macOS drops a media key from an app without the Accessibility permission. The app checks the permission with no prompt before it sends a key, and the widget and the menu tell the user when it is absent.
- **Never start an app.** The backend sends a query only when Chrome is in operation.
- **Refresh.** A poll each 5 s. Each backend call has a time limit of 3 s.
- **Not given by this source.** The play state, the artist, the artwork, the position.
- **Nothing to show.** When no tab matches or Chrome is closed, the service deletes the
  topic and the widget shows an idle state. The service also deletes the topic at stop and
  at start.
- **Permission.** The poll never causes the macOS Automation prompt: it runs the script
  only when the permission is granted. The first play/pause command while the permission is
  not decided runs the script one time, and that shows the prompt.

### 10.5 `claude.sessions`

Sizes: 4×2, 4×4, 6×4. It shows one row for each session: the project folder name, the
state, and the time in that state. Rows are in this order: `needs-you`, `working`,
`done`, `idle`. A `needs-you` row has a strong highlight, and the widget header shows the
count. If more rows exist than fit, the last row shows "+N more".

**Data flow.** Each Claude Code hook runs `ledgectl claude-hook`. The CLI sends the hook
JSON (eight fields of it), one environment value and, in tmux, the tmux session name to the app. `ClaudeSessionMapper` in the app turns it into
a publish to one topic for each session: `claude.session.<session_id>`. One topic for each
session means that hooks from parallel sessions cannot overwrite each other.

```json
{ "sessionId": "…", "cwd": "/Users/…/project", "project": "project",
  "state": "needs-you", "since": <seconds since 1970>, "message": "…", "terminal": "com.mitchellh.ghostty",
  "tmux": "work" }
```

**State mapping.**

The mapper reads these fields of the hook JSON: `session_id`, `cwd`, `hook_event_name`,
`tool_name`, `notification_type`, `message`. The source is the Claude Code hooks
reference, read on 2026-12-10 through a summary tool. **[verify: read the page text
before the implementation of milestone 3]**

| `hook_event_name` | Condition | Result |
|---|---|---|
| `SessionStart` | — | state `idle` |
| `UserPromptSubmit` | — | state `working` |
| `PreToolUse` | `tool_name` is `AskUserQuestion` | state `needs-you` |
| `PreToolUse` | all other tools | state `working` |
| `PermissionRequest` | — | state `needs-you` |
| `Notification` | `notification_type` is `permission_prompt`, `elicitation_dialog`, `elicitation_url_dialog` or `agent_needs_input` | state `needs-you`, with `message` |
| `Notification` | all other types, also `idle_prompt` | no change |
| `PostToolUse`, `PostToolUseFailure`, `PermissionDenied` | the state is not `needs-you`, or the clear rule below is true | state `working` |
| `Stop` | — | state `done` |
| `SessionEnd` | — | delete the topic |
| all other events | — | no change |

- `needs-you` means that the session stopped in the middle of its work and waits for an
  answer. `done` means that the turn ended. `idle_prompt` does not change `done` to
  `needs-you` **[call]**; if it did, each finished session would get the highlight after
  a short time and the highlight would lose its value.
- **Order.** Hooks are asynchronous and each one starts its own `ledgectl` process, so
  events can arrive out of order. `ledgectl` puts its start time in `at`. The mapper keeps
  the `at` of the last event that it applied for each session and ignores an older event.
- **Clear rule.** Parallel tool calls and subagents share one `session_id`, and
  `PermissionRequest` has no `tool_use_id`. A `PostToolUse` from a different tool must
  not hide an open prompt. When the mapper sets `needs-you`, it stores the `tool_name`
  of the cause in the topic value as `pendingTool` (absent for a `Notification`). After
  that, only these events end `needs-you`: a `PostToolUse`, `PostToolUseFailure` or
  `PermissionDenied` with the same `tool_name` (or any of them if `pendingTool` is
  absent), `UserPromptSubmit`, `Stop`, and `SessionEnd`.
- The rule prefers a highlight that stays too long to a highlight that goes away too
  early **[call]**. Known limits: two parallel calls of the same tool, and a prompt that
  the user denies when the session then continues with different tools. In the second
  case the highlight stays until the next `Stop`. Milestone 3 records real sessions and
  adjusts the rule if these cases are frequent.
- `since` changes only when the state changes.
- An event for a session that has no topic makes the topic. This covers a session that
  started before the app.
- The printed settings block registers one command for these events: `SessionStart`,
  `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PermissionDenied`, `PostToolUse`,
  `PostToolUseFailure`, `Notification`, `Stop`, `SessionEnd`. Each entry sets
  `"async": true` **[verify]** and `"timeout": 5`.
- Model, cost and context usage come from the status line JSON, not from hooks. They are
  not in version 1.

Each event sets the TTL of the topic again to 6 h, so a session that ended without a
`SessionEnd` event goes away.

**Name.** `project` is the last path component of the first `cwd` that the session sends. A later `cwd` changes
`cwd` and not `project`, so a move into a worktree keeps the name. Before a `cwd` the name is `session`.
When the hook runs in tmux (`TMUX` and `TMUX_PANE` are set), `ledgectl` runs
`tmux display-message -p -t "$TMUX_PANE" '#S'` with a limit of 150 ms, inside the deadline of the hook, and sends the
result as `tmux`. A failure, a timeout, or a name that is not valid (1 to 64 printable characters) sends no name.
If `tmux` is not on `PATH`, `ledgectl` tries `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`. The newest name
wins. The row shows `[tmux] project`, or `project` with no tmux name.

**Terminal.** `ledgectl` sends, as `terminal`, the `__CFBundleIdentifier` environment value, which macOS
sets to the bundle identifier of the app that started the process tree **[verify]**. A
tap on a row activates that app. Focus on the exact tab or window is deferred.

**Setup.** The repository holds a Claude Code plugin, `ledge`, in `claude-plugin/`. Its
`hooks/hooks.json` runs `"$HOME/.local/bin/ledgectl" claude-hook` on the 13 events. The repository root
is a local marketplace for it. The user enables the plugin once. The app and `ledgectl` never edit
Claude Code settings **[call]**.

### 10.6 `core.web`

Sizes: at least 2×1. Config: `url` (necessary; `https://`, `http://` or `file://`),
`refreshSeconds` (5 to 86400), `zoom` (0.25 to 4). It shows the page in a `WKWebView` with
a data store that is not persistent by default. The page gets clicks and scroll. It gets keyboard input only in typing mode, on a tile with `keyboard: true`. The options `autoplay`, `keepData` and `keyboard`, the Open Web Tile window and the typing mode are in `web-tile-media.md`. A web tile stays loaded when its page does not show, so its media continues. No bridge
to the host exists in version 1, except the two typing messages. A page that fails shows an error tile with a retry control.

Page content is untrusted. The main frame can go only to `https` and `http`, and to `file`
inside the folder of a `file` config. New windows, downloads, JavaScript dialogs, upload
panels, media capture and the context menu are refused. Audio does not start without a
touch. After 120 s with no input on a host other than the configured host, the widget goes
back to the configured page.

### 10.7 `claude.pet`

Sizes: at least 2×1. No config. It reads the same `claude.session.<id>` topics as
`claude.sessions` and shows one pixel animal for all sessions. The most urgent state
wins: it jumps with an orange mark when a session needs you, runs while one works, sits
when none works and one is done, and sleeps in all other cases. The line below has counts
only and no text from a session. A tap goes to the terminal of the first session that
needs you, by the same rule as a row tap in §10.5. In the other states a tap does nothing.

### 10.8 `core.system-graph`

Sizes: at least 2×1. No config. It shows the CPU load and the memory in use of this Mac
as two lines over the last 60 s, one sample in a second. It reads the counters of the
kernel in the app process. It starts no process, needs no permission and publishes no
topic. The memory value is app memory, wired memory and compressed memory, as a part of
the physical memory.

### 10.9 Look

All tiles take their look from `WidgetTheme`: the tile color, a continuous corner shape
with a radius of 28 units, a padding of 20 units, three text levels and six fixed state
colors. No widget uses the accent color of the system. A grid cell with no widget shows a
faint square in the shape of a 1×1 button, which takes no touch.

### 10.11 `core.slider`

- **`core.slider`.** Size 1×2 or 2×1 and larger. It is a pill with a fill. Config: `control` (`volume` or `edgeBrightness`, necessary), `label` and `muteTap`. A drag sets the level through the `level` action (§9.2). A tap on the speaker icon of a `volume` slider with `muteTap` mutes. A drag that starts on the icon also moves the level. A tile taller than wide is vertical. The topics are `core.volume` and `core.edge-brightness` (§9.1). Edge brightness uses DDC/CI VCP 0x10 only for the Edge. The details are in `m6-touch-polish-sliders.md`.

### 10.10 `core.weather`, `core.calendar` and `core.timer`

Milestone 5 adds three tiles. A service in `LedgeServices` makes the data of each tile and publishes it to a topic. The tile follows the topic. The full design is in `m5-day-at-a-glance.md`.

- **`core.weather`.** Any size. It shows the weather of one city from Open-Meteo, with no account. Config: `city`, `country`, `units`. Topic: `weather.<city key>`. The rain chance is the largest chance for the rest of today.
- **`core.calendar`.** At least 2×2. It shows the events from now to midnight from macOS Calendar. Config: `calendars`. Topic: `calendar.today`, which is private (§9.1).
- **`core.timer`.** Any size. It counts down a fixed time. A tap starts, pauses and continues it. A hold resets it. The state is the topic `timer.<widget id>`, so a timer continues over a page change and a restart. At the end the tile pulses and macOS shows one notification. The `timer` action (§9.2) sends the tap and the hold.

## 11. Touch

### 11.1 Version 1

`TouchService` is the one interface for input from the Edge. Its implementation is
`HIDTouchInput`, which seizes the touch device with the Input Monitoring permission.
Without the permission macOS treats a touch as an absolute pointer and maps the full Edge
to the full main display, so the app asks for it. The design of milestone 4 is
`m4-touch.md`.

Gestures: tap, hold (§10.2), a horizontal swipe anywhere on the page for the next or the
previous page, and a vertical drag that scrolls the view under the finger. After a lift, the scroll goes on with momentum. A drag on a slider tile sets its level. With **Touch Other Apps** on, a tap and a scroll reach an app on a Space without the panel, and when the dashboard is off. With **Dashboard** off, a touch drops or goes to the app under the finger.
The device gives one point only. A touch does nothing while the screen is locked, the
screen saver shows or the session is not active; the first touch on sleeping displays
only wakes them. While **Unlock Edge** is on and the Edge shows a Space without the panel,
a touch does nothing (`edge-unlock.md`). Private mode never opens the touch device.

### 11.2 Spike on the day the hardware arrives

The spike is throwaway code. It answers these questions in order, and each answer goes
into the decision log:

0. With no app code, where does a touch on the Edge move the system cursor?
1. Does the Edge show as a HID digitizer (usage page `0x0D`), and what is its report format?
2. Can `IOHIDManager` seize it with only the Input Monitoring permission, without root?
3. Does the system cursor stop when the device is seized?
4. Does a synthetic mouse `NSEvent` through `NSWindow.sendEvent` fire a SwiftUI `Button`
   in a panel that is not key?
5. Does the same event operate a `WKWebView`?
6. What are the display name, vendor ID and product ID? Does macOS offer a HiDPI mode?
7. Does iCUE for macOS change the behaviour of the display or the digitizer?

If the answer to question 2 or 3 is no, the fallback is `PointerInput` plus a cursor
restore: the app saves the cursor position before a tap on the Edge and puts it back
after. Milestone 4 gets its own design after the spike.

## 12. Errors and logs

- The app uses `os.Logger` with the subsystem `io.github.alanjose10.Ledge` and one category
  for each area: `layout`, `state`, `socket`, `action`, `media`, `claude`, `display`,
  `touch`, `weather`, `calendar`, `timer`, `volume`, `brightness`. The `touch` category never has coordinates above the debug level.
- Logs never contain state values, keystroke content or command output above the debug
  level, because these can hold private data. They contain topics, action kinds and causes. The new categories never hold an event title, a calendar name or the city above the debug level.
- No input from a file, the socket or a web page can stop the app. Each such fault
  becomes an error tile, an error reply or a log entry.
- A fault in one widget does not affect the other widgets.

## 13. Tests

- **`LedgeCore` unit tests.** Layout decode and each validation rule. StateStore publish,
  subscribe, patterns, limits, TTL with the injected clock, and persistence. Protocol
  codec. Action decode. Keys parser.
- **`LedgeServices` unit tests.** The origin rule. `multi` sequence and stop at failure,
  with fake executors. `ClaudeSessionMapper` with one recorded payload for each hook event.
  The now-playing source selection with fake backends. The weather parsers and the city key, the calendar filter, `TimerState` with an injected clock, and the `timer` action.
- **Milestone 6 tests.** Momentum velocity and curve, the slider drag and dead zone, the `level` decode and origin rule, the `otherApp` and `dashboardOn` rules of `TouchGate`, and the scroll event values.
- **Integration tests.** A `SocketServer` on a temporary path with the real `ledgectl`
  binary: publish then get, a private topic, subscribe then publish, a forbidden action, a line above the
  limit, and `claude-hook` with no server (exit `0` in less than 500 ms).
- **Manual checklist** for the panel, kept in the README. It covers: all Spaces, Mission
  Control, Cmd-Tab, a full-screen app on a different display, sleep and wake, unplug and
  replug, the menu bar on the target display, and focus after a button tap.

Real keystroke posting, real AppleScript and real display changes have no automatic tests.

## 14. Milestones

Each milestone ends with a usable app.

| # | Name | Content | Done when |
|---|---|---|---|
| 1 | Sticky grid | Package and `make app`. Panel, simulator, `DisplayManager`, menu bar item. Layout model, validation, hot reload. Registry, `core.clock`, `core.button` with the `open-app`, `open-url` and `page` actions. | The manual panel checklist passes on a second display. An edit to `layout.json` shows in less than 1 s. |
| 2 | State and actions | `StateStore`, `SocketServer`, `ledgectl`. All action kinds and the origin rule. Generic topic widgets and the button `stateTopic`. | `ledgectl publish` changes a widget. A keystroke button operates the frontmost app. |
| 3 | Claude Code, music, web | `claude-hook`, `ClaudeSessionMapper`, `claude.sessions`. `NowPlayingService` with the Chrome backend, `core.now-playing`. `core.web`. Start at login. | The owner uses the dashboard for a full work day. |
| 4 | Touch | The spike of §11.2, then direct HID input (`m4-touch.md`): seize, gestures, injection into the panel, the gate for the locked screen, `holdAction`. | Done 2026-12-11: each hardware check passes. |
| 5 | Day at a glance | Weather, calendar and timer tiles (`m5-day-at-a-glance.md`). Built 2026-12-11; the deviations are in `../plans/m5-deviations.md`. | The three tiles run for a full work day on the Edge. Owner hardware checks pending. |
| 6 | Touch polish and sliders | Momentum after a touch scroll. `core.slider` for the system volume and the Edge brightness (DDC/CI). Experimental touch for other apps on a Space without the panel (`m6-touch-polish-sliders.md`). | The manual checks pass on the Edge, and the owner uses the sliders and momentum for a full work day. Built 2026-12-12; the deviations are in `../plans/m6-deviations.md`. The owner checks on the Edge pass, except the full work day and part of the README checklist. |

### 14.1 Later improvements

The owner decides the order before each milestone.

Widgets and actions:

- **WeatherKit:** a source for the weather tile, when a paid developer account exists.
- **Calendar call links:** one tap to join the call link of the next meeting. The
  calendar tile itself is milestone 5 (`m5-day-at-a-glance.md`).
- **Call controls:** mute the microphone and turn the camera on or off. The tile shows the
  real state.
- **GitHub:** open pull requests, reviews that wait for the owner, and CI results.
- **To-dos:** a list from a to-do app that the owner ticks off with a tap. Todoist first.
- **Now playing from any app:** artist, artwork and play state (MediaRemote or a
  different source), not only the Chrome tabs.
- **Device batteries:** AirPods, keyboard, mouse and trackpad. Low priority.

Platform:

- **Web widget bridge and plugins:** web tiles that read and publish state, and tiles from
  add-ons.
- **Context profiles:** the layout changes with the context, for example work and
  personal, or the frontmost app.
- **Portrait orientation:** the Edge mounted vertically.

Touch and display:

- **Edge brightness by time of day:** the Edge dims in the evening and goes dark when the
  main display sleeps. It can use the DDC/CI path of milestone 6.
- **Edge screen off:** turn the screen of the Edge off with the DDC/CI power command (VCP
  0xD6). It needs the same power-command spike as the item above. Risk: the Edge can leave
  the display list while its screen is off, and macOS then moves the windows and the Spaces.
- **Sideways scroll in web tiles:** a sideways drag on a web tile scrolls its content, for
  example a carousel. Today a sideways swipe always changes the page. Parked on 2026-12-12.
- **Interactive page slide (page slide M2):** the pages follow the finger, the mouse or the
  trackpad during a swipe. At the release, the page goes on or springs back. It uses the
  offsets of the page slide M1 (`page-slide.md`). Open: a rubber-band stop or a wrap at the
  ends, and the release limits that replace the 120 pt rule. Deferred on 2026-12-14.

Distribution (a free and a paid version; the split and its feature gate are decided at
that time):

- A product name (§16).
- Notarization.
- A licence and payment check.
- Automatic updates.
- A first-start guide for the Input Monitoring and Accessibility permissions.
- A good default layout.
- Setups that differ from the owner's: other displays, iCUE, no Claude Code.
- The Mac App Store stays out: its sandbox does not allow the touch seize or keystroke
  actions.

Not planned:

- **Edit mode:** `layout.json` stays the one way to edit the layout.
- **Widgets of other apps (WidgetKit):** macOS has no public way for an app to show them.

A handoff document goes under `handoffs/ledge/` at the top level of this branch, as `AGENTS.md` says. Handoffs from before that rule are in `handoffs/`.

## 15. Left to the builder

- The visual design of each widget: fonts, colors, spacing. The base is a dark theme
  with high contrast, because the Edge sits below the main display.
- Internal type names and file layout inside each target.
- The full key name table for `keystroke`.
- The exact AppleScript for each music backend, and Apple Music artwork.
- The debounce and file watch mechanism (FSEvents or a dispatch source).
- The argument parser for `ledgectl`.

## 16. Open questions

- The effect of iCUE (§11.2, question 7). iCUE is not installed on the owner's Mac.

## 17. Decision log

- 2026-12-13: The app has the name Ledge. The package and the targets are `Ledge*`, the CLI is `ledgectl`, the variables are `LEDGE_*`, the bundle identifier is `io.github.alanjose10.Ledge`, and the config folder is `~/.config/ledge`. Names of the hardware keep "Edge". The specs and the pending handoff use the new names; the plans and the archive keep the old names.
- 2026-12-12: "Edge screen off" (DDC/CI VCP 0xD6) goes to §14.1, next to Edge brightness by time of day. It is not in milestone 6, because the Edge can leave the display list while its screen is off. Milestone 6 gets the "Dashboard On/Off" menu item.
- 2026-12-12: Milestone 6 is "Touch polish and sliders" (`m6-touch-polish-sliders.md`): momentum scroll, `core.slider` for volume and Edge brightness, and experimental touch for other apps. These three items leave §14.1. Edge brightness by time of day stays there.
- 2026-12-11: The web tile can play music (`web-tile-media.md`). It has the options `autoplay`, `keepData` and `keyboard`, and it stays loaded across page changes (§10.6). The keyboard-focus anti-goal (§2, §6.1) has one exception: typing mode in a `keyboard: true` web tile. The deviations are in `plans/web-tile-media-deviations.md`.

- 2026-12-11: Milestone 5 is built. §2, §5, §5.1, §5.2, §6.5, §9.1 to §9.3, §10.10, §12, §13 and §14 now show the weather, calendar and timer tiles. The weather and timer items leave §14.1. The deviations are in `../plans/m5-deviations.md`.
- 2026-12-11: Milestone 5 is "Day at a glance": built-in weather, calendar and timer tiles (`m5-day-at-a-glance.md`). Shortcuts leaves §14.1, because the `shortcut` action exists already (§9.2).
- 2026-12-11: The owner set the list of later improvements (§14.1). Edit mode is dropped; the config file stays the one way to edit. Distribution with a free and a paid version is a later goal; the split waits until then.
- 2026-12-11: The simulator opens at start only when there is no target display. With the Edge connected it was noise; it stays for an unplugged Edge and for private mode.
- 2026-12-11: Milestone 4 as built (`m4-touch.md`, `plans/m4-deviations.md`). Touch scroll goes straight to the view under the finger, because a scroll event made from a `CGEvent` has no window and AppKit sends it to the window under the real cursor. A hold on a button with no `holdAction` runs nothing. Momentum scroll is a later improvement.

- 2026-12-11: Answers of the touch spike (§11.2), on macOS 27 with an Apple M4 and the Edge connected by USB-C.
  - Q0: macOS treats a touch as an absolute pointer and maps the full Edge to the full main display. A touch at 52.6 % and 36.6 % of the Edge puts the cursor at the same fractions of the main display.
  - Q1: The touch controller is a separate USB device, `TouchScreen` by `wch.cn`, vendor ID `0x27C0`, product ID `0x0859`. It has three HID interfaces. A digitizer (usage page `0x0D`, usage `0x04`, report `0x0D`, 54 bytes, 10 contact slots) never sends a report. An absolute mouse (usage page `0x01`, usage `0x02`, report `0x07`, 7 bytes: buttons, X 16 bits, Y 16 bits, wheel) sends all touch input. A vendor interface (usage page `0xFF0A`) is not used. X is 0 to 16383 from left to right, Y is 0 to 9599 from top to bottom. The mouse interface sends one report each 8 ms while a finger touches. A second finger gives no second point and no wheel value, so the input is one point only.
  - The Device Mode feature (report `0x21`) has no effect. With mode 2 the digitizer stays silent and the mouse interface still sends.
  - Q2: Yes. `IOHIDManagerOpen` with `kIOHIDOptionsTypeSeizeDevice` succeeds with the Input Monitoring permission only, without root.
  - Q3: Yes. While the device is seized, the cursor does not move and the app still gets each report. The system releases the seize when the process stops.
  - Q4: Yes. A synthetic `leftMouseDown` and `leftMouseUp` from `NSEvent.mouseEvent` sent through `NSPanel.sendEvent` fires a SwiftUI `Button` in a non-activating panel that is not key. The panel does not become key and the app does not become active.
  - Q5: Yes. The same events give `pointerdown` and `click` in a `WKWebView`.
  - Q6: The display name is `XENEON EDGE`, display vendor `0x0E58`, model `0xED00`. The default mode is 2560×720 points at scale 1, 60 Hz. A HiDPI mode of 1280×360 points on 2560×720 pixels exists. The Edge also has a Corsair control device, `XENEON EDGE` by `CORSAIR`, vendor ID `0x1B1C`, product ID `0x1D0D`, usage page `0xFF1B`, which the app does not use.
  - Q7: Not answered. iCUE is not installed. The display and the touch work fully without it.
  - Result: milestone 4 seizes the touch device and sends synthetic mouse events to the panel. The cursor restore fallback is not necessary.

- 2026-12-10: The Claude Code hooks move into a plugin in the repository (§10.5). `ledgectl claude-hook --print-settings` is removed. The owner's `~/.claude/settings.json` is a symlink, and it became a file. `ledgectl` never wrote it, so the likely cause is the tool that did the hand merge. With the plugin, nobody merges hooks into a settings file.
- 2026-12-10: New widgets `core.usage`, `claude.pet` and `core.system-graph` (§10.3, §10.7, §10.8). The usage tile gets its value from a feed script outside the app. The app itself reads no token and no session log. `examples/claude-account-usage.py` is the feed of the owner: it reads the Claude Code sign-in token from the keychain, calls the account usage endpoint, which has no documentation, and counts the tokens of the day in the session logs. The owner approved this on 2026-12-10. `examples/claude-usage.sh` is the feed with no token, from the status line data, which has the weekly window only.
- 2026-12-10: `core.button` has `iconApp` and `iconFile`, and a 1×1 or 2×2 button is a square (§10.2). `core.now-playing` has the sizes 3×2 and 6×2 and a new look (§10.4). An empty grid cell shows a faint square (§10.9).
- 2026-12-10: The snapshot test draws each page into a PNG file with sample state, with no panel and no web page. The README picture comes from it.
- 2026-12-10: The widgets have one dark theme in the style of iOS. `WidgetTheme` holds the tile color, the continuous corner shape, the padding, three text levels and six fixed state colors. No widget uses the accent color of the system. A test draws the pages into PNG files when `LEDGE_SNAPSHOT_DIR` is set.
- 2026-12-10: The media keys need the Accessibility permission. A test on the real system showed that macOS drops the keys without it. The app checks the permission before a key and reports the failure. A stable signature identity keeps the permission over a build.
- 2026-12-10: Milestone 3 as built. `at` in `claude-hook` is seconds since 1970, the wire field is `event`, and `ledgectl` sends eight fields of a hook payload and one environment value (`terminal`). `ledgectl claude-hook` has a deadline of 400 ms. The socket refuses `publish` under `claude.`, and `delete` there except for a `claude.session.<id>` topic. An instance lock (`flock`) comes before the socket probe. A `SessionStart` with the source `compact` changes no state. A tap on a session row activates its terminal only if that app is in operation. `core.web` keeps no site data, has no context menu, and goes back to the configured page after 120 s on a different host. Details: `plans/m3-deviations.md`.
- 2026-12-10: A private config folder. `LEDGE_HOME` gives the app and `ledgectl` a separate folder, so an isolated instance can run for an automated check. In this mode the app makes no panel, no menu bar item and no window, asks for no permission, refuses each action that acts on the session, and loads no web page. A value that names the default folder is an error. The variable comes from the environment of the process that starts the app, which is as trusted as the layout file; the socket cannot set it.
- 2026-12-10: `ledgectl layout problems` and the socket op `layout-problems` report the widget problems of the loaded layout, with widget ids and fixed codes only.
- 2026-12-10: Quality-of-life changes after the first real use: `"icon": "app"` on a button shows the icon of the app from the config action (never from state); the sessions widget puts `needs-you` first and has larger rows in the tall sizes; the now-playing widget permits 6 × 2; a new default layout with no command, no web widget and only apps of macOS.
- 2026-12-10: Correction of the line below. YouTube Music does give the song in its tab title, as `<song> | YouTube Music`, while a song plays. The widget shows the song name. The first test met a state in which the title was only the site name.
- 2026-12-10: For a YouTube Music tab the now-playing widget shows the text `YouTube Music`. A test on the real Chrome showed that this site puts no song name in its tab title. The other methods (JavaScript in the tab, the private system Now Playing data) are not used in version 1.
- 2026-12-10: Milestone 3 builds one music backend, for YouTube Music and YouTube tabs in Google Chrome (tab title through a fixed AppleScript, control through system media keys). The Spotify and Apple Music backends of §10.4 are not built: the owner uses neither. No play state, artwork, artist or position for this source.
- 2026-12-10: Version 1 is for one user. Plugins, edit mode, calendar and notarization are deferred.
- 2026-12-10: Approach A (native widgets plus one web widget type), picked by the owner.
- 2026-12-10: The hardware is not available. Touch moves to milestone 4, with a spike on arrival.
- 2026-12-10: The socket accepts only the `page` and `media` actions (origin rule).
- 2026-12-10: One StateStore topic for each Claude Code session, in place of one shared topic.
- 2026-12-10: The widget registry is type-erased from the start.
- 2026-12-10: The `applescript` and `open-file` action kinds are removed.
- 2026-12-10: After the builder check: the panel never becomes key; the canvas is always
  32:9; `SizeRule` replaces the size list; hook events carry a time and `needs-you` has a
  clear rule.
- 2026-12-10: After the plan review: the `page` action has the fields `name`, `index` or `to`;
  `Show Simulator` is on by default; the default layout of each milestone has only the
  widget types of that milestone, and the app never writes it over an existing file.
- 2026-12-10: During milestone 1: the panel never goes on the main display, also not for a
  saved selection; `LedgeCore` can import CoreGraphics; the file watch also reacts to
  attribute changes, so a save that truncates the file is seen.
- 2026-12-10: For milestone 2: the `media` action waits for milestone 3; the simulator is a
  panel that does not activate the app; a menu item replaces the warning mark on a
  keystroke button; `LEDGE_SOCKET` sets the socket path; dates on the wire are seconds
  since 1970.
- 2026-12-10: After the milestone 2 review: limits for nesting depth (32; 64 for the layout
  file), TTL (10 years), reply size (1 MiB) and connections (64); JSON input must be UTF-8;
  the config folder path must not be a symlink; a folder event reloads the layout only
  when `layout.json` changed.
- 2026-12-11: Stable session names. The row name is the folder of the first `cwd`, and `ledgectl` sends the tmux session name (`tmux` field, from `tmux display-message` for `TMUX_PANE`, 150 ms limit, no name on any failure). The row shows `[tmux] project`. `ledgectl` now sends eight fields of a hook payload, one environment value (`__CFBundleIdentifier`) and the tmux name.
- 2026-12-11: Unlock Edge (`edge-unlock.md`). A menu check item, off by default, puts the
  panel on one Space of the Edge, so the owner can show a normal app there. A touch on a
  Space without the panel does nothing. The owner rejected a native full-screen window,
  because it needs the app to be active.
- 2026-12-12: Milestone 6 is built. §6.5, §9.1 to §9.3, §10.11, §11.1, §12, §13 and §14 now show the sliders, momentum, **Touch Other Apps** and **Dashboard**. The deviations are in `../plans/m6-deviations.md`.
- 2026-12-14: The page slide M1 is built (`page-slide.md`, PR #14). The owner deferred M2, the interactive slide, to §14.1.
- 2026-12-26: Three stale statements are corrected (issue #35). The product name is no longer an open question in §16, because the decision of 2026-12-13 gave the app the name Ledge. The item "Long mouse click" leaves §14.1: `PressTracker` uses a `DragGesture`, which a mouse press also drives, so a mouse hold follows the touch hold rule of `m4-touch.md`. §14 now names `handoffs/ledge/` as the place for handoffs.
