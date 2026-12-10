# Milestone 3: Claude Code Sessions, Now Playing, Web Widget — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The dashboard shows the state of each Claude Code session, the track that plays with its controls, and a web page. The app starts at login.

**Architecture:** `EdgeCore` gets the pure parts: the Claude hook event and its state mapper, the `media` action, and the now-playing model with its source selection. `EdgeServices` gets the services with side effects: the session service behind the `claude-hook` socket operation, the now-playing service with one AppleScript backend for each music app, the login item control, and an instance lock. `EdgeWidgets` gets three widgets. `edgectl` gets the `claude-hook` and `media` commands.

**Tech Stack:** Swift 6 language mode, SwiftUI, AppKit, WebKit, ServiceManagement, `NSAppleScript`, POSIX `flock`, Swift Testing. No third-party packages.

**Spec:** `docs/edge-dashboard/specs/design.md` on `alan/design-docs` (§6.5, §9.2, §9.3, §10.4, §10.5, §10.6). Read also `docs/edge-dashboard/plans/handoff-m3.md` and `m2-deviations.md`.

**Code location:** the repository root, on a new branch `alan/m3-claude-music-web` made from `main`.

## Global Constraints

- All constraints of milestones 1 and 2 stay: tools version 6.0, `.macOS(.v15)`, no third-party packages, each public struct has a public memberwise `init`, no fixed pixel sizes in a widget (multiples of `context.metrics.unit`), tap-only widgets, zero build warnings.
- The panel never becomes key, and the panel never goes on the main display. No test and no check attaches the panel to the main display.
- Bundle identifier and log subsystem: `io.github.alanjose10.EdgeDashboard`.
- **Untrusted input.** Socket requests, state values, hook payloads, AppleScript results and web pages are untrusted. No such input can start a command, a keystroke, a shortcut, a URL open or an app launch. From the socket, only the `page` and `media` actions run.
- **Depth check before each decode** of untrusted JSON (`JSONDepth`). The existing request path does this; a new input path must do it too.
- **Never start a music app.** A backend sends a query or a command only when its app is in the list of applications in operation. Check this immediately before each AppleScript call.
- **AppleScript text is fixed.** No script text is built from state, from a socket request or from a result of an earlier script.
- **The app never edits Claude Code settings.** `edgectl` prints a block; the user adds it.
- **`edgectl claude-hook` never disturbs Claude Code:** exit code `0` always, no output on stdout or stderr, and it ends in less than 500 ms when the app does not run.
- Logs never contain state values, hook payload fields (prompt, message, tool input, folder path), track titles, URLs or bundle identifiers above the debug level. A failure log gets a fixed cause. New log categories: `claude`, `media`.
- Dates in JSON are numbers: seconds since 1970 (`EdgeJSON`).
- Tests never touch the real config folder or `~/.claude`, never run a real AppleScript, never register a real login item, never load a network page, never post a key event, and never open an app. Socket tests use short `mkdtemp` folders under `/tmp`.
- Implementers do not run `git add` or `git commit`. The controller session runs the tests and commits. Commit messages are imperative sentences with no prefix and no co-author lines.
- Code comments only for a reason that is not obvious. Put one plain line above each test, and above each block in an integration test, that says what it checks.
- Not in milestone 3: focus on the exact terminal tab; model, cost and context usage of a session; Apple Music artwork; a bridge between a web page and the host; the MediaRemote backend.

## Verified facts (Claude Code hooks reference, read 2026-12-10)

- Common input fields: `session_id`, `transcript_path`, `cwd`, `hook_event_name`, `permission_mode`, and in a subagent `agent_id` and `agent_type`.
- `SessionStart` has `source` and an optional `session_title`. `UserPromptSubmit` has `prompt` and an optional `session_title`.
- `PreToolUse`, `PostToolUse`, `PostToolUseFailure` have `tool_name` and `tool_use_id`. `PermissionRequest` has `tool_name` and no `tool_use_id`. `PermissionDenied` exists.
- `Notification` has `message`, an optional `title`, and `notification_type` with these values among others: `permission_prompt`, `idle_prompt`, `elicitation_dialog`, `elicitation_url_dialog`, `agent_needs_input`, `agent_completed`.
- `Elicitation` and `ElicitationResult` exist as events. `Stop` and `StopFailure` exist. `SessionEnd` has `reason`.
- A command hook entry accepts `"async": true`. Claude Code does not wait for it and does not apply `timeout` to it. Plain stdout of a hook becomes context on `SessionStart` and `UserPromptSubmit`, so the command must print nothing.
- Hooks for one event run in parallel, and no order is guaranteed between events.
- `PreToolUse` fires before `PermissionRequest` for the same tool. The `permission_prompt` notification fires only after about 6 s of waiting.
- `PermissionDenied` fires only for a denial by the auto-mode classifier. When the user denies a dialog, no `PermissionDenied` and no `PostToolUseFailure` fires, and an interrupt gives no `Stop`.
- Not confirmed: the behaviour at a crash of Claude Code.

## Review Focus

1. Two hook events of one session arrive in the wrong order (an old `PreToolUse` after `Stop`). The state stays `done`. (Task 2)
2. A late event arrives after `SessionEnd`. The session row does not come back. (Task 3)
3. A hook payload holds a 3 MB `tool_response` or deep `tool_input`. `edgectl claude-hook` still sends the event and exits with `0`. (Task 3)
4. The app does not run, or the socket is stale. `edgectl claude-hook` exits with `0` in less than 500 ms and prints nothing. (Task 3)
5. Neither music app is in operation. No AppleScript runs, the topic is absent, and no app starts. (Task 5)
6. A session value says that its terminal is an app that is not in operation. A tap on the row starts nothing. (Task 4)
7. A web page navigates to a `tel:`, `mailto:` or custom scheme URL, or opens a new window. Nothing opens outside the widget. (Task 8)
8. Two instances start at the same instant. Exactly one continues. (Task 1)

## File Structure

```
Sources/EdgeCore/
  ClaudeHook.swift          ClaudeHookEvent, ClaudeSessionState, ClaudeSession, ClaudeSessionMapper
  NowPlaying.swift          MediaCommand, MusicSource, NowPlayingInfo, NowPlayingSelector
  Action.swift              (modify) case media(MediaCommand)
  Protocol.swift            (modify) Request.claudeHook
  CLICommand.swift          (modify) claude-hook, media
Sources/EdgeServices/
  InstanceLock.swift        flock on a lock file
  ClaudeSessionService.swift
  NowPlayingService.swift   NowPlayingBackend protocol, the service, MediaControlling
  AppleScriptBackends.swift ScriptRunning, SpotifyBackend, AppleMusicBackend
  LoginItem.swift           LoginItemControlling, SystemLoginItem
  RequestHandler.swift  ActionRunner.swift  SocketServer.swift  EdgeLog.swift   (modify)
Sources/EdgeWidgets/
  ClaudeSessionsWidget.swift  NowPlayingWidget.swift  WebWidget.swift
  BuiltIns.swift  WidgetRegistry.swift   (modify)
Sources/edgectl/main.swift  (modify)
Sources/EdgeShell/          (modify) AppDelegate, StatusItemController
Resources/Info.plist  README.md   (modify)
```

---

### Task 1: Instance lock and three items from the milestone 2 review

**Files:**
- Create: `Sources/EdgeServices/InstanceLock.swift`
- Modify: `Sources/EdgeServices/SocketServer.swift`, `Sources/EdgeShell/AppDelegate.swift`
- Test: `Tests/EdgeServicesTests/InstanceLockTests.swift`; `SocketServerTests.swift` (modify)

**Interfaces — produces:**

```swift
public final class InstanceLock: Sendable {
    public enum Failure: Error, Sendable, Equatable { case held, system(Int32) }
    public static func acquire(directory: URL) throws -> InstanceLock   // open(directory/instance.lock, O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW, 0600) + flock(LOCK_EX|LOCK_NB)
    public func release()                                              // idempotent; the file stays
}
```

