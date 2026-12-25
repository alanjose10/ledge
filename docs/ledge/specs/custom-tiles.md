# Ledge: Custom Tiles — Design

Status: not planned. The owner decided on 2026-12-25 to keep the architecture as it is. This draft stays as a record.
A builder check and a security review of the draft are in it. §5.9 has the security model.

Terms: a **tile** is one item on the grid. The code calls it a widget. A **custom tile** is a tile that a user adds
with a folder and a script. A **view** is the JSON text that a script prints. A **node** is one element of a view.

## 1. Intent

The owner wants to publish Ledge as a base that other persons extend with their own tiles.
The target person installs Ledge with Homebrew. That person has no Swift toolchain and no signing identity.
That person asks an AI to write the tile. Thus the contract must be small, and a tool must be able to check it.

## 2. Goals, non-goals, anti-goals

### Goals

- A person adds a tile with no change to the app: a folder, a script, and an entry in `layout.json`.
- A custom tile has the look of a built-in tile. The app draws it with `WidgetTheme`.
- An AI can write a correct tile from one guide and two commands, with no access to the source.
- A custom tile can react to a tap.
- A script that fails, hangs or prints bad data never harms the dashboard.

### Non-goals

- No Swift library product and no loadable bundle. See §4.
- No HTML tile with a bridge. `core.web` stays as it is.
- No rename of `Widget` to `Tile` in the code, and no rename of the `widgets` key in `layout.json`.
  Each is a separate change.
- No tile store, no download command, no update of tiles by the app.
- No long press, drag or scroll in a custom tile.
- No text input in a custom tile.
- No images from a file or from the network. Icons are SF Symbols only.
- No command that makes a tile folder from a template. The guide has examples to copy.

### Anti-goals

- A custom tile never takes keyboard focus.
- Script output never becomes a command. See §5.6.
- A script never gets the permissions of the app. See §5.9.
- A socket request never selects a script, never gives it input, and never makes it run more often. See §5.3.
- A slow script never makes a touch, a page change or a Claude Code hook slow.

## 3. Facts from the code (2026-12-25)

- `BuiltInWidget` and `WidgetRegistry` (`Sources/LedgeWidgets/WidgetRegistry.swift`) already separate a tile from
  the grid. A tile is a `WidgetDescriptor`: a type, a size rule, optional checks and a `make` closure.
  The design said in §8.1 that this form also fits a plugin tile.
- `registerBuiltIns` (`Sources/LedgeWidgets/BuiltIns.swift`) registers each built-in tile. The registry accepts a
  new descriptor at any time, and a second registration replaces the first.
- `LayoutStore` gets the size rules as a `Sendable` closure. `AppDelegate` copies `registry.sizeRules` one time
  at start, so a later change of the registry does not reach the layout check today.
- `WidgetRegistry` has `register` only. It cannot remove a type, and the grid does not observe it.
- `Package.swift` has no library product. The Homebrew app is a signed binary, so it cannot take compiled code.
- `core.status-list` and `core.usage` already draw a JSON value from a topic. A script sets the value with
  `ledgectl publish`. The value is untrusted input with limits (`BoundedText.cut`, `JSONDepth`).
- The `shell` action runs `/bin/zsh -lc <command>` with a limit of 30 s (`ActionRunner`). `SystemCommands` gives
  the exit code only. `BoundedProcess` gives the output with a limit of 524,288 bytes and a default limit of 2 s.
  Both signal one process only, both pass the full environment of the app, and both give no input.
- A child of `Process` keeps the app as its responsible process. By the macOS rules, the child can then use the
  Accessibility, Input Monitoring and Calendar permissions of the app. The `shell` action has this property today.
  This draft did not prove it on a Mac.
- `ledgectl` depends on `LedgeCore` only. Only `ledgectl` ignores `SIGPIPE`.
- Private mode refuses the `shell` action (`PrivateModeCommands`). Idle mode stops all feeds (idle mode spec §4.2).
- `layout.json` is the trust boundary. A process that can write it can already run code as the user (design §9.3).
- The README calls the items "tiles" in most places.

