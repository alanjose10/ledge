# Handoff for Milestone 4: Touch

Written on 2026-12-10, at the end of milestone 3. A new session can implement milestone 4 from this file, the spec (`../specs/design.md`) and the code. Milestone 4 needs the hardware and its own design (§11.2, §14).

## What exists

Milestones 1 to 3 are one Swift package, `EdgeDashboard`, with no third-party packages. `swift test` runs 422 tests. `make app` builds `build/EdgeDashboard.app` with `EdgeDashboard` and `edgectl` in `Contents/MacOS`.

| Target | Added in milestone 3 |
|---|---|
| `EdgeCore` | `ClaudeHookEvent`, `ClaudeSession`, `ClaudeSessionMapper`; `ClaudeHookCLI`; `StateStore.update` and `StateUpdate`; `Request.claudeHook`; `NowPlayingInfo`, `MediaCommand`, `MusicSource`; `Action.media`; `BoundedText` |
| `EdgeServices` | `InstanceLock`; `ClaudeSessionService` with `TombstoneTable`; `NowPlayingService`; `ChromeBackend`, `SystemScriptRunner`, `SystemAutomation`, `SystemMediaKeys`; `LoginItem` types; the inbound bound in `SocketServer` |
| `EdgeWidgets` | `ClaudeSessionsWidget` (`claude.sessions`), `NowPlayingWidget` (`core.now-playing`), `WebWidget` (`core.web`); `AppActivating` and `WidgetContext.apps` |
| `edgectl` | `claude-hook`, `claude-hook --print-settings`, `media toggle|next|previous` |
| `EdgeShell` | The instance lock; the session service; the now-playing poll at start and quit; `Start at Login` in the menu; `RunningAppActivator` |

Read each public declaration in the source before you use it. This table is a map, not a contract.

## Facts that the code does not make obvious

All facts of `handoff-m3.md` still hold. These are new.

- **From the socket, only `page` and `media` run.** A `multi` from the socket is refused, whatever it holds.
- **`core.` and `claude.` are reserved** for `publish` and `delete` from the socket. Only `claude-hook` writes session rows. The one exception is a `delete` of a `claude.session.<id>` topic.
- **A media key goes out only after a fresh result.** `NowPlayingService.send` posts a key only when the last Chrome query, at most 15 s old, gave an info value. A play key with no player makes macOS start the Music app. Keep this rule for each new backend.
- **The poll never shows a permission prompt.** `ChromeBackend.query` runs its script only when the Automation permission is granted. Only a play/pause command can run the script while the permission is not decided.
- **No test runs a real script, posts a real key, registers a login item or loads a page.** The system types (`SystemScriptRunner`, `SystemAutomation`, `SystemMediaKeys`, `SystemLoginItem`, `RunningAppActivator`) are checked by build and by review only. The owner ran the Chrome script by hand on 2026-12-10, and it works.
- **A read and a write of one topic must be one `StateStore.update` call.** An actor does not run its jobs in arrival order, so a `get` then a `publish` is a race.
- **Hook events have no order guarantee.** `at` is the start time of each `edgectl` process. The mapper compares it with the stored row.
- **`edgectl claude-hook` can only exit with 0 and no output.** `main.swift` handles it before the normal parse. Do not add output there: Claude Code can put hook output into the model context.
- **The app has no option for a private config folder.** It always uses `~/Library/Application Support/EdgeDashboard`. So no agent can start the app safely for a check.
- **Agents worked in parallel in one tree** in milestone 3, each on its own files. The controller committed with explicit paths after a full passing run.

## Before the first task of milestone 4

- **Manual checks.** The list is in `m3-deviations.md`. The owner did the now-playing checks on 2026-12-10, and they pass. The hooks, the row tap, the web widget details and start at login are open.
- **Hardware.** The spike of §11.2 comes first. Its answers go into the decision log.
- **A stable code signature identity exists**: `Edge Dashboard Signing`, self-signed, in the owner's keychain. Build with `CODESIGN_IDENTITY="Edge Dashboard Signing" make app`. It keeps the Accessibility permission (media keys, `keystroke`) and the Automation permission for Chrome over a build. An ad-hoc build loses them.
- **Check each change in an isolated instance.** Run `EDGE_DASHBOARD_HOME=$(mktemp -d)/home .build/debug/EdgeShell` in the background, use `edgectl` with the same variable (`ping`, `layout problems`, `publish`, `state get`), and stop it by its process id. It shows no window and cannot act on the owner's session. The README section "Run an isolated instance" has the details. The SwiftPM binary name is `EdgeShell`, not `EdgeDashboard`.
- **`open` does not start a second copy.** When an old instance is in operation, `open build/EdgeDashboard.app` only brings that one forward. Quit the old instance before a check of a new build.

## Items left from the reviews

Do the first two early. The others do not block.

- **A private config folder for checks.** Read `EDGE_CONFIG_DIR` in the app, through the same `ConfigFolder` checks, and `EDGE_NO_MEDIA=1` to skip the poll. An agent can then start the app in the simulator mode with no access to the real folder.
- **The artist, the artwork and the play state.** The tab title gives only the song name (`<song> | YouTube Music`) or the video title. Candidates: the system Now Playing data (a private framework; test it on the current macOS first), or JavaScript in the tab (needs a Chrome setting that weakens its security; not recommended).
- The play state for the Chrome source, so that an idle tab does not permit a play key.
- The active tab: with several YouTube tabs, show the tab that plays.
- A processor limit or a pause for a `core.web` page when the panel is hidden.
- An allow list of terminal apps for the row tap, if a false row becomes a problem.
- Memoize the decoded rows in `ClaudeSessionsWidget`; they are decoded again on each event.
- The items of `handoff-m3.md` that are still open: an idle timeout for socket connections; `state.json` through a temporary file with mode `0600`; a signal to the process group at a command timeout; `ProgressWidget` finite check.