Rules.
- `EWOULDBLOCK` from `flock` is `.held`. The lock is held as long as the descriptor is open, so a crash frees it.
- `AppDelegate`: take the lock right after the config folder is prepared and before `StateService` is made. On `.held`: this is a second instance; terminate as the `.alreadyRunning` path does now, and touch no file. On `.system`, or when the folder could not be prepared: continue without a lock, as now. Keep the socket probe as a second check. Release the lock at the end of the quit path.
- `SocketServer`: a bound on the inbound requests of one connection. When 64 decoded requests wait for the handler, suspend the read source of that connection; resume it when 32 or fewer wait. Keep a `suspended` flag in the existing state `Mutex` of the connection, and make each suspend and resume decision under that lock: a second resume crashes libdispatch, and a cancel of a suspended source never runs its cancel handler. The close path resumes the source first if the flag is set.
- `AppDelegate`: the `SIGTERM` and `SIGINT` handler schedules `terminate` in the common run loop modes (`CFRunLoopPerformBlock` with `commonModes`, then `CFRunLoopWakeUp`), so a quit does not wait for an open menu.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct InstanceLockTests {
    // Checks that one folder gives one lock.
    @Test func secondAcquireIsHeld() throws { /* acquire; a second acquire in the same folder throws .held; the file has mode 0600 */ }
    // Checks that a release frees the lock.
    @Test func releaseFreesLock() throws { /* acquire, release, release again (no fault), acquire again succeeds */ }
    // Checks two simultaneous starts (Review Focus 8).
    @Test func raceGivesExactlyOneLock() async throws { /* 50 rounds: 8 tasks wait at a start barrier, call acquire on one new folder, and RETURN the lock object; the test keeps all results until the 8 ended; exactly 1 succeeded, 7 got .held */ }
    // Checks that a symlink at the lock path is refused.
    @Test func symlinkIsRefused() throws { /* instance.lock is a symlink to another file -> .system(ELOOP); the target is unchanged */ }
}
// SocketServerTests gains:
//   // Checks the inbound bound: a client that pipelines far more requests than the handler serves still gets every reply.
//   pipelinedRequestsAllGetReplies: a slow handler (10 ms each); the client writes 500 ping lines in one write, then reads 500 replies in order
//   // Checks a close while the read source is suspended.
//   closeWhileSuspendedFreesConnection: the same slow handler; the client writes 500 lines and closes at once; a new client gets ping in less than 2 s; server.stop() returns in less than 2 s
```

- [ ] **Step 2: Run `swift test --filter "InstanceLockTests|SocketServerTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the code.**
- [ ] **Step 4: Run the two suites 5 times in a row, then the full `swift test`.** Expected: all pass each time; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the instance lock and bound the inbound requests of a connection`.

---

### Task 2: `ClaudeSessionMapper`

**Files:**
- Create: `Sources/EdgeCore/ClaudeHook.swift`, `Tests/EdgeCoreTests/Fixtures/hooks/*.json` (13 files)
- Modify: `Package.swift` (test resources)
- Test: `Tests/EdgeCoreTests/ClaudeSessionMapperTests.swift`

**Interfaces — consumes:** `JSONValue`, `Topic`, `EdgeJSON`. **Produces:**

```swift
public struct ClaudeHookEvent: Sendable, Equatable, Codable {
    public var sessionID: String          // JSON keys are the hook names: session_id, cwd, hook_event_name,
    public var cwd: String?               // tool_name, notification_type, message, session_title, agent_id
    public var eventName: String
    public var toolName: String?
    public var notificationType: String?
    public var message: String?
    public var sessionTitle: String?
    public var agentID: String?
    /// Decodes only the eight fields above, straight from the bytes of a full hook payload. nil if the bytes are not a JSON object, or `session_id` or `hook_event_name` is absent or not a string.
    public static func extract(from payload: Data) -> ClaudeHookEvent?
}
public enum ClaudeSessionState: String, Sendable, Codable, CaseIterable { case needsYou = "needs-you", working, done, idle }
public struct ClaudeSession: Sendable, Equatable, Codable {
    public var sessionId: String; public var cwd: String?; public var project: String
    public var title: String?; public var state: ClaudeSessionState
    public var since: Date; public var at: Date
    public var message: String?; public var pendingTool: String?; public var terminal: String?
}
public enum ClaudeSessionMapper {
    public enum Outcome: Sendable, Equatable { case publish(ClaudeSession), delete, ignore }
    public static let ttl: TimeInterval = 21_600            // 6 h
    public static func topic(forSessionID id: String) -> Topic?
    public static func apply(_ event: ClaudeHookEvent, at: Date, terminal: String?, to current: ClaudeSession?) -> Outcome
}
```

Rules (§10.5, with the verified facts above).
- `ClaudeHookEvent.init(from:)` is written by hand: it reads the eight keys only, and it cuts `message`, `session_title`, `tool_name`, `notification_type` and `agent_id` to 300 characters, `cwd` to 1024 and `session_id` and `hook_event_name` to 200. So an event from the socket has the same bounds. `extract` calls `JSONDecoder().decode(ClaudeHookEvent.self, from:)` directly and never makes a `JSONValue`: a flat `Decodable` skips the other fields with no recursion in our code, so a deep `tool_input` cannot overflow the stack. `extract` first rejects bytes that `JSONDepth.maximum(in:)` reports as `Int.max` (not UTF-8).
- `topic`: lower case the id; replace each character outside `a-z0-9_-` with `-`; the result must be 1 to 100 characters, else `nil`. The topic is `claude.session.<result>`.
- `project` is the last path component of `cwd`, or `session` when `cwd` is absent or empty.
- **Order.** If `current` exists and `at < current.at`, the outcome is `.ignore`. An equal `at` is applied.
- **State table.** The first row that matches wins.

| `eventName` | Condition | New state |
|---|---|---|
| `SessionEnd` | — | outcome `.delete` (also when `current` is nil) |
| `SessionStart` | — | `idle` |
| `UserPromptSubmit` | — | `working` |
| `PreToolUse` | `toolName` is `AskUserQuestion`, and the state is not `needs-you` | `needs-you`, `pendingTool` = the tool name |
| `PreToolUse` | all other cases, and the state is not `needs-you` | `working` |
| `PermissionRequest` | — | `needs-you`, `pendingTool` = `toolName` |
| `Elicitation` | — | `needs-you`, `pendingTool` = nil |
| `Notification` | `notificationType` is `permission_prompt`, `elicitation_dialog`, `elicitation_url_dialog` or `agent_needs_input` | `needs-you`, `message` = the event message; `pendingTool` keeps its value if the state was `needs-you`, else nil |
| `Notification` | all other types | no state change |
| `PostToolUse`, `PostToolUseFailure`, `PermissionDenied`, `ElicitationResult` | the clear rule permits | `working` |
| `Stop`, `StopFailure` | — | `done` |
| all other events | — | no state change |

- **Clear rule.** When the current state is `needs-you`, only these events change it: `UserPromptSubmit`, `Stop`, `StopFailure`, `SessionEnd`, `ElicitationResult`, and a `PostToolUse`, `PostToolUseFailure` or `PermissionDenied` whose `toolName` equals `pendingTool` (or any of these three when `pendingTool` is nil). A `PreToolUse` never changes `needs-you`, also for the same tool: `at` is the start time of each `edgectl` process, so the `PreToolUse` of a tool can arrive some milliseconds after its `PermissionRequest`.
- Known limits, recorded for the deviations log: after a denial by the user, the row stays in `needs-you` until the next `UserPromptSubmit`; a late `permission_prompt` notification after an approval sets `needs-you` again until the next tool result; two parallel calls of one tool, and a subagent that uses the pending tool, can clear the state early.
- **A stored `at` in the future.** `apply` takes `now` through `at` only; the service (Task 3) handles a stored value whose `at` is too far ahead.
- "No state change" still gives `.publish` when `current` exists, with a new `at`, so the TTL starts again. With no `current`, "no state change" makes a session in the state `working`, except for a `Notification`, which gives `.ignore`.
- `since` changes only when the state changes. `message` is cleared when the state leaves `needs-you`. `pendingTool` is nil outside `needs-you`.
- `title` takes `sessionTitle` when the event has one, else it keeps its value. `cwd` and `project` follow the newest event that has a `cwd`. `terminal` takes the argument when it is not nil, else it keeps its value.
- An event with an `agentID` (a subagent) follows the same table.

- [ ] **Step 1: Write the failing tests.** A helper `ev(_ name:, tool:, type:, message:)` makes an event for the session `S1` with `cwd` `/Users/x/code/proj`. Times are `t0 + n` seconds.

```swift
@Suite struct ClaudeSessionMapperTests {
    @Test func extractKeepsOnlyKnownFields() {
        // a payload with session_id, cwd, hook_event_name "PreToolUse", tool_name "Bash", tool_input {command:"secret"}, prompt "secret", transcript_path -> the event has the 4 fields; encoding it gives no "tool_input", "prompt" or "transcript_path" key
        // no session_id -> nil; session_id 5 -> nil; a message of 500 characters is cut to 300; "[]", "nope", "" and UTF-16 bytes -> nil
        // a payload whose tool_input is nested 400 deep -> the event, with no crash (run this case inside a Task, on a pool thread)
    }
    @Test func topicNames() { /* "3F9A-b1" -> claude.session.3f9a-b1; "a b/c" -> claude.session.a-b-c; "" -> nil; 101 characters -> nil */ }
    @Test func lifecycle() {
        // nil + SessionStart -> idle, project "proj", since t0
        // + UserPromptSubmit t1 -> working, since t1;  + PreToolUse Bash t2 -> working, since t1 (unchanged), at t2
        // + Stop t3 -> done, since t3;  + SessionEnd t4 -> .delete
    }
    @Test func permissionFlow() {
        // working + PermissionRequest Bash -> needs-you, pendingTool "Bash"
        // + Notification permission_prompt "Claude needs your permission" -> needs-you, message set, pendingTool still "Bash", since unchanged
        // + PostToolUse Read -> still needs-you;  + PreToolUse Read -> still needs-you;  + PreToolUse Bash (same tool) -> still needs-you
        // + PostToolUse Bash -> working, message nil, pendingTool nil
    }
    @Test func classifierDenialClears() { /* needs-you(Bash) + PermissionDenied Bash -> working; + PermissionDenied Read -> still needs-you */ }
    @Test func askUserQuestionDoesNotReplacePendingTool() { /* needs-you(Bash) + PreToolUse AskUserQuestion -> still needs-you, pendingTool "Bash" */ }
    // One recorded payload for each event of ClaudeHookCLI's list (spec §13): the fixtures are JSON files under Tests/EdgeCoreTests/Fixtures/hooks/.
    @Test func recordedPayloadsMap() { /* for each fixture: extract succeeds, and apply on a `working` session gives the state of the table */ }
    @Test func notificationWithoutPendingToolClearsOnAnyToolResult() { /* working + Notification agent_needs_input -> needs-you, pendingTool nil; + PostToolUse Read -> working */ }
    @Test func askUserQuestion() { /* PreToolUse AskUserQuestion -> needs-you; PostToolUse AskUserQuestion -> working */ }
    @Test func elicitation() { /* Elicitation -> needs-you; ElicitationResult -> working */ }
    @Test func idlePromptDoesNotChangeDone() { /* done + Notification idle_prompt -> done, same since, new at */ }
    @Test func stopEndsNeedsYou() { /* needs-you + Stop -> done; needs-you + UserPromptSubmit -> working */ }
    // Review Focus 1.
    @Test func olderEventIsIgnored() { /* done at t5 + PreToolUse at t4 -> .ignore; + PreToolUse at t5 -> applied */ }
    @Test func unknownSessionIsCreated() { /* nil + PostToolUse -> working; nil + Notification idle_prompt -> .ignore; nil + SessionEnd -> .delete */ }
    @Test func titleProjectAndTerminal() {
        // session_title "Fix login" is kept by a later event with no title; a later cwd "/a/other" gives project "other"; no cwd -> "session"
        // terminal "com.example.term" is kept when a later call passes nil
    }
    @Test func unknownEventKeepsState() { /* working + "PostCompact" -> working with new at; done + "SubagentStop" -> done */ }
    @Test func sessionJSON() { /* encode with EdgeJSON: state "needs-you", since and at are numbers, nil fields are absent; round trip equal */ }
}
```

- [ ] **Step 2: Run `swift test --filter ClaudeSessionMapperTests`.** Expected: a build failure.
- [ ] **Step 3: Write `ClaudeHook.swift`.**
- [ ] **Step 4: Run the suite.** Expected: 17 tests pass. Add the fixtures folder to the test target resources in `Package.swift` (`.copy("Fixtures")`); write each fixture from the field lists under "Verified facts", with invented values.
- [ ] **Step 5: Controller commit:** `Add the Claude Code hook event and the session state mapper`.

---

### Task 3: The `claude-hook` operation and `edgectl claude-hook`

**Files:**
- Create: `Sources/EdgeServices/ClaudeSessionService.swift`
- Modify: `Sources/EdgeCore/StateStore.swift` (an atomic update), `Sources/EdgeCore/Protocol.swift`, `Sources/EdgeCore/CLICommand.swift`, `Sources/edgectl/main.swift`, `Sources/EdgeServices/RequestHandler.swift`, `Sources/EdgeServices/EdgeLog.swift` (categories `claude`, `media`), `Sources/EdgeShell/AppDelegate.swift` (the handler call site only), and each test that makes an `EdgeRequestHandler`
- Test: `Tests/EdgeServicesTests/ClaudeSessionServiceTests.swift`; `ProtocolTests.swift`, `CLICommandTests.swift`, `RequestHandlerTests.swift`, `EdgectlIntegrationTests.swift` (modify)

**Interfaces — consumes:** Task 2; `StateStore`; `SocketClient`. **Produces:**

```swift
// Request gets:  case claudeHook(event: ClaudeHookEvent, at: Date, terminal: String?)
//   wire: {"op":"claude-hook","event":{…},"at":1700000000.25,"terminal":"com.example.term"}   (terminal optional)
// StateStore gets one atomic read-decide-write method. The body runs inside the actor, with no suspension point.
public enum StateUpdate: Sendable { case keep, set(JSONValue, ttl: TimeInterval?), remove }
//   @discardableResult public func update(_ topic: Topic, _ body: @Sendable (StateEntry?) -> StateUpdate) throws -> StateUpdate   // same limits and events as publish and delete
public actor ClaudeSessionService {
    public init(store: StateStore, now: @escaping @Sendable () -> Date = { Date() })
    public func handle(_ event: ClaudeHookEvent, at: Date, terminal: String?) async
}
// EdgeRequestHandler.init(store:runner:reload:claude:)   — `claude: ClaudeSessionService`, no default value
// CLICommand gets:  case claudeHook, claudeHookPrintSettings, claudeHookIgnored
public enum ClaudeHookCLI {
    public static let events: [String]     // SessionStart, UserPromptSubmit, PreToolUse, PermissionRequest, PermissionDenied, PostToolUse,
                                           // PostToolUseFailure, Notification, Elicitation, ElicitationResult, Stop, StopFailure, SessionEnd
    public static func settingsBlock(executablePath: String) -> String        // pretty JSON, sorted keys
    public static func request(stdin: Data, now: Date, environment: [String: String]) -> Request?   // nil = send nothing
}
```

Service rules.
- **No suspension between read and write (Review Focus 1 and 2).** An actor method that awaits `store.get` and then `store.publish` lets a second `handle` run between them, and an older event then overwrites a newer state. So `handle` first does its own synchronous work (the topic, the `at` clamp, the tombstone check and the tombstone clean-up), and then makes ONE call to `store.update`, whose body decodes the current value, applies the mapper and returns the update. A `.delete` records the tombstone before that call.
- `handle`: get the topic from the mapper (`nil` → ignore). Clamp `at` to `now() + 5 s` at most. In the update body: decode the current value to a `ClaudeSession`; a value that does not decode, or whose `at` is later than `now() + 5 s` (a clock change, or a value that a different socket client wrote), counts as absent. Apply the mapper. `.publish` → publish the session as JSON with `ttl: ClaudeSessionMapper.ttl`. `.delete` → delete the topic and remember the end. `.ignore` → nothing.
- **Tombstone (Review Focus 2).** After a `.delete`, the service remembers the topic and the `at` of the end for 60 s. An event for that topic with an `at` that is not later than the end is ignored. An event with a later `at` is applied (the session continued). The service drops entries older than 60 s at each call, and it holds at most 1000 entries.
- A store error (for example `tooManyTopics`) is logged in `EdgeLog.claude` with a fixed cause. The reply to the client is `.ok` in all cases: a hook has no use for an error.
- The handler maps `Request.claudeHook` to `claude.handle` and replies `.ok`. `decodeRequest` gives `bad_request` when `event` does not decode or `at` is not a finite number.

`edgectl` rules.
- **Deadline.** Claude Code does not apply `timeout` to an async hook, so `edgectl` sets its own: the first statement of the `claude-hook` path starts a watchdog that calls `_exit(0)` after 400 ms (a `DispatchSource` timer on a global queue, or `alarm` with a handler that calls `_exit(0)`). A stdin that never closes can thus not keep the process.
- `edgectl claude-hook` reads all of stdin, at most 16 MiB (more → send nothing). `ClaudeHookCLI.request` calls `ClaudeHookEvent.extract(from: stdin)`. It makes no `JSONValue` of the payload, so a large or deep `tool_input` never reaches a recursive decode or the socket (Review Focus 3). `at` is `now`. `terminal` is the environment value `__CFBundleIdentifier` when it has 1 to 255 characters of `A-Za-z0-9.-`, else absent.
- The client timeout is 0.3 s. Every failure (no app, a timeout, bad stdin, an error reply) is silent. The exit code is `0` in all cases, and nothing goes to stdout or stderr (Review Focus 4). This also holds for bad arguments: `main.swift` looks at the first argument before the normal parse, and when it is `claude-hook`, every form other than exactly `claude-hook` and `claude-hook --print-settings` exits with `0` and no output.
- `edgectl claude-hook --print-settings` prints `settingsBlock` and exits with `0`. The block is `{"hooks": {<event>: [{"hooks": [{"type": "command", "command": "<path> claude-hook", "async": true, "timeout": 5}]}], …}}` with one key for each name in `events`. `<path>` is the path of the `edgectl` that runs, from `_NSGetExecutablePath` (argument 0 is a bare name when the shell found the tool through `PATH`). Claude Code runs the command with `sh -c`, so the path is always inside single quotes, and each `'` in it is written as `'\''`.
- A page of usage text for both forms goes into `CLICommand.usage`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ClaudeSessionServiceTests {
    // TestClock as in StateStoreTests. A helper reads the session of S1 from the store.
    @Test func eventsBecomeOneTopic() async { /* SessionStart, UserPromptSubmit -> claude.session.s1 holds state working; the entry has expiresAt = now + 21600 */ }
    @Test func parallelSessionsDoNotOverwrite() async { /* events for S1 and S2 -> two topics */ }
    @Test func sessionEndDeletes() async { /* the topic is gone */ }
    // Review Focus 2.
    @Test func lateEventAfterEndIsIgnored() async { /* SessionEnd at t10; PostToolUse at t9 -> no topic; UserPromptSubmit at t11 -> topic exists, working */ }
    // Review Focus 1 and 2 under concurrency.
    @Test func interleavedEventsKeepTheNewestState() async {
        // 200 rounds, each with a new session id: start Stop(at t5) and PreToolUse(at t4) in two tasks at one time -> the state is done in every round
        // 200 rounds: SessionEnd(at t5) and PostToolUse(at t4) at one time -> no topic in every round
    }
    @Test func storedFutureAtCountsAsAbsent() async { /* publish a session JSON with at = now + 1 day by hand; Stop at now -> state done, at = now */ }
    @Test func tombstoneExpires() async { /* SessionEnd at t10; clock +61 s; PostToolUse at t9 -> the topic exists (the entry was dropped) */ }
    @Test func futureAtIsClamped() async { /* at = now + 1 h -> the stored `at` is now + 5 s; a later real event is not ignored for an hour */ }
    @Test func badStoredValueCountsAsAbsent() async { /* publish claude.session.s1 = "junk"; Stop -> a valid session, state done */ }
    @Test func badSessionIDIsIgnored() async { /* an id of 200 characters -> no topic, no fault */ }
}
// ProtocolTests gains: claudeHookRoundTrip (with and without terminal; `at` is a number on the wire);
//   claudeHookBadRequests ({"op":"claude-hook"}; event with no session_id; at "x") -> bad_request
// RequestHandlerTests gains: claudeHookPublishesSession (.ok and the topic exists)
// CLICommandTests gains:
//   parsesClaudeHook: ["claude-hook"] -> .claudeHook; ["claude-hook","--print-settings"] -> .claudeHookPrintSettings; ["claude-hook","x"] and ["claude-hook","--print-settings","y"] -> .claudeHook is NOT returned and no usage error either: a case `.claudeHookIgnored` that main maps to exit 0 with no output
//   settingsBlockShape: parses as JSON; 13 event keys; each entry has type "command", async true, timeout 5; for the path /opt/edge ctl/it's/edgectl the command is '/opt/edge ctl/it'\''s/edgectl' claude-hook
//   requestFromPayload: a payload with a 3 MB tool_response string and tool_input nested 400 deep -> a request whose encoded line is below 2 KB (run inside a Task)
//   requestRejectsBadInput: "" , "nope", "[]", a payload with no session_id -> nil
//   terminalFromEnvironment: "com.mitchellh.ghostty" kept; "bad id!" dropped; absent -> nil
// EdgectlIntegrationTests gains:
//   // Checks one hook through the real binary.
//   claudeHookPublishes: stdin = a SessionStart payload; exit 0, stdout and stderr empty; the store has claude.session.<id> with state idle
//   // Checks a hook with no server (Review Focus 4).
//   claudeHookWithNoServerIsSilent: EDGE_SOCKET to an absent path -> exit 0 in less than 500 ms, no output
//   // Checks bad stdin.
//   claudeHookBadInputIsSilent: stdin "nope" -> exit 0, no output, no topic; the argument form `claude-hook x` -> exit 0, no output
//   // Checks the deadline.
//   claudeHookWithOpenStdinEnds: stdin is a pipe that the test never closes -> the process exits with 0 in less than 1 s
// StateStoreTests gains: updateIsAtomicAndSendsEvents (set, keep, remove; limits apply; a subscriber gets .set and .removed; keep sends nothing and does not change revision)
//   // Checks the settings block.
//   printSettings: stdout parses as JSON with the key "hooks"; exit 0
```

