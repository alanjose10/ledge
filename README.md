# Edge Dashboard

Edge Dashboard is a macOS app for the Corsair Xeneon Edge, a 2560×720 touch strip.
It shows a grid of widgets and shortcut buttons in a panel that covers the full display.
The panel stays on all Spaces and never takes the focus from the active app.

## Build and run

You need macOS 15 or later and a Swift 6 toolchain.

```sh
make test     # run the unit tests
make app      # build and sign build/EdgeDashboard.app
make run      # stop the app, build it, then open it
make stop     # stop the app
make install  # put a link to edgectl in ~/.local/bin
make clean    # remove the build output
```

`make run` stops a running instance first. Otherwise `open` only brings the old instance to the front.
Use `make stop` to stop the app.
`make stop` sends `SIGTERM`. The app then saves the state and removes the socket file, as for **Quit**.
Only one instance runs at a time. A second start finds the socket of the first instance and quits.

The app has no Dock icon. Use the menu bar item to control it.

The panel needs a second display: the Edge or any other display. The app never puts the panel on the main display.
On a Mac with one display, the simulator window is the surface. It shows the same grid at half size.
The simulator is a panel at the normal window level. A tap in it does not activate the app,
so the app in front keeps the focus, as with the panel.

`make app` signs the app with an ad-hoc signature.
To use a different identity, set `CODESIGN_IDENTITY`. See [Signature and Accessibility permission](#signature-and-accessibility-permission).

## The layout file

The layout is in `~/Library/Application Support/EdgeDashboard/layout.json`.
On the first start, the app makes the folder and writes a default layout.
The app loads the file again each time you save it.

The grid has columns and rows. Each widget has a frame `[x, y, w, h]` in cells; the origin is the top left cell.
Each widget type supports only some sizes:

| Type | Sizes (columns × rows) | Config |
|---|---|---|
| `core.clock` | 2×1, 3×2, 4×2 | `hour24`, `showSeconds`, `showDate`, `timeZone` |
| `core.button` | 1×1, 2×1, 2×2 | `icon` (an SF Symbol name), `label`, `color`, `action` (necessary), `stateTopic` |
| `core.text` | any | `topic` (necessary), `placeholder` |
| `core.progress` | 2×1 or larger | `topic` (necessary), `placeholder` |
| `core.status-list` | 3×2 or larger | `topic` (necessary), `placeholder` |

The button actions are in [Actions](#actions). The topic widgets are in [Topic widgets](#topic-widgets).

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

## edgectl

`edgectl` is a command line client for the app. It is in `build/EdgeDashboard.app/Contents/MacOS/edgectl`.
Run `make app`, then `make install`. This puts a link to it in `~/.local/bin`.
Make sure that `~/.local/bin` is in your `PATH`.

```sh
edgectl ping                                         # prints ok when the app runs
edgectl publish build.status '{"text":"green"}'      # sets the value of a topic
edgectl publish build.status '{"text":"busy"}' --ttl 60  # the value expires after 60 s
echo '"from stdin"' | edgectl publish note.text -    # reads the value from stdin
edgectl state get build.status                       # prints the value as JSON
edgectl state list build                             # prints each topic that starts with "build"
edgectl state delete build.status                    # removes the topic
edgectl state watch 'build.*'                        # prints each change until you stop it
edgectl page Work                                    # shows the page "Work"
edgectl page next                                    # shows the next page (or "previous")
edgectl reload                                       # loads layout.json again
edgectl help                                         # prints the usage
```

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
| `1` | The command failed. `edgectl` prints the error code and a message, for example `edgectl: not_found: topic not found`. |
| `2` | The app does not run. |

Set `EDGE_SOCKET` to use a different socket path.

## State

The app keeps a store of topics. Each topic has a JSON value. Widgets show the values of topics.

- A topic name has segments of `a-z`, `0-9`, `_` and `-`, with a dot between them, for example `build.status`.
- A topic name has at most 128 characters.
- A value is at most 262,144 bytes as JSON text.
- A value has at most 32 levels of arrays and objects. A request also has at most 32 levels, and its outer object is one of them. Thus a value from `edgectl` has at most 31 levels.
- The store holds at most 1000 topics.
- A value with a TTL (`--ttl <seconds>`) expires after that time. A new publish replaces the value and the TTL.
- A TTL is at most 315,360,000 s (10 years). If `state.json` has an expiry that is later, the app changes it to 10 years from the start.
- The `core.` and `claude.` namespaces are reserved for the app. `edgectl` cannot write or delete a topic in them. It gets the error `reserved_topic`. Only `edgectl claude-hook` changes a `claude.` topic.
- The app saves the store in `state.json` in the config folder. The file has mode `0600`. The app writes it at most 1 s after a change, and when it quits.
- At start, the app loads `state.json` and drops the expired values. If the file is not valid, the app renames it to `state.json.bad` and starts with an empty store. A file with more than 34 levels (the list, the entry and 32 levels of value) is not valid.

## Topic widgets

Each topic widget shows the value of its `topic`. When the topic has no value, the widget shows the `placeholder` text, dimmed.

`core.text` shows a string, or an object with `text` and optional `title` and `color`:

```json
{ "id": "build", "type": "core.text", "frame": [0, 2, 3, 2],
  "config": { "topic": "build.status", "placeholder": "No build" } }
```

```sh
edgectl publish build.status '{"title":"Build","text":"green","color":"#34C759"}'
edgectl publish build.status '"green"'
```

`core.progress` shows a bar. `value` is from 0 to 1. `state` is `running`, `ok` or `failed`:

```json
{ "id": "tests", "type": "core.progress", "frame": [3, 2, 4, 1],
  "config": { "topic": "tests.progress", "placeholder": "No test run" } }
```

```sh
edgectl publish tests.progress '{"label":"api tests","value":0.4,"state":"running"}'
```

`core.status-list` shows one row for each item. `state` is `ok`, `warn`, `error`, `running` or `idle`:

```json
{ "id": "services", "type": "core.status-list", "frame": [7, 2, 4, 2],
  "config": { "topic": "services.status", "placeholder": "No services" } }
```

```sh
edgectl publish services.status '{"items":[{"label":"api","state":"ok"},{"label":"db","state":"warn","detail":"slow"}]}'
```

A `core.button` with a `stateTopic` changes its look from the value of that topic.
The value is an object with optional `icon`, `label`, `color` and `badge` fields:

```json
{ "id": "mute", "type": "core.button", "frame": [11, 2, 1, 1],
  "config": { "icon": "mic", "label": "Mic", "stateTopic": "mic.state",
              "action": { "kind": "shortcut", "name": "Toggle Mic" } } }
```

```sh
edgectl publish mic.state '{"icon":"mic.slash","label":"Muted","color":"#FF3B30"}'
edgectl publish mic.state '{"badge":3}'
```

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
| `multi` | `{"kind": "multi", "actions": [{"kind": "open-app", "bundleId": "com.apple.Terminal"}, {"kind": "keystroke", "keys": "cmd+t"}], "delayMs": 300}` | Runs the actions in sequence, with `delayMs` (0 to 10000) between them. It stops at the first failure. |

The modifiers of `keys` are `cmd`, `shift`, `opt`, `ctrl` and `fn`. The key is one character, `f1` to `f20`,
or one of `return`, `tab`, `space`, `escape`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown` and `plus`.

When an action fails, the button flashes red. The log gets the cause.

## Security

- The app has no network port. `edgectl` talks to the app through a Unix socket, `edge.sock`, in the config folder.
- The socket has mode `0600`, and the config folder has mode `0700`. Only your user can connect.
- If the config folder is a symlink or is not a folder, the app does not use it. The app then runs with no socket and no `state.json`, and the menu bar item shows the error.
- The socket accepts at most 64 connections at the same time. The app closes a new connection above that number at once.
- The socket can run only the `page` action. It refuses all other kinds with the error `forbidden`.
- `shell` and `keystroke` actions come only from `layout.json`. A process that can write `layout.json` can already run code as your user.
- The `core.` and `claude.` namespaces are reserved for the app. The socket cannot publish to them or delete from them. Only the `claude-hook` operation changes a `claude.` topic.

## Signature and Accessibility permission

A `keystroke` action needs the Accessibility permission. macOS binds this permission to the signature of the app.
An ad-hoc signature changes at each build, so the app loses the permission after each `make app`.
To keep the permission, sign the app with a stable identity.

Make a self-signed code signing certificate one time:

1. Open Keychain Access.
2. Select **Keychain Access > Certificate Assistant > Create a Certificate…**.
3. Type a name, for example `Edge Dashboard Signing`.
4. Set **Identity Type** to **Self Signed Root**.
5. Set **Certificate Type** to **Code Signing**.
6. Click **Create**.

Build the app with that identity:

```sh
CODESIGN_IDENTITY="Edge Dashboard Signing" make app
```

Grant the permission:

1. Start the app with `open build/EdgeDashboard.app`.
2. Tap a `keystroke` button, or select **Grant Accessibility Permission…** in the menu bar item.
3. In **System Settings > Privacy & Security > Accessibility**, turn on **EdgeDashboard**.
4. If EdgeDashboard is not in the list, click **+** and select `build/EdgeDashboard.app`.

If you build with a different identity, macOS asks for the permission again.

## The menu bar item

The menu bar item shows a grid symbol. It shows a warning symbol when the layout file has an error.
The menu has these items:

- The layout error, if one exists.
- **Socket not available**, if the socket did not start. `edgectl` then cannot connect.
- **Grant Accessibility Permission…** opens the Accessibility settings. It shows only when the layout has a `keystroke` action and the app does not have the permission.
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