## 4. Approaches

- **A. Ledge as a Swift library.** The person writes a Swift package and builds their own app.
  Rejected for now: the target person has no toolchain, and each build needs a stable signing identity for the
  permissions.
- **B. Loadable bundles.** Rejected: code of another person would run in a process that has the Accessibility and
  Input Monitoring permissions, and the Swift interface would have to stay stable.
- **C. A tile folder with a script, and the app draws the output (chosen by the owner).**
  It works with the Homebrew app and with each script language. The app owns the schedule, the limits and the
  errors. The cost: a tile can use only the nodes that the app supplies.
- **D. A topic that holds a view, with a schedule that the person owns.** Rejected as the main way: launchd or
  cron is the hard part for the target person. The same renderer makes it cheap, so it is part of milestone 1 (§8).
- **E. An HTML folder with a bridge to topics.** Rejected: one `WKWebView` for each tile, no shared look, and
  the web tile has no bridge by design.

## 5. Design

### 5.1 The tile folder

- The folder is `<config folder>/tiles/<name>/`. `<name>` has 1 to 32 characters of `a-z`, `0-9` and `-`.
- The type of the tile is `user.<name>`. The folder name gives it, so a manifest cannot name a different type. [call]
- The type prefix `user.` is for custom tiles only. No built-in tile uses it.
- The app reads at most 64 tile folders, in name order. It ignores the others and records a problem. [call]
- The folder holds `tile.json` and the script. It can hold other files of the script.

`tile.json`:

```json
{
  "version": 1,
  "displayName": "Stock",
  "minSize": [4, 2],
  "run": "stock.sh",
  "every": 300,
  "timeout": 5
}
```

| Field | Necessary | Rule |
|---|---|---|
| `version` | yes | `1`. A different value is a problem. |
| `displayName` | no | At most 40 characters. The default is the folder name. |
| `minSize` | no | `[columns, rows]`. The default is `[2, 2]`. It gives `SizeRule.atLeast`. |
| `sizes` | no | A list of exact `[columns, rows]`. With it, `minSize` must be absent. It gives `SizeRule.fixed`. |
| `run` | yes | A relative path in the folder, with no `..` segment. The file must be executable. |
| `every` | no | Seconds between runs, 10 to 86,400. Absent: the app runs the script only at the events of §5.3. |
| `timeout` | no | Seconds, 1 to 30. The default is 5. |

- The file has at most 16,384 bytes. An unknown field is a problem, so that a typo does not pass.
- A tile folder with a problem gives no type. A layout entry with that type shows the `unknown-type` error tile.

The app trusts a tile folder only if all these rules hold. If not, the folder gives no type and the problem
`not-trusted`. The app checks the rules at load and again before each run.

- `tiles/`, the tile folder, `tile.json` and the `run` file are not symlinks.
- The current user owns each of them, and no group and no other user can write them.
- The real path of the `run` file is in the tile folder, and it is a regular file.
- The `run` file does not have the `com.apple.quarantine` attribute. A file from a download has it. The user
  removes it after an examination of the script. [call]

### 5.2 The layout entry

```json
{"id": "aapl", "type": "user.stock", "frame": [0, 0, 6, 3], "config": {"symbol": "AAPL"}}
```

- The entry has the same form as a built-in tile. The app does not check the fields of `config`. The script reads it.
- The input object of §5.3 has at most 16,384 bytes. A larger `config` gives the error tile `bad-config`.
- Two entries can use one type. Each entry is an instance with its own runs.

### 5.3 Runs

- The app starts the script with `/bin/zsh -lc 'exec "$0" "$@"' <absolute path of run> <mode>`.
  The login shell gives the `PATH` of the user, as the `shell` action does. The path and the mode are arguments,
  so no text goes through a shell parse. [call]
- The work folder is the tile folder.
- The mode is `render` or `tap`.
- The standard input gets one JSON object, then the end of the input:

```json
{"event": "render", "id": "aapl", "config": {"symbol": "AAPL"}, "size": {"columns": 6, "rows": 3}}
```