- [ ] **Step 2: Run the five suites.** Expected: a build failure.
- [ ] **Step 3: Write the code.** In `AppDelegate`, make one `ClaudeSessionService(store:)` and pass it to the handler.
- [ ] **Step 4: Run the changed suites 3 times in a row, then the full `swift test`.** Expected: all pass; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the claude-hook operation and the edgectl claude-hook command`.

---

### Task 4: The `claude.sessions` widget

**Files:**
- Create: `Sources/EdgeWidgets/ClaudeSessionsWidget.swift`
- Modify: `Sources/EdgeWidgets/BuiltIns.swift`, `Sources/EdgeWidgets/WidgetRegistry.swift` (`WidgetContext`), `Sources/EdgeWidgets/GridView.swift`, `Sources/EdgeShell/AppDelegate.swift`, and the tests that make a `WidgetContext`
- Test: `Tests/EdgeWidgetsTests/ClaudeSessionsWidgetTests.swift`

**Interfaces — consumes:** Task 2; `TopicGroupObserver`; `WidgetTheme`. **Produces:**

```swift
@MainActor public protocol AppActivating: AnyObject { func activateRunningApp(bundleID: String) }   // in EdgeWidgets
// WidgetContext gets:  public let apps: (any AppActivating)?      // GridView and makeView pass it through
public enum ClaudeSessionsWidget: BuiltInWidget {     // "claude.sessions", SizeRule.fixed([4×2, 4×4, 6×4])
    public struct Config { public init() }           // no fields; unknown fields are ignored
    struct Row: Equatable, Identifiable { var id: String; var project: String; var title: String?; var state: ClaudeSessionState; var since: Date; var message: String?; var terminal: String? }
    static func rows(from entries: [StateEntry]) -> [Row]
    static func needsYouCount(_ rows: [Row]) -> Int
    static func elapsedText(since: Date, now: Date) -> String
}
```

Rules (§10.5).
- The widget observes the pattern `claude.session.*` with a `TopicGroupObserver`.
- `rows`: decode each entry value to a `ClaudeSession`; skip a value that does not decode. Order: `needs-you`, `working`, `done`, `idle`; inside one state the oldest `since` first; then by id.
- `elapsedText`: below 60 s `"<n>s"`; below 60 min `"<n>m"`; else `"<h>h <m>m"`; a negative time is `"0s"`.
- Header: `Claude Code` and, when the count is above 0, a capsule with the `needs-you` count. Each row: a state dot, the project name, the title or the message dimmed (the message wins in `needs-you`), and the elapsed time on the right. A `needs-you` row has a filled highlight in the warning color. State colors: `needs-you` orange, `working` the accent color, `done` green, `idle` grey.
- The time text updates from a `TimelineView(.periodic(from:by: 1))` for the rows only. Rows that do not fit: reuse `StatusListWidget.visibleRows`. With no session the widget shows `No sessions`, dimmed.
- **Tap (Review Focus 6).** A tap on a row with a `terminal` calls `context.apps?.activateRunningApp(bundleID:)`. The implementation in `EdgeShell` looks for the bundle identifier in `NSWorkspace.shared.runningApplications` and calls `activate()` on the first match. It never starts an app and never opens a URL or a path. A row with no terminal does nothing on a tap. The system can refuse an activation from an app that is not active; that is accepted, and it is a manual check.
- The terminal value comes from untrusted state. It is used only as a key for that lookup.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ClaudeSessionsWidgetTests {
    @Test func rowsAreSortedByStateThenAge() { /* idle(t1), working(t5), needs-you(t9), working(t2), done(t3) -> needs-you, working t2, working t5, done, idle */ }
    @Test func badValuesAreSkipped() { /* an entry with value "junk" and one with state "weird" are not in the rows */ }
    @Test func needsYouCount() { /* 2 of 5 */ }
    @Test func elapsedText() { /* 0 -> "0s"; 59 -> "59s"; 60 -> "1m"; 3599 -> "59m"; 3600 -> "1h 0m"; 7325 -> "2h 2m"; -5 -> "0s" */ }
    @Test func isRegisteredWithFixedSizes() { /* allows 4×2, 4×4, 6×4; not 3×2, not 5×2 */ }
    // Review Focus 6: the widget passes the bundle identifier to the activator and to nothing else.
    @MainActor @Test func tapUsesOnlyTheActivator() { /* a fake AppActivating records "com.example.term"; a fake ActionDispatching records no call */ }
}
```

