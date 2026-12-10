# Handoff for Milestone 3: Claude Code Sessions, Now Playing, Web Widget

Written on 2026-12-10, at the end of milestone 2. A new session can implement milestone 3 from this file, the spec (`../specs/design.md`) and the code.

## What exists

Milestones 1 and 2 are one Swift package, `EdgeDashboard`, with no third-party packages. `swift test` runs 238 tests. `make app` builds `build/EdgeDashboard.app` with both `EdgeDashboard` and `edgectl` in `Contents/MacOS/`. `make run` stops a running instance, builds, and opens the app. `make install` puts a symlink to `edgectl` in `~/.local/bin`.

| Target | Added in milestone 2 |
|---|---|
| `EdgeCore` | `EdgeJSON` (dates as seconds since 1970); `StateStore`, `Topic`, `TopicPattern`, `StateEntry`, `StateChange`, `StateError`; `JSONDepth`; the protocol types (`Request`, `Reply`, `ServerMessage`, `ProtocolError`, `ErrorCode`, `WireCodec`); `LineBuffer`; `SocketClient`; `KeyChord`; the action cases `keystroke`, `shortcut`, `shell`, `multi`; `CLICommand`; `EdgePaths` |
| `EdgeServices` | `StateService` (load, save, expiry); `SocketServer`; `EdgeRequestHandler`; `KeystrokePosting` with `SystemKeystrokes`, `KeyCodeMap`, `AccessibilityPermission`; `CommandRunning` with `SystemCommands`; the config folder function |
| `EdgeWidgets` | `TopicObserver`, `TopicGroupObserver`; `WidgetTheme`; `TextWidget`, `ProgressWidget`, `StatusListWidget`; the `stateTopic` of `ButtonWidget` |
| `edgectl` | A thin `main.swift`. The parse, request and output logic is in `EdgeCore` under unit tests. |
| `EdgeShell` | The wiring of state, socket and executors; the quit and signal paths; the simulator as a panel that does not activate the app; the `Grant Accessibility Permission…` item |

Read each public declaration in the source before you use it. This table is a map, not a contract.

## Facts that the code does not make obvious

- **The panel never goes on the main display.** Keep this rule (`m1-deviations.md`, entry 1).
- **From the socket, only `page` runs.** `ActionRunner.run(_:origin:)` has one guard before the dispatch. A `multi` from the socket is forbidden, also when it holds only `page` actions. Milestone 3 adds `media` to the allowed set; decide if a `multi` of allowed actions stays forbidden.
- **State values are untrusted.** A widget shows them. A button takes only icon, label, color and badge from state, never its action. Keep this for each new widget.
- **`core.` is reserved.** Socket clients cannot publish or delete a `core.` topic; the handler checks the raw name. The app itself publishes there through the `StateStore` directly (for example `core.now-playing`).
- **Limits.** Value 256 KB; 1000 topics; topic name 128 characters; TTL at most 10 years; nesting depth 32 in a request line and 64 in the layout file; JSON input is UTF-8 only (a NUL byte or a byte order mark is refused); request and reply lines 1 MiB; 64 connections; 8 MiB of pending output for each connection; a write to a client times out after 5 s.
- **The depth check must come before each decode of untrusted JSON.** `JSONValue` decodes with recursion, and a deep value overflows the stack of a pool thread. `WireCodec.decodeRequest`, `StateService`, `LayoutLoader` and `edgectl` call `JSONDepth` first. A new operation that carries JSON (for example `claude-hook`) passes through `decodeRequest` and is covered; a new file or pipe input is not.
- **`StateService.init` loads `state.json` synchronously.** Make the config folder before the service. `start()` only starts the save task and the expiry task. The app must call `stop()` at quit; the tasks keep the service alive.
- **`SocketServer.stop()` blocks** until all connections closed. Call it from the main thread, not from a Swift task.
- **Quit order.** `applicationShouldTerminate` stops the socket server, then awaits `stateService.stop()`, then replies, with a 2 s fallback. A second instance returns `.terminateNow` and touches nothing.
- **Each connection has its own reader and writer queue.** No Swift task calls a blocking system call. Keep this rule for new code in the server.
- **An observer does not subscribe in `init`.** A widget view keeps it in `@State` and calls `run()` from `.task`. A layout reload makes new views only when the widget identity (which includes the config) changes.
- **A fixed cause for each failure.** Executors throw `FixedCauseError` types. The runner maps any other error to the text `failed`. No log above the debug level holds a value, a chord, a command, a path, a URL or a bundle identifier.
- **Implementer agents could not commit.** The controller session ran the tests and made each commit.
- **Tests never post a key event, never show the permission dialog, and never touch the real config folder.** Socket tests use short `mkdtemp` folders under `/tmp`; a socket path is at most 103 bytes.

## What milestone 3 adds (spec §14, row 3)

1. The `claude-hook` socket operation and the `claude.sessions` widget (§10.5). One topic for each session: `claude.session.<session_id>`. `edgectl` sends the time stamp `at`. Check the Claude Code hook fields against the current hook documentation before the plan is written; the table in §10.5 came from a summary and is marked for a check.
2. The `media` action and `core.now-playing` (§10.4). Add `media` to the origin rule. `Info.plist` needs `NSAppleEventsUsageDescription`.
3. The web widget `core.web` (§10.6).
4. Start at login (§6.6).

## Before the first task of milestone 3

- **Manual checks.** The owner did the simulator checks of milestone 2 on 2026-12-10, and all passed. The `keystroke` checks and the panel checks on a second display are still open; see both deviations logs.
- **A stable code signature identity** is necessary for the `keystroke` check and for the Apple Events permission of `media`. The README has the steps.

## Items left from the reviews

Do the first three early in milestone 3. The others do not block.

- **A file lock for the one-instance check.** Take `flock` on a lock file in the config folder before the socket probe, and before `StateService` is made. This also stops a second instance from reading `state.json`, and it gives a one-instance check when no socket starts.
- **A bound on the inbound request stream** of one connection: suspend the read source above about 64 queued lines.
- **The `SIGTERM` handler in the common run loop modes**, so a quit does not wait for an open menu.
- An idle timeout for socket connections, or a reserve for `edgectl` above the limit of 64.
- Write `state.json` through a temporary file that is made with mode `0600`.
- Signal the process group of a command at a timeout, not only the direct child.
- Lines that come before an oversize line in one read get no reply.
- No committed test covers the close at 8 MiB of pending output.
- `ProgressWidget`: add a finite check before the clamp.
- `SocketClient`: clamp a timeout that is not finite; close after a line that is too long.
- `edgectl`: a generic line for an error that is not a socket error.
- The small items of `handoff-m2.md` that are still open: `LayoutStore` has no `deinit`; the `Display` submenu shows no check mark when the saved display is absent; a long decode error has no length limit in the menu title; the simulator has no main menu.