- For a tap, `event` is `tap` and the object also has `"tap": "<tap id>"`.
- A `render` run must print one view (§5.4) to the standard output and exit with 0.
- The app reads at most 65,536 bytes of output. More output is a failed run.

The process rules:

- The app starts each run with `posix_spawn` in a process group of its own, with the responsibility of the app
  disclaimed (§5.9).
- The environment is a fixed list: `HOME`, `USER`, `LOGNAME`, `SHELL`, `LANG`, `TMPDIR` and `LEDGE_SOCKET`.
  No other variable of the app goes to a script. The login shell adds the `PATH`.
- The app writes the input on a background queue, with the timeout of the run. A script that does not read its
  input is not an error. The app ignores `SIGPIPE`.
- The app stops a run at its `timeout`. It signals the process group: first `SIGTERM`, then `SIGKILL` after 2 s.
  It also signals the group when the script exits, so that no child of the script stays. Then it closes its end
  of each pipe.
- The app reads the standard error with a limit, so that a full pipe cannot block the script.
- One process runner serves the app and `ledgectl tile check`. It lives in a new target that needs only
  Foundation, because `ledgectl` must not link `LedgeServices`. [call]

A `render` run of an instance is **due** at these times:

- The instance has no result yet from this start of the app.
- `every` is set, and the last run started `every` seconds or more before.
- The app saw a real change of `tile.json`, of the `config` or of the size of the instance.
  A reload that finds the same content is not a change.
- A `tap` run of the instance exited with 0.

The app starts a due run only while the instance is in view: its page shows and the dashboard is `active`.
An instance that comes into view and is not due shows its last view and does not run.
With `every` absent, a script runs one time and then only after a tap or a change.

The limits of the schedule:

- An instance has at most one run at a time.
- For each instance, at least 10 s pass between the starts of two `render` runs. The one exception is the
  `render` run after a tap.
- At most 4 `render` runs work at the same time in the app. The others wait in order. [call]
- An instance on a page that does not show does not run. It saves power. The cost: the first view of a page can
  be old until the run ends. [call]
- While the dashboard is `paused` or `unloaded`, no script runs. The app stops a run that works.
- In private mode, no script runs. The tile shows `Custom tiles are off in private mode.`
- The schedule logic lives in `LedgeCore` with an injected clock.

A socket request can change the page or ask for a reload. Neither makes a run due, so a client of the socket
cannot make a script run more often than its `every`.

### 5.4 The view

A view is one node. A node is a JSON object with a `view` field.

| `view` | Fields | Shows |
|---|---|---|
| `text` | `text`; optional `style`, `color`, `lines` (1 to 4, default 1) | One text. |
| `icon` | `symbol` (an SF Symbol name); optional `color`, `style` | One symbol. An unknown name shows a fixed placeholder. |
| `badge` | `text`; optional `color` | A short text in a filled capsule. |
| `progress` | `value` (0 to 1); optional `color` | A bar. A value out of range is clamped. |
| `spacer` | none | Flexible space in a `row` or a `stack`. |
| `row` | `items`; optional `align` (`top`, `center`, `bottom`) | Its items from left to right. |
| `stack` | `items`; optional `align` (`leading`, `center`, `trailing`) | Its items from top to bottom. |
| `list` | `items` | Rows of equal height with separators. If not all fit, the last row is `+N more`. |

- `style` is one of `title`, `value`, `body` and `caption`. The default is `body`. The app sets each size from
  `metrics.unit` and the tile size. A script cannot give a point size.
- `color` is one of `primary`, `secondary`, `green`, `yellow`, `orange`, `red`, `blue`, `gray` and `highlight`.
  Each maps to `WidgetTheme`. A script cannot give a hex color.
- Each node can have `tap`: a tap id of 1 to 64 characters of `a-z`, `0-9`, `_` and `-`.
- The app draws the tile background and the padding. A view has no background of its own.
- Content that does not fit is clipped. A text first becomes smaller, to 80%, and then is cut with `…`.

The limits of a view. A view outside a limit is a failed run, except where the table says "cut":

