# Milestone 2 — Deviations Log

Each entry is a point where the code departs from the plan or from the spec as it was at the start of milestone 2. The spec is updated in place where the entry says so.

| # | Area | Plan or spec said | Code does | Reason | Spec updated |
|---|---|---|---|---|---|
| 1 | Widget state access (§8.1) | `WidgetContext.state` is a `StateReader`. | `WidgetContext.state` is the `StateStore` itself. Widgets read through `TopicObserver` and `TopicGroupObserver`. | One type less. A widget has no write path that the store does not already limit. | No (plan detail) |
| 2 | TTL type (§9.1) | `ttl: Duration?`. | `ttl: TimeInterval?`. | The wire value is a JSON number of seconds. | No (plan detail) |
| 3 | TTL limit (§9.1) | No upper limit. | A TTL above 315 360 000 s (10 years) is an error. An `expiresAt` in `state.json` that is further away is clamped. | A very large TTL stopped the app with an integer trap. | Yes |
| 4 | Nesting depth (§9.1, §9.4) | No limit. | A request line with more than 32 levels of nesting is `bad_request`. The store rejects a value with more than 32 levels. `edgectl` accepts a value of at most 31 levels. `state.json` is read up to 34 levels, and `layout.json` up to 64. Input that is not UTF-8 (a NUL byte or a byte order mark) is refused by the same check. | A deeply nested value stopped the app with a stack overflow. The numbers differ because the request object and the file each add levels around the value. The decoder also reads UTF-16 and UTF-32, which the byte scan cannot read. Side effects: a `layout.json` with a byte order mark no longer loads, and `edgectl` reports such a value as too deep. | Yes |
| 5 | Reply size (§9.4) | No rule. | A reply line above 1 MiB becomes the error `too_large` with the advice to use a prefix. An event line above the limit is skipped. | A `list` of much state did not fit in one line, and the client reported a bad message. | Yes |
| 6 | Connection limit (§9.4) | No rule. | At most 64 connections. The server closes a new connection above the limit at once. | About 250 idle connections used all file descriptors of the app. | Yes |
| 7 | Subscriber buffer (plan Task 1) | `.bufferingNewest(256)`. | `.bufferingNewest(4096)`. | A new subscriber to all topics lost its first values when more than 256 topics existed. | No (plan detail) |
| 8 | State load (plan Task 2) | `start()` loads `state.json`. | `StateService.init` loads the file synchronously. | Widgets and socket clients can subscribe before an asynchronous load ends, and they then miss the restored values. | No (plan detail) |
| 9 | Config folder (§7.1) | The folder is made with mode `0700`. | One function opens the folder with `O_DIRECTORY` and `O_NOFOLLOW` and sets the mode on the descriptor. If the folder is a symlink or cannot be prepared, the app runs with state in memory only, no `state.json` and no socket. The menu shows the layout error and `Socket not available`. | A `chmod` on the path followed a symlink. | Yes |
| 10 | Layout hot reload (§7.3) | A folder event causes a reload. | A folder event causes a reload only if the inode, the size or a time stamp of `layout.json` changed. `Reload Layout` always loads. | Each save of `state.json` and each socket file change caused a layout load. | No (refinement) |
| 11 | `media` action (§9.2) | Part of milestone 2. | Decodes to `.unsupported(kind: "media")`. | It has no backend until milestone 3. | Yes (decision log) |
| 12 | Simulator (§6.4) | An ordinary titled window. | A titled panel that does not activate the app and cannot become key or main. | A `keystroke` button in an ordinary window sent its keys to the dashboard app itself. | Yes |
| 13 | Accessibility warning (§9.2) | A keystroke button shows a warning mark. | The menu bar item shows `Grant Accessibility Permission…` while the permission is absent and the layout has a `keystroke` action. | One place for the user, and the button view needs no permission state. | Yes |
| 14 | Quit on a signal (plan Task 10) | Not in the spec. | `SIGTERM` and `SIGINT` cause a normal quit: the state is saved and the socket file is removed. The handler calls `terminate` through the run loop, not directly from the main queue. | `make stop` sends `SIGTERM`. A direct call from the main queue deadlocked the quit reply. | No |
| 15 | Executor errors (§9.2) | The runner maps a thrown error to a failure. | An error that is not a fixed-cause error becomes the fixed text `failed`. An unknown action kind is logged as `unsupported`. | The description of an error can hold a path or a command. | No |
| 16 | Client after a refused request (plan Task 4) | `request` reads the reply with its id. | `request` also accepts a failure reply with no id, and it reads a reply after its own send failed with `closed`. | The server answers an oversize line and closes before it read the whole line. `edgectl` then reported a closed connection, not `too_large`. | No |
| 17 | `make install` (plan Task 10) | A symlink in `~/.local/bin`. | Same, with the variable `BINDIR`, and the target refuses to replace a file that is not a symlink. | `ln -sfn` replaced a real file with no check. | No |
| 18 | Button label (§10.2) | An empty label shows empty text. | An empty `label` counts as absent. A color accepts `RRGGBB` with or without `#`. | Follows the plan rule for state fields; one parser for both. | No |
| 19 | Test count | About 150 tests by the plan. | 238 tests. | Implementers added tests for rulings and review findings. | No |
| 20 | Forbidden action through `edgectl` (§13) | An integration test with the real `edgectl`. | A socket-level test covers it. | `edgectl` has no command that sends an action other than `page`. | No |

## Known limits

- **One-instance check.** Two instances that start at the same instant can both run, and the second removes the socket file of the first. A normal second start (`open`, a double click) is refused correctly. A file lock before the socket probe corrects this.
- **A second instance reads `state.json`** before the socket check. If the file is not valid, the second instance sets it aside.
- **Inbound requests of one client have no bound.** A local client that sends requests faster than the app handles them makes the memory of the app grow.
- **A timeout or a cancel stops only the direct child** of a `shell` or `shortcut` action, not the processes that the child started.
- **Stdout and stderr of a command share one pipe** in the debug log.
- **A stalled subscriber holds one worker thread** for up to 5 s. About 64 stalled subscribers can delay other clients for that time.
- **`SIGTERM` waits while the status menu is open**, because the handler runs in the default run loop mode only.
- **With a config folder that cannot be prepared**, no socket starts, so no one-instance check runs.
- **No idle timeout.** 64 idle connections of the same user lock out `edgectl` until one closes.
- **The first write of `state.json`** has mode `0644` for a moment before it becomes `0600`. The folder is `0700`.

## Manual checks that are still open

The build Mac has one display, and no person was at the screen during the build. The checks of milestone 1 in `m1-deviations.md` are also still open.

- The three topic widgets (`core.text`, `core.progress`, `core.status-list`) on screen with live values from `edgectl publish`, and the placeholder when the topic has no value.
- A `core.button` with `stateTopic`: icon, label, color and badge change after a publish.
- A `shell` button runs its command, and a command that fails gives the red flash.
- A `keystroke` button in the simulator, with the Accessibility permission and a stable signature (`CODESIGN_IDENTITY`): the keys go to the app in front.
- The `Grant Accessibility Permission…` item shows when the layout has a `keystroke` action and the permission is absent, opens the Accessibility settings, and goes away after the grant.
- No focus change after a tap in the simulator: the app in front stays active and keeps its key window.
- Quit from the menu: the app saves `state.json` and removes `edge.sock`. The `SIGTERM` path is checked; the menu path is not.
- The simulator: the close button clears `Show Simulator`; a second `open` shows it again; it does not hide when a different app is active.
- `make install`, and `edgectl` from `~/.local/bin`.
