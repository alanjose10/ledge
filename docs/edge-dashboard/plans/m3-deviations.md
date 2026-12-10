# Milestone 3 — Deviations Log

Each entry is a point where the code departs from the plan (`m3-claude-music-web.md`) or from the spec as it was at the start of milestone 3. The spec is updated in place where the entry says so.

| # | Area | Plan or spec said | Code does | Reason | Spec updated |
|---|---|---|---|---|---|
| 1 | Music backends (§10.4, plan Task 6) | A Spotify backend and an Apple Music backend. | One backend, `ChromeBackend`, for YouTube Music and YouTube tabs in Google Chrome. `MusicSource` has the one case `chrome`. | The owner uses neither Spotify nor Apple Music. | Yes |
| 2 | Now-playing text for YouTube Music (§10.4) | The title of the track. | The song name, from the tab title `<song> \| YouTube Music`. When the title is only the site name, the text is `YouTube Music`. A YouTube video shows its title. | The first run on the real Chrome gave only the site name, and the milestone was merged with the fixed text. A later check showed the form with the song name; a follow-up change after the merge reads it. | Yes |
| 3 | Media commands (§10.4) | An AppleScript command to the music app. | A system media key (`NX_KEYTYPE_PLAY`, `NEXT`, `PREVIOUS`). A key goes out only when the last query, at most 15 s old, gave a title. | Chrome has no AppleScript command for playback. A play key with no player makes macOS start the Music app. | Yes |
| 4 | Play state, artist, artwork, position (§10.4) | Shown by the widget. | Absent for the Chrome source. `NowPlayingInfo.playing` is optional, and the play/pause icon is `playpause.fill` when it is absent. The widget shows an artwork area only when a value has an `https` artwork URL. | Chrome gives none of these to AppleScript. | Yes |
| 5 | Refresh (§10.4) | Distributed notifications and a poll each 5 s. | A poll each 5 s only. Each backend call has a time limit of 3 s. A failed poll keeps the last value for at most 15 s. | The notifications were not verified, and Chrome has none. A backend with no answer must not stop the poll or the quit. | Yes |
| 6 | AppleScript thread (§10.4) | In the app process. | In the app process, on one serial queue, never on the main thread. | The first Apple Event to an app can wait for the Automation prompt. On the main thread this stops the panel, the menu and the quit. | Yes |
| 7 | Automation prompt (§10.4) | The first query causes the prompt. | The poll never causes the prompt. It runs the script only when `AEDeterminePermissionToAutomateTarget` reports the permission as granted. The first play/pause command while the permission is not decided runs the script one time. | A prompt with no user action is a surprise, and it can show while no person is at the screen. | Yes |
| 8 | The Chrome script (plan Task 6) | Not in the plan. | One fixed script. It reads windows of the mode `normal` only, reads a tab by its id, and checks the address before and after it reads the title. | A tab can move or close between two Apple Events. Titles from incognito windows must not reach the dashboard. `properties of tab` does not exist in the scripting dictionary of Chrome. | Yes |
| 9 | Hook fields (§10.5) | The hook JSON goes to the app. | `edgectl` sends eight fields: `session_id`, `hook_event_name`, `cwd`, `session_title`, `tool_name`, `notification_type`, `message`, `source`. | The prompt text and the tool input must not go to the socket, the store or a log. `source` is necessary for entry 11. | Yes |
| 10 | Wire form of `claude-hook` (§9.4) | The field `payload`; `at` in ms; two environment values. | The field `event`; `at` in seconds since 1970; one value, `terminal`, from `__CFBundleIdentifier`. The server refuses a `terminal` that is not 1 to 255 bytes of `A-Za-z0-9.-`. | One time unit in the protocol. The second value had no use. | Yes |
| 11 | `SessionStart` (plan Task 2) | The state `idle`. | With the source `compact`: no state change. With a different source: `idle`, and it also ends `needs-you`. | Claude Code sends `SessionStart` at a compact in the middle of a turn. A new process has no open dialog. | Yes (decision log) |
| 12 | Order of hook events (§10.5) | Not in the spec. | The mapper ignores an event that is older than the stored row. A `SessionEnd` leaves a tombstone for 60 s (at most 1000), and the check runs inside one atomic store update. `StateStore.update` is new. | Hooks are separate processes with no order guarantee. An actor does not run its jobs in arrival order. | No (plan detail) |
| 13 | Reserved topics (§9.3) | `core.` is reserved. | `core.` and `claude.` are reserved for `publish` and `delete` from the socket, with one exception: a `delete` of a `claude.session.<id>` topic is permitted, so a person can remove a row that stays after a crash. | A local process could show a false session row for a long time. | Yes |
| 14 | `edgectl claude-hook` limits (§9.5) | Exit code 0 in less than 500 ms with no server. | A deadline of 400 ms for the whole process, a client timeout of 300 ms, at most 16 MiB of stdin. Each form of bad arguments also gives exit code 0 and no output. | Claude Code applies no timeout to an async hook. Hook output can go into the model context. | Yes |
| 15 | Hook settings (§10.5) | The app can add the hooks. | The app never edits the Claude Code settings. `edgectl claude-hook --print-settings` prints the block for 13 events. | The settings file belongs to the owner. | No (it was a builder choice) |
| 16 | Row tap (§10.5) | Brings the terminal to the front. | Activates the terminal app only if it is in operation. It never starts an app. | The terminal name comes from untrusted state. | Yes |
| 17 | One-instance check (§9.4) | A socket probe. | An `flock` on `instance.lock` in the config folder, then the socket probe. | Two starts at the same instant could both run. | Yes |
| 18 | Inbound requests (§9.4) | No rule. | A connection stops its read at 64 requests in the queue and starts again at 32. | A client could queue requests without limit. | No (refinement) |
| 19 | `core.web` data store (plan Task 8) | The default, persistent store. | A store that is not persistent. | The panel is never key, so a sign-in in the widget is not possible. A persistent store would only keep site data on disk. | Yes (decision log) |
| 20 | `core.web` additions (plan Task 8) | Not in the plan. | No context menu. No autoplay without a touch. A return to the configured page after 120 s with no input on a different host. An error overlay when the configured page is refused or the web process stops. Symlinks are resolved in the file rule. | Review findings: the context menu gave page text to other apps; a tap on a link left the widget on a different site with no way back. | Yes (decision log) |
| 21 | Elapsed time in the sessions widget | Plan: 1 s. | 1 s. The first version had 30 s by an error in the dispatch. | Recorded because one commit corrects it. | No |
| 22 | End-to-end check with the app (plan Task 9) | An unattended run of the app. | Not run. | Chrome was in operation, and the app has no option for a private config folder. | No |
| 23 | Test count | About 330 by the plan. | 422 tests. | Tests for rulings and review findings. | No |
| 24 | Row tap on the dashboard itself (§10.5) | Not in the spec. | The app never activates itself. A row whose terminal is the bundle id of the dashboard does nothing on a tap. | A Claude Code session that a `shell` button started has the id of the dashboard as its terminal. A tap then took the focus. | No |
| 25 | Printed hook command (plan Task 3) | `'<path>' claude-hook`. | `'<path>' claude-hook 2>/dev/null \|\| true`. | `make app` removes the build folder first, and each hook failed with code 127 during a build. | No |
| 26 | Permission text (§10.4) | One "permission necessary" state. | Two states: `ask` (tap play/pause) and `denied` (System Settings). | Before the first prompt, the app is not in the System Settings list. | Yes |
| 27 | Media keys and Accessibility (§10.4) | The keys need no permission. | The app checks the Accessibility permission (with no prompt) before it sends a key. Without it, the command fails with `accessibility permission necessary`, the widget shows `Allow Accessibility to use the controls`, and the menu shows `Grant Accessibility Permission…` for a layout with a now-playing widget or a `media` action. | A test on the real system on 2026-12-10: macOS drops a media key from an app without the permission, and the app reported success. | Yes |