| Limit | Value |
|---|---|
| Output | 65,536 bytes |
| Depth of nodes | 8 |
| Nodes in one view | 200 |
| Items in one `row`, `stack` or `list` | 50 |
| Text of a `text` node | 200 characters, cut |
| Text of a `badge` node | 24 characters, cut |
| `symbol` | 64 characters of `a-z`, `0-9` and `.` |

- An unknown `view`, an unknown field, or a field of the wrong type is a failed run. The check gives the JSON path.
  A strict parse is better for an AI than a silent skip. [call]
- The app draws text with `Text(verbatim:)`. No Markdown, no link and no format string applies.
- The app removes control characters and bidirectional format characters from each text. It keeps at most
  2 combining marks for each character. Thus a reply of a service cannot reverse or hide text.
- A number that is not finite is a failed run.
- The app checks the depth with `JSONDepth` before it decodes the output.
- The parse and the limits live in `LedgeCore`. The renderer lives in `LedgeWidgets`.

### 5.5 Failed runs

A run fails when the script cannot start, exits with a value other than 0, passes its timeout, or prints a view
that is not valid.

- With a good view from before: the tile keeps that view and shows a small warning mark in a corner.
- With no good view: the tile shows the error tile with a fixed text for the cause.
- The warning mark and the error tile use a form that no node can draw: the mark is in the padding of the tile,
  where a view has no access. Thus a view cannot copy a message of the app.
- The next run comes at the normal schedule. For a script that failed 3 times in a row, the app waits at least
  60 s between runs. [call]
- The app keeps a fixed code for each instance: `cannot-start`, `exit-code`, `timed-out`, `output-too-large`,
  `output-not-valid`, `no-disclaim`. A tile folder gives `manifest-not-valid`, `run-not-executable`,
  `not-trusted` or `too-many-tiles`.
- Logs: the fixed code at info level, public. The tile type is a folder name, so it is user content: debug level,
  private. The standard error of the script: debug level, private, at most 2,000 bytes. A view never goes to the log.

### 5.6 Taps

- A tap on a node with `tap` starts a `tap` run of the script. The innermost node with `tap` gets the tap.
- The node shows the pressed state at once, as a button does. The tap does not wait for the script.
- The app ignores the output of a `tap` run. With exit code 0, the app starts a `render` run.
  With a failure, the node shows the failure flash of a button.
- A `tap` run starts at once. It does not wait for the limit of 4 runs. If a `render` run of the instance works,
  the app stops it first. Thus a tap never waits in a queue and never expires.
- While a `tap` run works, the app drops more taps on that instance.
- A tap id comes only from a node of the view that the tile shows now. No other source can give a tap id.
- The view cannot carry an action. It cannot carry a command, a URL, a path or a key.
  The script does the work: it can call `open`, an API, or `ledgectl page`.

The reason: script output often holds data from the network. If a view could carry a command, a hostile reply of
an API could become a command on the Mac. With a tap id, the commands stay in the script file that the user examined.

One risk stays with the script. A script that puts network text into its JSON with no escape lets a service add
a node, with a tap id that the script knows. The guide gives two rules for this:

- Make the JSON with an encoder (`jq`, `json.dumps`), never with string joins.
- Give a tap id a stable key of the item, never its position in a list.

### 5.7 Load and reload

- The app reads `tiles/` at start. It watches `tiles/` and each `tile.json`, with the debounce of `LayoutStore`.
- A change adds, replaces or removes the type in the registry. Then the app validates the layout again.
  This needs three changes to the code of today: the registry can remove a type, `LayoutStore` reads the current
  size rules at each load, and the grid draws again after a change of the registry.
- A change of the script file needs no reload. The next run uses the new file.
- `ledgectl reload` also reads `tiles/` again. It makes no run due (§5.3).
- The trust rules of §5.1 apply. A symlink in the chain gives `not-trusted`. A user who keeps a tile in a
  different folder copies it into `tiles/`.

### 5.8 `ledgectl`