- [ ] **Step 2: Run `swift test --filter ClaudeSessionsWidgetTests`.** Expected: a build failure.
- [ ] **Step 3: Write the code.** Put the tap handling in a function that a test can call without a view.
- [ ] **Step 4: Run the full `swift test` and `swift build`.** Expected: all pass; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the Claude Code sessions widget`.

---

### Task 5: The `media` action and the now-playing service

**Files:**
- Create: `Sources/EdgeCore/NowPlaying.swift`, `Sources/EdgeServices/NowPlayingService.swift`
- Modify: `Sources/EdgeCore/Action.swift`, `Sources/EdgeCore/CLICommand.swift`, `Sources/edgectl/main.swift`, `Sources/EdgeServices/ActionRunner.swift`, `Sources/EdgeShell/AppDelegate.swift` (the `ActionRunner` call site), and each test that makes an `ActionRunner` or expects `media` to be `.unsupported` (`Tests/EdgeWidgetsTests/ButtonWidgetTests.swift` and the `multi` case in `ActionDecodeTests.swift` use `media` for the unsupported example; move them to the kind `calendar`)
- Test: `Tests/EdgeCoreTests/NowPlayingTests.swift`, `Tests/EdgeServicesTests/NowPlayingServiceTests.swift`; `ActionDecodeTests.swift`, `ActionRunnerTests.swift`, `CLICommandTests.swift`, `EdgectlIntegrationTests.swift` (modify)

**Interfaces — produces:**

```swift
// EdgeCore
public enum MediaCommand: String, Sendable, Codable, CaseIterable { case toggle, next, previous }
public enum MusicSource: String, Sendable, Codable, CaseIterable { case spotify, music }
public struct NowPlayingInfo: Sendable, Equatable, Codable {
    public var source: MusicSource; public var playing: Bool
    public var title: String?; public var artist: String?; public var album: String?
    public var artworkUrl: String?; public var duration: Double?; public var position: Double?
    public var positionAt: Date?; public var permission: String?      // "denied" or absent
    public func position(at now: Date) -> Double?                      // advances while playing; clamped to 0…duration
}
public enum NowPlayingSelector {
    /// `lastChanged` is the source whose info changed last. nil when `infos` is empty.
    public static func active(_ infos: [MusicSource: NowPlayingInfo], lastChanged: MusicSource?) -> MusicSource?
}
// Action gets:  case media(MediaCommand)        {"kind":"media","command":"toggle"}
// CLICommand gets:  case media(MediaCommand)     edgectl media toggle|next|previous