## Known limits

- **Denied permission dialog in Claude Code.** Claude Code sends no event when the user denies a dialog. The row stays in `needs-you` until the next prompt.
- **Late permission notification.** The `permission_prompt` notification comes about 6 s after the request. If the user approves before that, the late notification sets `needs-you` again until the next tool result.
- **Parallel tool calls.** Two parallel calls of the same tool, or a subagent that uses the pending tool, can end `needs-you` early.
- **Crash of Claude Code.** No `SessionEnd` comes. The row stays for at most 6 hours (the TTL).
- **Tombstones.** More than 1000 session ends in 60 s can let a late event bring back the row of an ended session.
- **Idle YouTube Music tab.** An open YouTube Music tab counts as "something plays", also when it is idle. A play key can then go out for an idle tab. If no player owns the media keys at that moment, macOS can start the Music app.
- **Media keys go to the current player.** The keys control the app that the system treats as the current player, which is not always the Chrome tab.
- **First match only.** With several YouTube tabs, the widget shows the first YouTube Music tab, else the first video tab, not the tab that plays.
- **Web widget processor use.** A heavy page runs at full speed in the visible panel.
- **A row tap selects the app, not the window.** The hook gives only the bundle identifier of the terminal. With some sessions in one terminal app, a tap cannot go to the window or the tab of one session.
- **Media keys need a stable signature.** macOS ties the Accessibility permission to the signature. An ad-hoc build can lose the permission at each build. The owner made the self-signed identity `Edge Dashboard Signing` on 2026-12-10; build with `CODESIGN_IDENTITY="Edge Dashboard Signing" make app`.
- **`edgectl media` and a slow Chrome.** The failure reply waits for one query. With a slow answer from Chrome, `edgectl` reports a timeout and not the cause.
- **Unused code.** The code for artwork, artist, progress and several sources stays for a later source. The Chrome source never reaches it.
- **Prompt from the socket.** `edgectl media toggle` can show the Automation prompt for Chrome one time.