| Command | Needs the app | Effect |
|---|---|---|
| `ledgectl tile schema` | no | Prints the JSON Schema of `tile.json`, of the input object and of a view, and the limits. |
| `ledgectl tile check <folder>` | no | Checks the manifest and the trust rules. It does not start the script. |
| `ledgectl tile check <folder> --run` | no | Does the same, then runs `render` one time and checks the view. |
| `ledgectl tile list` | yes | Prints each custom type with its size rule. |
| `ledgectl tile problems` | yes | Prints each problem of a tile folder or an instance: the fixed code, the type and the instance id. |

- With `--run`, `tile check` accepts `--config <json>`, `--size <columns>x<rows>` and `--tap <id>`. The defaults are
  `{}` and the minimum size. With `--tap`, it runs `tap` first and then `render`.
- The default does not start the script, so that a check of a tile from another person is safe. With `--run`, the
  script runs with the permissions of the terminal, which can be more than the app gives. The guide says that
  `--run` is not an examination of the script.
- `tile check` prints each problem as one line: a fixed code, a JSON path and a short fixed text. It exits with 1
  if a problem exists. It applies the same limits and the same timeout as the app.
- `tile check` sends nothing to the app.
- The schema comes from the same `LedgeCore` types as the parse, so the two cannot differ. A test proves it with
  the examples of the guide.
- `tile list` and `tile problems` are read requests of the socket. They give fixed codes, types and ids only.
  They give no output of a script. The socket gets no request that starts a script.

### 5.9 Security and privacy

The trust model:

- A tile folder is code, as `layout.json` is. The README says: examine a tile of another person before use.
  A layout file alone brings no script.
- A view is untrusted input, because a script often prints data from the network.
- A client of the socket is a local process of the user. It must not get the permissions of the app.

The permissions of the app:

- A script must not get the Accessibility, Input Monitoring and Calendar permissions of the app.
  A custom tile starts with no tap, so this risk is larger than that of the `shell` action.
- The app disclaims its responsibility for the child with `responsibility_spawnattrs_setdisclaim`. This is a
  private function. The app loads it at run time, as it does for the brightness functions.
- If the function is absent, no custom tile runs, and each instance shows the error `no-disclaim`. [call]
- The manual checklist proves the result on a Mac: a tile script that reads the Calendar or posts a key gets a
  refusal or a prompt of its own, while the app has the permission.
- With the disclaim, a prompt for a protected folder names the script host, not Ledge. The guide says so.

The other rules:

- The trust rules of §5.1 keep a different user account and a shared folder away from the script.
- The process rules of §5.3 give a script no variable of the app and leave no process after a run.
- Each parse has a limit (§5.4), and a bad view never stops the app.
- A result of a run stays in memory, in a store of the run service. It is never in a topic, never in
  `state.json`, and the socket cannot read or write it.
- The socket gets two read requests (§5.8) and no request that names a script or gives it input.
- The app sends nothing off the Mac for a custom tile. A script can use the network. The README says so.
- `core.view` (§8, milestone 1) draws a topic that each client of the socket can write, as `core.status-list` does.
  It has no taps. Its value has the limits of §5.4. A value that is not valid shows the fixed text `Bad view`.

Risks that stay:

- A user who installs a hostile tile runs hostile code as the user. Only the examination prevents this.
- A script with an escape bug can show text that a service chose (§5.6).
- The `shell` action keeps the properties of today: the permissions of the app, the full environment, and a
  signal to one process only. A change of the `shell` action is not in this design. See §10.

### 5.10 The guide and the examples

- `guides/custom-tiles.md` serves a person and an AI. It holds: the folder, `tile.json`, the input, each node with
  a picture, the limits, the tap rule, the security rules and the check loop. The security rules are: examine a tile
  before use, make JSON with an encoder, use stable tap ids, and keep secrets out of `config`.
- It starts with a short text that a person can paste into an AI, with the link to the guide and the two commands
  `ledgectl tile schema` and `ledgectl tile check`.
- `examples/tiles/` in the repo holds three tiles that need no network: a static tile, a disk space tile, and a
  counter with a tap. The tests run `tile check` logic on each.
- The README gets: the new folder, the limits, the commands, the security rule, the private mode rule and the
  checklist items.