// EdgeServices
public enum BackendResult: Sendable, Equatable { case notRunning, info(NowPlayingInfo), permissionDenied, failed }
public protocol NowPlayingBackend: Sendable {
    var source: MusicSource { get }
    func query() async -> BackendResult
    func send(_ command: MediaCommand) async -> Bool      // false when the app does not run or the command failed
}
public protocol MediaControlling: Sendable { func send(_ command: MediaCommand) async throws }
public actor NowPlayingService: MediaControlling {
    public static let topic: Topic                         // core.now-playing
    public init(store: StateStore, backends: [any NowPlayingBackend], interval: Duration = .seconds(5), now: @escaping @Sendable () -> Date = { Date() })
    public func start()                                    // starts the poll task; twice does nothing
    public func stop() async
    public func refresh() async                            // one query round and one publish or delete
    public func send(_ command: MediaCommand) async throws // to the active source; then refresh
}
// ActionRunner.init(workspace:keys:commands:media:pages:) — `media: any MediaControlling`, no default value
```

Rules (§10.4, §9.3).
- Action decode: a `command` that is absent or not one of the three is a decode error. The kind string is `media`. Unknown kinds stay `.unsupported`.
- Origin rule: from `.socket`, `page` and `media` run. All other kinds, also a `multi` of allowed kinds, stay `forbidden`.
- `NowPlayingSelector.active`: the one source that plays. If two play or none plays: `lastChanged` when it is in `infos`, else the first of `MusicSource.allCases` that is in `infos`.
- `refresh`: query each backend. `.notRunning` and `.failed` remove that source from the table. `.permissionDenied` stores an info with `playing: false` and `permission: "denied"`. `.info` stores it. A source is "changed" when its info differs from the stored one in a field other than `position` and `positionAt`. Then select the active source. Publish its info to `core.now-playing` when the value differs from the last published one in a field other than `positionAt`, or when the position moved against the expected position by more than 2 s. Delete the topic when no source is in the table and the topic exists (Review Focus 5).
- The service writes to the store directly, so the reserved namespace check of the socket does not apply to it.
- **One refresh at a time.** `refresh` awaits the backends, so the actor is reentrant there. Keep a flag: a `refresh` call while one is in flight returns at once (the poll skips that round), and the one that runs reads and writes the table only after its awaits ended, in one synchronous section.
- `send`: with no active source, throw the fixed cause `nothing plays`. A backend that returns `false` gives the fixed cause `media failed`. After a success, wait 300 ms and call `refresh`.
- The poll task calls `refresh` at each `interval`. A backend decides by itself that its app does not run; the service never asks the system.
- Each `String` field of an info is cut to 300 characters before the publish (`artworkUrl` to 2048).
- `edgectl media <command>` sends `{"kind":"media","command":…}` as an `action` request. Output and exit codes follow `page`.

- [ ] **Step 1: Write the failing tests.** `FakeBackend` is a class with a lock: a settable `result`, a list of commands it got, and a count of queries.

```swift
@Suite struct NowPlayingTests {
    @Test func selector() {
        // spotify plays, music paused -> spotify; both play, lastChanged music -> music; none plays, lastChanged spotify -> spotify
        // both play, lastChanged nil -> spotify; empty -> nil; only music (paused) -> music
    }
    @Test func positionAdvancesWhilePlaying() { /* position 42.5 at t0, playing, duration 215: at t0+10 -> 52.5; at t0+1000 -> 215; paused -> 42.5; no position -> nil */ }
    @Test func infoJSON() { /* positionAt is a number; nil fields are absent; source "spotify"; round trip equal */ }
}
@Suite struct NowPlayingServiceTests {
    @Test func publishesActiveSource() async { /* spotify .info(playing) -> core.now-playing has source spotify and the title */ }
    // Review Focus 5.
    @Test func nothingRunsMeansNoTopic() async { /* both .notRunning -> no topic; then spotify .info -> topic; then .notRunning -> the topic is deleted */ }
    @Test func permissionDeniedIsShown() async { /* music .permissionDenied -> the value has permission "denied", playing false */ }
    @Test func unchangedInfoIsNotPublishedAgain() async { /* two refreshes with the same info and a position that advanced by the real time -> store.revision is the same */ }
    @Test func seekIsPublished() async { /* the position jumps by 30 s -> a new publish */ }
    @Test func lastChangedWinsWhenBothPlay() async { /* both play; the music title changes -> the topic shows music */ }
    @Test func sendGoesToActiveSource() async throws { /* spotify active: send(.next) -> only the spotify fake got .next; a refresh followed (query count +1) */ }
    @Test func sendWithNothingActiveThrows() async { /* both .notRunning -> throws; no fake got a command */ }
    @Test func pollRefreshes() async { /* interval 50 ms; start; the fake result changes; the topic follows in less than 1 s; stop() ends the task */ }
    @Test func longTextIsCut() async { /* a title of 1000 characters is 300 in the store */ }
    @Test func overlappingRefreshesDoNotInterleave() async { /* a fake backend that waits 100 ms in query; two refresh calls at one time -> the query count is 1 */ }
}
// ActionDecodeTests: media decodes for each command; {"kind":"media"} and command "stop" are decode errors; the unsupported example moves to the kind "calendar"
// ActionRunnerTests (FakeMedia records commands and can throw): mediaGoesToController; mediaFailureIsFixedCause;
//   socketCanRunPageAndMedia; socketStillCannotRunOtherKinds (open-url, shell, keystroke, multi of [page, media] -> .forbidden)
// CLICommandTests: ["media","toggle"] -> .media(.toggle); ["media"], ["media","stop"] -> usage errors
// EdgectlIntegrationTests: // Checks the media command through the real binary.  mediaRuns: exit 0 and the fake controller got .next
```

- [ ] **Step 2: Run the changed suites.** Expected: a build failure.
- [ ] **Step 3: Write the code.** In `AppDelegate`, pass a `NowPlayingService(store:backends: [])` to the runner for now; Task 6 adds the real backends.
- [ ] **Step 4: Run the changed suites 3 times in a row, then the full `swift test`.** Expected: all pass; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the media action and the now-playing service`.