## Manual checks

None of these ran in the build. Each needs a person, Chrome, a permission prompt or a second display.

Done by the owner on 2026-12-10, in the simulator, with a build that has the identity `Edge Dashboard Signing`: step 1 (the app starts, and the widgets of milestone 2 work), step 4 (the Automation prompt and the title), step 5 (play/pause, next and previous work for YouTube and for YouTube Music, with the Accessibility permission), and the first part of step 7 (a `core.web` widget shows its page). Also done on 2026-12-10, with a build from `main`: the hooks block (session rows show with their states), and a tap on a session row (Ghostty comes to the front when a different app is at the front). The song name shows for YouTube Music. Open: the web widget link tap and its return after 120 s, `Start at Login`, and a full work day.

1. Start the app (`make run`) and confirm that the widgets of milestone 2 still work.
2. Add the hooks block from `edgectl claude-hook --print-settings` to `~/.claude/settings.json`. Start a Claude Code session. Confirm a row with the states `working`, `needs-you`, `done`, and that the row goes away at the end of the session.
3. Tap a session row. Confirm that the terminal comes to the front. macOS can refuse this when the dashboard app is not the active app.
4. Open a YouTube Music tab in Chrome. Tap play/pause in the widget. Confirm the Automation prompt for Chrome, then the text `YouTube Music`.
5. Tap play/pause, next and previous. Confirm that Chrome reacts. This shows if media keys work without the Accessibility permission.
6. Close each YouTube tab. Confirm `Nothing plays in Chrome`, and that a tap does not start the Music app.
7. Add a `core.web` widget. Confirm the page, a tap on a link, no context menu on a long press, and the return to the configured page after 120 s on a different host.
8. Select `Start at Login` in the menu. Confirm the item in System Settings, General, Login Items. From `build/` the system can refuse it.
9. After a session row stays with no session, remove it with `edgectl state delete claude.session.<id>`.
10. Start the app two times at the same instant. Confirm that one instance runs.
11. Use the dashboard for a full work day, and note each moment where a session row shows the wrong state.
