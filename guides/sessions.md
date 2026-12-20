# Session feeds

[← Ledge](../README.md) · [Session inbox](#session-inbox) · [Claude Code sessions](#claude-code-sessions) · [Session pet](#session-pet)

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

Copy [codex-approval.py](../examples/codex-approval.py) to `~/.config/ledge/codex-approval.py`. Merge [codex-hooks.json](../examples/codex-hooks.json) into `~/.codex/hooks.json`. Adjust the Python 3 path if necessary. Review and trust the six entries with `/hooks` in Codex. Restart existing clients if necessary.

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

The hooks ship as a Claude Code plugin, `ledge`, in `claude-plugin/`. The repository root is a plugin marketplace with the same name. Neither the app nor `ledgectl` writes your Claude Code settings.

1. Install `ledgectl`. With Homebrew, `brew install --cask alanjose10/ledge/ledge` links it into the Homebrew `bin` folder. With a source build, run `make app` and `make install`, and keep the default `BINDIR` (`~/.local/bin`).
2. Add the marketplace and install the plugin. On a Mac with no copy of the repository, add the marketplace from GitHub:

   ```sh
   claude plugin marketplace add alanjose10/ledge
   claude plugin install ledge@ledge
   ```

   With a local clone, add the marketplace from its path instead:

   ```sh
   claude plugin marketplace add /path/to/this/repository
   claude plugin install ledge@ledge
   ```

   These commands add `extraKnownMarketplaces` and `enabledPlugins` to `~/.claude/settings.json`.
   If that file is a symlink, they write to the target file and leave the symlink in place.
   You can also add the two keys yourself, and Claude Code installs the plugin at the next session start:

   ```json
   {
     "extraKnownMarketplaces": {
       "ledge": {"source": {"source": "directory", "path": "/path/to/this/repository"}}
     },
     "enabledPlugins": {"ledge@ledge": true}
   }
   ```

3. If your settings still have `ledgectl claude-hook` entries from an older version, remove them.
   Claude Code doesn't merge a plugin hook with the same hook in your settings, so each event would run twice.
4. Start a new Claude Code session. `/plugin` shows `ledge` with 13 hooks.

With a local path, Claude Code reads the plugin straight from the repository and doesn't copy it, so a change to `claude-plugin/` takes effect at the next session start. With the GitHub marketplace, run `claude plugin marketplace update ledge` to get a newer version of the plugin.

Each hook entry runs `PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" ledgectl claude-hook 2>/dev/null || true` and has `"async": true`, so Claude Code doesn't wait for it. The hook looks for `ledgectl` in `~/.local/bin` first, so a source build with `make install` wins over a Homebrew install. Then it looks in `/opt/homebrew/bin` and `/usr/local/bin`, because a hook can get a short `PATH`, and last in the inherited `PATH`. While the binary is missing, for example during `make app`, the hook prints nothing and exits with `0`. `ledgectl claude-hook` never prints, always exits with `0`, and stops after 400 ms. When the app isn't running, the hook does nothing.

### What leaves the hook

`ledgectl claude-hook` reads the hook payload on stdin and sends only these eight fields to the app: `session_id`, `hook_event_name`, `cwd`, `tool_name`, `notification_type`, `message`, `session_title` and `source`. It cuts each field to a maximum length. If `session_id` or `hook_event_name` is empty, it sends nothing. It also sends the time and the bundle identifier of the terminal app.

In tmux (when `TMUX` and `TMUX_PANE` are set), it also runs `tmux display-message -p -t "$TMUX_PANE" '#S'` and sends the session name, up to 64 characters. That call has a limit of 150 ms, and if it fails or takes longer, the hook sends no name. If `tmux` isn't on `PATH`, the hook looks in `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`.

The prompt text, the tool input, the tool output and the transcript path never leave `ledgectl`.

Each session has the topic `claude.session.<id>`. The `claude.` namespace is reserved, and only `ledgectl claude-hook` writes these topics. `SessionEnd` removes the row, and a row with no event for 6 hours expires. If Claude Code crashes, no `SessionEnd` arrives and the row stays. To remove it, run `ledgectl state list claude.session` to find its topic, then `ledgectl state delete claude.session.<id>`.

### Known limits

- When you deny a permission dialog, Claude Code sends no event, so the row stays in `needs-you` until the next prompt.
- When Claude Code runs two calls of the same tool at once, the end of one call can clear `needs-you` while the dialog of the other call is still open.

## Session pet

`claude.pet` is a small pixel animal that shows the state of all your Claude Code sessions at a glance. It has no config. Use a 3×3 square or larger, or a wide tile of at least 4×2.

| Sessions | The animal | The line below |
|---|---|---|
| One or more need you | jumps, with an orange `!` | `1 needs you` |
| One or more work, none needs you | runs | `2 working` |
| None works, one or more are done | sits and blinks | `All done` |
| All idle, or no session | sleeps | `Asleep` |

A tap goes to the terminal of the first session that needs you, the same as a tap on its row. In the other states a tap does nothing. The line below the animal only has counts, never text from a session.