### 5.11 Code layout

| Target | New parts |
|---|---|
| `LedgeCore` | The manifest, the view nodes with parse and limits, the input object, the schema, the schedule logic, the problem codes. |
| New target (Foundation only) | The process runner: spawn with the disclaim, the process group, the limits, the trust checks of files. |
| `LedgeServices` | The scan and watch of `tiles/`, the run service and its store, the socket read requests. |
| `LedgeWidgets` | The view renderer, the custom tile view, the `core.view` tile. |
| `LedgeShell` | The start of the service and its link to the registry, to the dashboard activity and to private mode. The app ignores `SIGPIPE`. |
| `ledgectl` | The `tile` commands. |

## 6. Tests

- `LedgeCore`: the manifest and the view as untrusted input, with each limit at its boundary; the schedule with an
  injected clock, also for a failed run, a slow run, a page change and idle.
- `LedgeServices`: the run service with a fake process runner; a real run of a small script with a limit on each wait.
- The runner: a script that starts a child and hangs leaves no process after the timeout; a script that does not
  read its input; a script that prints too much; a `run` file that is a symlink, or that a group can write.
- The schedule: a page change loop and a reload loop start no run before `every`.
- `LedgeWidgets`: snapshot pictures of each node and of the three examples, at the minimum size and a large size.
- Manual panel checklist: a tap on the Edge starts the script and the tile changes; the frontmost app keeps the
  keyboard; no script runs while the displays sleep; a script cannot use the permissions of the app (§5.9).

## 7. Success

- A person with the Homebrew app, the guide and an AI gets a tile on the dashboard with no look at the source.
- A tile that passes `ledgectl tile check` shows in the app with no problem.
- A script that hangs has no effect on touch, on page changes or on other tiles.
- A tile script cannot post a key or read the Calendar with the permissions of the app.

## 8. Milestones

Each milestone is one branch and one draft PR. Each gets its own plan.

1. **The view.** The nodes, the parse, the limits, the renderer and `ledgectl tile schema`. A new tile `core.view`
   draws a view from a topic that a script sets with `ledgectl publish`. It ignores `tap`.
2. **Tile folders.** The manifest, the trust rules, the process runner with the disclaim, the scan, the run
   service, the schedule, the failed run rules, `tile check`, `tile list` and `tile problems`.
   The first task is a spike that proves the disclaim on a Mac. If it fails, the work stops for a decision.
3. **Taps.** The `tap` mode and the pressed and failure states.
4. **The guide.** `guides/custom-tiles.md`, the examples and the README text.

## 9. Left to the builder

- The exact sizes and spaces of each node, from pictures on the Edge.
- The form of the warning mark, inside the rule of §5.5.
- The name of the new target.

## 10. Open questions for the owner

- The private function for the disclaim, and the rule that no custom tile runs without it (§5.9).
  The alternative is to run with the permissions of the app and to say so in the README.
- The same hardening for the `shell` action: the disclaim, the fixed environment and the process group.
  It is a separate change. It can break a button that needs a permission of the app today.
- The quarantine rule of §5.1. It adds one step for a tile from a download.
- The type prefix `user.`. An alternative is `tile.`.
- The first set of nodes in §5.4. A small chart node for a list of numbers is the most probable next request.

## 11. Decision log

- 2026-12-25: The owner chose the Homebrew user with an AI as the target person.
- 2026-12-25: The owner chose approach C, the tile folder with a script.
- 2026-12-25: A tap starts the script of the tile with a tap id. A view carries no action. The owner asked for
  the recommendation and did not object.
- 2026-12-25: The user name for the item is "tile". The code keeps "widget" for now.
- 2026-12-25: After a security review that the owner asked for: the disclaim of the app permissions, the trust
  rules for files, the fixed environment, the process group, the due rule for runs, the check with no run by
  default, the text cleanup, and the private store for results. Each is a call until the owner approves it.
- 2026-12-25: The owner decided not to build custom tiles now. No user asked for them, and the script runner
  brings most of the security cost. A contributor adds a tile in Swift, as `CONTRIBUTING.md` describes.