---

### Task 6 — REVISED on 2026-12-10: the Chrome browser backend

> The owner uses YouTube Music and YouTube in Google Chrome tabs, and neither Spotify nor Apple Music. This task builds ONE backend, `ChromeBackend`: a fixed AppleScript reads the host and the title of the first `music.youtube.com` tab (else the first YouTube video tab), and the commands go out as system media keys. It gives no play state, no artwork, no artist and no position. The script runner, the automation check and the rule "the poll never shows the permission prompt" stay as below. The text below this note is the original Spotify and Music task; it is kept for reference and is NOT built. The brief that the implementer used is recorded in `m3-deviations.md` at the end of the milestone.
> Tasks 7 and 9 change with it: the widget shows the title and three controls, with a neutral play/pause icon when `playing` is absent; the README names Chrome.

#### Original text (not built)

##### Task 6 (original): The AppleScript backends

**Files:**
- Create: `Sources/EdgeServices/AppleScriptBackends.swift`
- Modify: `Resources/Info.plist` (`NSAppleEventsUsageDescription`: `Edge Dashboard reads the current track from Spotify and Music and sends play, pause, next and previous.`)
- Test: `Tests/EdgeServicesTests/AppleScriptBackendTests.swift`

**Interfaces — consumes:** Task 5. **Produces:**

```swift
public enum ScriptResult: Sendable, Equatable { case text(String), permissionDenied, failed }
public protocol ScriptRunning: Sendable { func run(_ source: String) async -> ScriptResult }
public protocol RunningAppChecking: Sendable { func isRunning(bundleID: String) async -> Bool }
public struct SystemScriptRunner: ScriptRunning { public init() }          // NSAppleScript on one dedicated serial queue, never the main thread
public enum AutomationPermission: Sendable, Equatable { case granted, denied, notDetermined, notRunning, unknown }
public protocol AutomationChecking: Sendable { func permission(bundleID: String) async -> AutomationPermission }
public struct SystemAutomation: AutomationChecking { public init() }      // AEDeterminePermissionToAutomateTarget(…, askUserIfNeeded: false), off the main thread
// Both backend initializers also take `automation: any AutomationChecking = SystemAutomation()`.
public struct SystemRunningApps: RunningAppChecking { public init() }      // NSWorkspace.shared.runningApplications
public struct SpotifyBackend: NowPlayingBackend {       // bundle com.spotify.client
    public init(scripts: any ScriptRunning = SystemScriptRunner(), apps: any RunningAppChecking = SystemRunningApps(), now: @escaping @Sendable () -> Date = { Date() })
}
public struct AppleMusicBackend: NowPlayingBackend {    // bundle com.apple.Music
    public init(scripts: any ScriptRunning = SystemScriptRunner(), apps: any RunningAppChecking = SystemRunningApps(), now: @escaping @Sendable () -> Date = { Date() })
}
enum ScriptOutput { static func parse(_ text: String, source: MusicSource, at: Date) -> NowPlayingInfo? }
```

Rules (§10.4).
- **Never start an app (Review Focus 5).** `query` and `send` call `apps.isRunning` first. When it is false they return `.notRunning` or `false`, and no script runs. Each script also starts with `if application id "<bundle id>" is running then`, as a second guard.
- The scripts are constants in the file. Each query script is inside `with timeout of 2 seconds`. It returns one line of fields with the separator character U+001F: `state`, `title`, `artist`, `album`, `duration`, `position`, `artwork`. A stopped player with no track returns only the state.
  - Spotify: `player state as string`; `name`, `artist`, `album`, `duration` (milliseconds) and `artwork url` of `current track`; `player position` (seconds).
  - Music: `player state as string`; `name`, `artist`, `album`, `duration` (seconds) of `current track`; `player position`. The artwork field is empty.
  - Commands: `playpause`, `next track`, `previous track`, in `tell application id "<bundle id>"`.
- `ScriptOutput.parse`: `playing` is true only for the state `playing`. Spotify duration is divided by 1000. A number field accepts `.` and `,` as the decimal mark. An `artwork` value is kept only when it starts with `https://`. A line with fewer than 1 field, or more than 7, gives `nil` (→ `.failed`). Empty fields become nil.
- **Not on the main thread.** The first Apple Event to an app shows the Automation prompt, and the call blocks until the user answers; `with timeout` does not limit that wait. On the main thread this would freeze the panel, the menu and the quit path. So `SystemScriptRunner` owns one serial `DispatchQueue`; each script is compiled and run on that queue and bridged with a continuation. The runner runs one script at a time.
- **Permission before a query.** `query` calls `automation.permission` after the running check: `.denied` → `.permissionDenied` with no script; `.notRunning` → `.notRunning`; `.notDetermined` → `.permissionDenied` with no script, so the poll never shows the system prompt by itself. `send` (a user action) runs its script also when the permission is `.notDetermined`; this is the moment the prompt shows. `SystemAutomation` maps the status `0` to `.granted`, `-1743` to `.denied`, `-1744` to `.notDetermined`, `-600` to `.notRunning`, other values to `.unknown` (handled as `.granted`: the script result then decides).
- `SystemScriptRunner`: run `NSAppleScript(source:).executeAndReturnError` on that queue. The error number `-1743` (`errAEEventNotPermitted`) is `.permissionDenied`. Any other error is `.failed`. A result with no string value is `.failed`. Log a failure in `EdgeLog.media` with the error number only.
- Distributed notifications are not in this task; the 5 s poll is the refresh (see the deviations log at the end).

- [ ] **Step 1: Write the failing tests.** `FakeScripts` records each script source and returns a set result. `FakeApps` returns a set value.

```swift
@Suite struct AppleScriptBackendTests {
    // Review Focus 5.
    @Test func closedAppRunsNoScript() async { /* apps false: query -> .notRunning, send -> false; FakeScripts got 0 calls (both backends) */ }
    @Test func spotifyQueryParses() async {
        // "playing␟Song␟Artist␟Album␟215000␟42.5␟https://i.scdn.co/image/x" -> info(spotify, playing, Song, Artist, Album, artwork, duration 215, position 42.5, positionAt = now)
    }
    @Test func musicQueryParses() async { /* "paused␟Song␟Artist␟Album␟215.3␟10,5␟" -> playing false, duration 215.3, position 10.5, artwork nil */ }
    @Test func stoppedPlayer() async { /* "stopped" -> info with playing false and no title */ }
    @Test func artworkMustBeHTTPS() async { /* "http://x", "file:///etc/passwd", "javascript:1" -> artworkUrl nil */ }
    @Test func permissionAndFailure() async { /* .permissionDenied -> .permissionDenied; .failed -> .failed; text "" -> .failed; 9 fields -> .failed */ }
    @Test func commandsUseFixedScripts() async { /* send(.toggle) -> the script contains "playpause" and the bundle id, and no text from an earlier query result (a title "\" & (do shell script \"x\")" in an earlier result never appears in a later script) */ }
    @Test func everyScriptGuardsOnRunning() { /* each of the 8 script constants contains `is running` and `application id "` */ }
    @Test func pollNeverTriggersThePrompt() async { /* FakeAutomation .notDetermined: query -> .permissionDenied and FakeScripts got 0 calls; send(.toggle) -> the script ran */ }
    @Test func deniedPermissionRunsNoScript() async { /* FakeAutomation .denied: query -> .permissionDenied, 0 script calls */ }
}
```

No test runs a real script.

- [ ] **Step 2: Run `swift test --filter AppleScriptBackendTests`.** Expected: a build failure.
- [ ] **Step 3: Write the code.** In `AppDelegate`, give the service `[SpotifyBackend(), AppleMusicBackend()]`.
- [ ] **Step 4: Run the full `swift test`, `swift build`, `make app`, and `plutil -lint Resources/Info.plist`.** Expected: all pass; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the Spotify and Music backends`.

---

### Task 7: The `core.now-playing` widget

**Files:**
- Create: `Sources/EdgeWidgets/NowPlayingWidget.swift`
- Modify: `Sources/EdgeWidgets/BuiltIns.swift`
- Test: `Tests/EdgeWidgetsTests/NowPlayingWidgetTests.swift`

**Interfaces — consumes:** Task 5 (`NowPlayingInfo`, `MediaCommand`, `Action.media`); `TopicObserver`. **Produces:**

```swift
public enum NowPlayingWidget: BuiltInWidget {        // "core.now-playing", SizeRule.fixed([4×2, 5×2, 6×4])
    public struct Config { public init() }
    enum Content: Equatable { case idle, permissionNeeded(MusicSource), track(NowPlayingInfo) }
    static func content(from value: JSONValue?) -> Content
    static func timeText(_ seconds: Double) -> String            // "0:42", "3:35", "1:02:05"
    static func artworkURL(_ info: NowPlayingInfo) -> URL?        // https only, a host is necessary
}
```

Rules (§10.4).
- The widget observes `core.now-playing`. No value, or a value that does not decode → `.idle` (`Nothing plays`, dimmed). `permission == "denied"` → `.permissionNeeded`: the text `Allow Edge Dashboard to control <Spotify|Music>` and one `Allow` button that sends `Action.media(.toggle)`. That user action shows the system prompt when the permission is not decided yet; when it is denied, the text adds `in System Settings, Privacy & Security, Automation`.
- `.track`: the artwork (or a music note symbol on the tile color), the title, the artist, a position bar with the two time texts, and three buttons: previous, play or pause (from `playing`), next. Each button sends `Action.media` through `context.actions`.
- The position bar advances from a `TimelineView(.periodic(from:by: 1))` with `info.position(at:)`. The bar is absent when the duration is absent or 0.
- The artwork loads with `AsyncImage` from `artworkURL` only. In 4×2 and 5×2 the artwork is a square on the left; in 6×4 it is larger, with the text and controls beside it.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct NowPlayingWidgetTests {
    @Test func content() { /* nil -> .idle; "junk" -> .idle; {source:"music",playing:false,permission:"denied"} -> .permissionNeeded(.music); a full value -> .track */ }
    @Test func timeText() { /* 0 -> "0:00"; 42.9 -> "0:42"; 215 -> "3:35"; 3725 -> "1:02:05"; -3 -> "0:00"; .nan -> "0:00" */ }
    @Test func artworkURL() { /* "https://i.scdn.co/image/x" -> URL; "http://x/y", "file:///x", "https://", "" , nil -> nil */ }
    @Test func isRegisteredWithFixedSizes() { /* allows 4×2, 5×2, 6×4; not 3×2, not 4×4 */ }
    @MainActor @Test func buttonsSendMediaActions() { /* a fake ActionDispatching gets .media(.previous), .media(.toggle), .media(.next) from the three handlers */ }
}
```

- [ ] **Step 2: Run `swift test --filter NowPlayingWidgetTests`.** Expected: a build failure.
- [ ] **Step 3: Write the code.**
- [ ] **Step 4: Run the full `swift test` and `swift build`.** Expected: all pass; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the now-playing widget`.

---

### Task 8: The `core.web` widget

**Files:**
- Create: `Sources/EdgeWidgets/WebWidget.swift`
- Modify: `Sources/EdgeWidgets/BuiltIns.swift`
- Test: `Tests/EdgeWidgetsTests/WebWidgetTests.swift`

**Interfaces — produces:**

```swift
public enum WebWidget: BuiltInWidget {               // "core.web", SizeRule.atLeast(2×1)
    public struct Config { public var url: URL; public var refreshSeconds: Double?; public var zoom: Double }
    enum NavigationKind { case mainFrame, subframe, newWindow }
    static func allows(_ url: URL?, kind: NavigationKind, config: URL) -> Bool
    static func isIgnoredLoadError(_ error: NSError) -> Bool
}
```

Rules (§10.6).
- Config decode: `url` is necessary, with the scheme `https`, `http` or `file` (lower case compare) and, for the first two, a host. `refreshSeconds`, when present, is from 5 to 86 400. `zoom` is from 0.25 to 4, default 1. Any other value is a decode error, so the widget is an error tile.
- The web view is a small `WKWebView` subclass whose `acceptsFirstMouse(for:)` returns `true`, because the panel is never key and a first click would be lost.
- The view is an `NSViewRepresentable` around that web view with `WKWebsiteDataStore.default()`. `pageZoom` is `zoom`. `allowsBackForwardNavigationGestures`, `allowsMagnification` and link preview are off. The web view is made one time for each widget instance.
- **Navigation policy (Review Focus 7).** `allows`: a main frame or subframe navigation to `https`, `http`, `about` or `data` is allowed in a subframe; in the main frame only `https` and `http`, and, when the config URL is a file URL, a `file` URL inside the folder of the config file (compare standardized paths, with the folder path and a final `/` as the prefix). A new window is never allowed: `createWebViewWith` returns `nil` and does not load the URL elsewhere. The delegate cancels every navigation that `allows` rejects, and it never calls `NSWorkspace`.
- A `file` URL loads with `loadFileURL(_:allowingReadAccessTo:)` for the folder of the file only.
- The delegate ignores JavaScript alert, confirm and prompt panels (it calls the completion handler at once), denies media capture and other permission requests, and cancels each download.
- The delegate ignores the error codes `NSURLErrorCancelled` (-999) and WebKit 102 (a load that a newer navigation or the policy cancelled); they are not failures.
- A failed load of the main frame shows an overlay on the tile color with `Page not available` and a `Retry` button that loads the config URL again. A successful load removes the overlay. With `refreshSeconds`, the view loads the config URL again at that interval while it exists.
- No message handler and no injected script exist: the page has no bridge to the host.
- Log a failed load in `EdgeLog.layout` with the error code only, never the URL.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct WebWidgetTests {
    @Test func configDecodes() { /* {"url":"https://example.com/x"} -> zoom 1, refresh nil; with refreshSeconds 60 and zoom 1.5; "HTTPS://Example.com" is accepted; "file:///Users/x/page.html" is accepted */ }
    @Test func configRejects() {
        // no url; "example.com"; "ftp://x"; "javascript:alert(1)"; "https://"; refreshSeconds 1 and 100000; zoom 0 and 9; url 5
    }
    // Review Focus 7.
    @Test func navigationPolicy() {
        // web config: main frame https and http -> true; main frame tel:, mailto:, file:, custom:, javascript:, data:, nil -> false
        // subframe https, about:blank, data: -> true; subframe tel:, file: -> false
        // newWindow with any URL -> false
        // file config /Users/x/site/page.html: main frame file:///Users/x/site/other.html -> true; file:///Users/x/site/../.ssh/id -> false; file:///etc/passwd -> false; file:///Users/x/site2/a.html -> false
    }
    @Test func isRegistered() { /* allows 2×1 and 8×4; not 1×1 */ }
}
```

No test loads a page.

- [ ] **Step 2: Run `swift test --filter WebWidgetTests`.** Expected: a build failure.
- [ ] **Step 3: Write the code.** `allows` needs the config URL; the signature is `allows(_ url: URL?, kind: NavigationKind, config: URL) -> Bool`, and the tests use it. Add `isIgnoredLoadError(_ error: NSError) -> Bool` with a test for -999, 102 and one real failure.
- [ ] **Step 4: Run the full `swift test` and `swift build`.** Expected: all pass; 0 warnings.
- [ ] **Step 5: Controller commit:** `Add the web widget`.

---

### Task 9: Start at login, app wiring, README, and the end-to-end check

**Files:**
- Create: `Sources/EdgeServices/LoginItem.swift`
- Modify: `Sources/EdgeShell/AppDelegate.swift`, `Sources/EdgeShell/StatusItemController.swift`, `README.md`
- Test: `Tests/EdgeServicesTests/LoginItemTests.swift`

**Interfaces — produces:**

```swift
public enum LoginItemState: Sendable, Equatable { case enabled, disabled, needsApproval, unavailable }
public protocol LoginItemControlling: Sendable {
    var state: LoginItemState { get }
    func setEnabled(_ enabled: Bool) throws
}
public struct SystemLoginItem: LoginItemControlling { public init() }     // SMAppService.mainApp
public enum LoginItemMenu {
    public static func title(for state: LoginItemState) -> String        // "Start at Login", or "Start at Login (Approve in System Settings)"
    public static func isChecked(_ state: LoginItemState) -> Bool         // enabled and needsApproval
    public static func isAvailable(_ state: LoginItemState) -> Bool       // false for unavailable
}
```

Rules.
- `SystemLoginItem.state` maps `SMAppService.Status`: `.enabled` → `enabled`; `.requiresApproval` → `needsApproval`; `.notRegistered` and `.notFound` → `disabled` (some systems report `.notFound` before the first `register()`). `unavailable` is the state after a `register()` call that threw; the app keeps that in memory until the next start. `setEnabled` calls `register()` or `unregister()`.
- Menu: the item `Start at Login` goes before `Quit` (§6.5). The app reads the state each time the menu opens. A click toggles it. A thrown error is logged with a fixed cause, and the item shows the state that the system reports after the call.
- Wiring: `ClaudeSessionService` (Task 3) and `NowPlayingService` with the two backends. Start the now-playing service after the socket; stop it in the quit path before the state is saved. `AppActivating` is implemented in `EdgeShell` as Task 4 says. `registerBuiltIns` registers the three new widgets before the first layout load.
- A second instance and the degraded mode (no config folder) start no now-playing service.

README, new sections in short plain sentences:
- **Claude Code sessions:** what the widget shows; `edgectl claude-hook --print-settings` and where the block goes (`~/.claude/settings.json`, merged into an existing `hooks` object by the user); the layout snippet; the states; the fact that only eight fields of a hook payload leave `edgectl`, and that the prompt text and tool input do not.
- **Now playing:** the layout snippet; the Automation prompt and where to allow it; the fact that the app never starts a music app; `edgectl media toggle|next|previous` and the `media` action.
- **Web widget:** the config fields with their ranges; no keyboard input, so no login; the navigation limits.
- **Start at login:** the menu item; the app must be in a stable place (for example `/Applications`), and a build in `build/` registers that path.
- **Security:** update the list: the socket runs `page` and `media`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct LoginItemTests {
    @Test func menuText() { /* enabled -> "Start at Login", checked, available; disabled -> not checked; needsApproval -> the long title, checked; unavailable -> not available */ }
}
```

No test calls `SMAppService`.

- [ ] **Step 2: Write the code and the docs.**
- [ ] **Step 3: Run `make test`, `make app`, `codesign --verify --deep --strict build/EdgeDashboard.app`.** Expected: all pass; 0 warnings.
- [ ] **Step 4: Check the app end to end with no person at the screen.** First run `pgrep -x EdgeDashboard`; if a process exists that you did not start, do not continue, and report it. Then run `pgrep -x Spotify` and `pgrep -x Music`: if either finds a process, do NOT start the app (a query to a music app in operation can lead to a system permission dialog); report it and do only the checks that need no app. Start the built binary, keep its pid, and stop it at the end with `kill -TERM <pid>` only. Use the bundled `edgectl` with the real socket.
  - `edgectl ping` prints `ok`.
  - Pipe a `SessionStart` payload with the session id `m3-check` to `edgectl claude-hook`: exit `0`, no output; `edgectl state get claude.session.m3-check` shows the state `idle`. Then `UserPromptSubmit`, `PermissionRequest` (tool `Bash`), `PostToolUse` (tool `Bash`), `Stop`: the states are `working`, `needs-you`, `working`, `done`. Then `SessionEnd`: `state get` exits with `1` and `not_found`.
  - `edgectl claude-hook --print-settings` prints JSON that `python3 -m json.tool` accepts.
  - `edgectl media toggle` exits with `1` and `action_failed`. Confirm after it that neither music app started.
  - `edgectl state get core.now-playing` exits with `1` and `not_found` when no music app is in operation.
  - Start the binary a second time: it exits by itself in less than 3 s, and the first instance still answers `ping`.
  - Stop the app. `edge.sock` is gone, `instance.lock` can stay, and `layout.json` is byte-identical to its state before the check.
  - Do not click, do not send key events, do not toggle Start at Login, and do not change `~/.claude`.
- [ ] **Step 5: Record the checks that need a person:** the sessions widget with real Claude Code sessions for a work day, with notes on rows that stay in `needs-you` too long or leave it too early; a tap on a row that brings the terminal to the front (the system can refuse the activation; record the result); the now-playing widget with Spotify and with Music, the Automation prompt, the three controls, and a denied permission; a closed music app that stays closed; the web widget with a page, a page that fails, and a link that opens a new window, and a click in the page on the panel of a second display; Start at Login from a copy in `/Applications`.
- [ ] **Step 6: Controller commit:** `Wire the Claude Code sessions, now playing, the web widget and start at login`.

---

## After the last task

- Write `m3-deviations.md` and `handoff-m4.md` on `alan/design-docs`. Known from the plan: `positionAt`, `since` and `at` are seconds since 1970, not ISO 8601 (§10.4, §10.5); the service polls each 5 s and does not observe distributed notifications; `edgectl` sends eight fields of a hook payload, not the full payload; a row tap activates only an app that is in operation; `Elicitation`, `ElicitationResult` and `StopFailure` are in the state table; the media commands are `toggle`, `next`, `previous`; the wire field of `claude-hook` is `event`, not `payload`; `at` is in seconds (§9.4); `edgectl claude-hook` has a deadline of 400 ms and a client timeout of 300 ms (§9.5); an instance lock comes before the socket probe (§9.4); `edgectl` sends one environment value, `terminal` (§10.5); AppleScript runs on a serial queue and the poll never causes the Automation prompt (§10.4); the known limits of the clear rule from Task 2.
- Update the spec in place for these points, with one dated line in the decision log.
- Milestone 4 (touch) needs the hardware.
