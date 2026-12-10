# Milestone 2: State and Actions — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A script publishes state with `edgectl`, a widget shows it, and a button sends a keystroke or runs a command.

**Architecture:** `EdgeCore` gets the `StateStore` actor, the socket protocol types, a blocking socket client, the key chord parser and the new action cases. `EdgeServices` gets the state persistence, the socket server, the request handler and the executors for keystrokes and commands. `EdgeWidgets` gets state observers, three generic topic widgets and the live state of the button. A new executable, `edgectl`, is a thin client. `EdgeShell` wires them and makes the simulator a panel that does not activate the app.

**Tech Stack:** Swift 6 language mode, SwiftUI, AppKit, POSIX sockets, CoreGraphics events, `Process`, Swift Testing. No third-party packages. No Network framework.

**Spec:** `docs/edge-dashboard/specs/design.md` on `alan/design-docs`. Read also `docs/edge-dashboard/plans/handoff-m2.md` and `m1-deviations.md`.

**Code location:** the repository root, on a new branch `alan/m2-state-actions` made from `main`.

## Global Constraints

- All constraints of milestone 1 stay: tools version 6.0, `.macOS(.v15)`, no third-party packages, `EdgeCore` imports Foundation and CoreGraphics only, each public struct has a public memberwise `init`, no fixed pixel sizes in a widget, tap-only widgets, zero build warnings.
- The panel never becomes key, and the panel never goes on the main display. No test and no check attaches the panel to the main display.
- Bundle identifier and log subsystem: `io.github.alanjose10.EdgeDashboard`. Config folder: `~/Library/Application Support/EdgeDashboard/`, mode `0700`.
- Socket: `edge.sock` in the config folder, mode `0600`. State file: `state.json` in the config folder, mode `0600`.
- Protocol version `1`. One JSON object on each line, UTF-8, at most `1_048_576` bytes for each line.
- State limits: a value is at most `262_144` bytes as JSON text; at most `1000` topics; a topic name is at most `128` characters.
- All dates in JSON (socket and `state.json`) are numbers: seconds since 1970. Use the one shared encoder and decoder of Task 1 for them.
- From the socket, only the `page` action runs (§9.3). Socket clients cannot write the `core.` namespace.
- Logs never contain state values, key chords, command text, command output, paths, URLs or bundle identifiers above the debug level. A failure log gets a cause with no field value.
- Tests never touch the real config folder, never post a real key event, never run a real shortcut, and never open an app. A test that needs a socket uses a new short temporary folder; a socket path is at most 103 bytes.
- Implementers do not run `git add` or `git commit`. The controller session runs the tests and commits. Commit messages are imperative sentences with no prefix and no co-author lines.
- Code comments only for a reason that is not obvious. Put one plain line above each test, and above each block in an integration test, that says what it checks.
- Not in milestone 2: the `media` action (it stays `.unsupported` until milestone 3), the `claude-hook` operation, `core.now-playing`, `claude.sessions`, `core.web`, start at login.

## Review Focus

1. Two `edgectl publish` processes run at the same instant. Both values are stored. (Task 6)
2. A client connects and sends nothing, or disconnects in the middle of a line. The server still serves other clients and closes the descriptor. (Task 5)
3. A subscriber stops reading while many values are published. Other clients still get replies in less than 1 s. (Task 5)
4. `state.json` holds text that is not JSON, or holds expired entries. The app starts; the bad file is renamed to `state.json.bad`; expired entries are gone. (Task 2)
5. A stale `edge.sock` from a crash exists at start. The app removes it and starts. A second instance exits. (Task 5)
6. A shell command never ends. The runner stops it at the timeout and the action fails. (Task 8)
7. A key chord text is hostile: empty, `cmd+`, `cmd+cmd+a`, `a+b`. The config is a decode error and the button is an error tile. (Task 7)

## File Structure

```
Sources/EdgeCore/
  EdgeJSON.swift           shared encoder and decoder (dates as seconds since 1970)
  StateStore.swift         Topic, TopicPattern, StateEntry, StateChange, StateError, StateStore
  Protocol.swift           Request, RequestEnvelope, Reply, ServerMessage, ProtocolError, ErrorCode, WireCodec
  LineBuffer.swift         line framing with the size limit
  SocketClient.swift       blocking Unix socket client
  KeyChord.swift           key chord model and parser
  Action.swift             (modify) keystroke, shortcut, shell, multi
  CLICommand.swift         edgectl argument parser
Sources/EdgeServices/
  StateService.swift       load, save and expiry for a StateStore
  SocketServer.swift       listener, connections, one-instance check
  RequestHandler.swift     EdgeRequestHandler: requests to store, runner and reload
  ActionRunner.swift       (modify) new kinds, multi
  KeystrokeExecutor.swift  KeystrokePosting, SystemKeystrokes, KeyCodeMap, AccessibilityPermission
  CommandExecutor.swift    CommandRunning, SystemCommands
  LayoutStore.swift        (modify) mode 0700 on a folder that exists
Sources/EdgeWidgets/
  StateObserver.swift      TopicObserver, TopicGroupObserver
  WidgetRegistry.swift     (modify) WidgetContext.state
  TextWidget.swift  ProgressWidget.swift  StatusListWidget.swift
  ButtonWidget.swift       (modify) stateTopic
  BuiltIns.swift           (modify)
Sources/edgectl/main.swift
Sources/EdgeShell/         (modify) AppDelegate, SimulatorWindow, StatusItemController
Package.swift  Makefile  scripts/make-app.sh  README.md   (modify)
```

---

### Task 1: `StateStore`

**Files:**
- Create: `Sources/EdgeCore/EdgeJSON.swift`, `Sources/EdgeCore/StateStore.swift`
- Modify: `Sources/EdgeCore/JSONValue.swift` (`decode(_:)` uses `EdgeJSON.encoder()` and `EdgeJSON.decoder()`, so a date inside a value keeps the seconds form)
- Test: `Tests/EdgeCoreTests/StateStoreTests.swift`

**Interfaces — consumes:** `JSONValue`. **Produces:**

```swift
public enum EdgeJSON {
    public static func encoder() -> JSONEncoder   // .secondsSince1970, [.sortedKeys, .withoutEscapingSlashes]
    public static func decoder() -> JSONDecoder   // .secondsSince1970
}
public struct Topic: Sendable, Hashable, Codable, CustomStringConvertible {   // Codable as one string
    public let name: String
    public init?(_ name: String)
}
public enum TopicPattern: Sendable, Hashable {
    case exact(Topic), prefix(String), all
    public init?(_ text: String)             // "a.b" exact; "a.b.*" prefix "a.b."; "*" all
    public func matches(_ topic: Topic) -> Bool
}
public struct StateEntry: Sendable, Equatable, Codable {
    public var topic: Topic; public var value: JSONValue
    public var updatedAt: Date; public var expiresAt: Date?
}
public enum StateChange: Sendable, Equatable { case set(StateEntry), removed(Topic) }
public enum StateError: Error, Sendable, Equatable { case tooLarge, tooManyTopics, invalidTTL }
public actor StateStore {
    public static let maxValueBytes = 262_144
    public static let maxTopics = 1000
    public init(now: @escaping @Sendable () -> Date = { Date() }, initial: [StateEntry] = [])   // drops expired entries
    public func publish(_ topic: Topic, _ value: JSONValue, ttl: TimeInterval? = nil) throws   // throws StateError
    @discardableResult public func delete(_ topic: Topic) -> Bool
    public func get(_ topic: Topic) -> StateEntry?
    public func list(prefix: String?) -> [StateEntry]                  // sorted by topic name
    public func subscribe(_ pattern: TopicPattern) -> AsyncStream<StateChange>
    @discardableResult public func expireDue() -> Date?                // removes due entries; returns the next expiry
    public func snapshot() -> [StateEntry]                             // sorted by topic name
    public var revision: Int { get }                                   // +1 for each publish, delete and expiry
}
```

Rules (§9.1).
- A topic name is 1 to 128 characters: segments of `[a-z0-9_-]+` with one dot between them. No empty segment.
- `publish` measures the value as `EdgeJSON.encoder()` output. Above the limit: `.tooLarge`. A new topic when 1000 exist: `.tooManyTopics`. A `ttl` that is not above 0: `.invalidTTL`. A publish replaces the value and the TTL; with `ttl == nil` the entry has no expiry.
- `get`, `list`, `snapshot` and `publish` first remove due entries, as `expireDue` does. An entry is due when `expiresAt <= now()`.
- `subscribe` first sends `.set` for each current entry that matches, in topic order, then each later change that matches. The stream uses `.bufferingNewest(256)`. When the stream ends, the store drops the subscriber.
- An expiry and a delete send `.removed`. A delete of an absent topic sends nothing and returns `false`.

- [ ] **Step 1: Write the failing tests.** `TestClock` is a small `@unchecked Sendable` class with a lock and `var now: Date`. A helper `collect(_ stream:, count:)` reads `count` changes with a 2 s timeout.

```swift
@Suite struct StateStoreTests {
    @Test func topicNames() {
        // valid: "a", "build.status", "claude.session.3f9a_x-1"
        // nil: "", ".a", "a.", "a..b", "A.b", "a b", "a.*", a name of 129 characters
    }
    @Test func patterns() {
        // "a.b" matches a.b only; "a.b.*" matches a.b.c and a.b.c.d, not a.b and not a.bc; "*" matches all
        // nil: "", "a.*.b", "*.a", "a.b*"
    }
    @Test func publishGetDelete() async throws { /* get returns value and updatedAt == clock; delete true then false; get nil */ }
    @Test func listIsSortedAndFiltered() async throws { /* b.x, a.y, a.x -> list(nil) a.x,a.y,b.x; list("a.") a.x,a.y */ }
    @Test func ttlExpiry() async throws {
        // publish ttl 10 at t0; at t0+9 get != nil; at t0+10 get == nil
        // expireDue at t0+10 returns nil; with a second entry ttl 30 it returns t0+30
    }
    @Test func republishClearsTTL() async throws { /* ttl 10, then publish with nil; at t0+60 still there */ }
    @Test func limits() async throws {
        // a string value of 262_200 characters -> StateError.tooLarge
        // 1000 topics ok; topic 1001 -> .tooManyTopics; a publish to an existing topic still works
        // ttl 0 and ttl -1 -> .invalidTTL
    }
    @Test func subscribeSendsCurrentThenChanges() async throws {
        // a.x exists; subscribe "a.*" -> .set(a.x); publish a.y -> .set(a.y); publish b.z -> nothing; delete a.x -> .removed(a.x)
    }
    @Test func expirySendsRemoved() async throws { /* subscriber gets .removed after the clock moves and expireDue runs */ }
    @Test func initialEntriesDropExpired() async throws { /* init with one expired and one live entry: snapshot has only the live one; revision is 0; a new subscriber gets .set for it */ }
    @Test func revisionCounts() async throws { /* 0; publish 1; delete 2; delete of absent topic stays 2 */ }
    @Test func entryJSONUsesSeconds() throws {
        // encode with EdgeJSON: "updatedAt" is a number equal to timeIntervalSince1970; round trip equal
        // JSONValue.decode(StateEntry.self) of that object gives the same date
    }
}
```

- [ ] **Step 2: Run `swift test --filter StateStoreTests`.** Expected: a build failure.
- [ ] **Step 3: Write the two files and change `JSONValue.decode`.** Remove a subscriber in the stream's `onTermination` through a task that calls back into the actor.
- [ ] **Step 4: Run the suite and the full `swift test`.** Expected: 12 tests pass, and no older test fails.
- [ ] **Step 5: Controller commit:** `Add the state store`.

---

### Task 2: `StateService`

**Files:**
- Create: `Sources/EdgeServices/StateService.swift`
- Modify: `Sources/EdgeServices/EdgeLog.swift` (add the categories `state`, `socket`)
- Test: `Tests/EdgeServicesTests/StateServiceTests.swift`

**Interfaces — consumes:** Task 1. **Produces:**

```swift
public final class StateService: Sendable {
    public let store: StateStore
    public init(directory: URL, writeDelay: Duration = .seconds(1))   // loads state.json now, synchronously, and makes the store with it
    public var fileURL: URL { get }      // directory/state.json
    public func start() async            // starts the save task and the expiry task
    public func stop() async             // cancel the tasks, then save one time if the revision changed
}
```

Rules (§9.1).
- The file is a JSON array of `StateEntry`, written with `EdgeJSON.encoder()`, atomic, mode `0600`.
- The load is in `init`, before any subscriber or socket client exists, so no restored value is lost and no early publish is replaced. `init` with no file: empty store. With a file that does not decode: rename it to `state.json.bad` (replace an older `.bad` file), log the cause in `EdgeLog.state`, empty store.
- The save task writes at most `writeDelay` after a change, and one write covers a burst.
- The expiry task removes an entry no later than 100 ms after its expiry time. It must not poll: it sleeps until the next expiry and wakes when a change gives an earlier one.
- `start` twice does nothing the second time. `stop` then `start` is not supported.

- [ ] **Step 1: Write the failing tests.** Each test uses a new temporary folder and `writeDelay: .milliseconds(50)`. A helper `waitUntil(timeout: 2 s, _ condition)` checks a condition each 10 ms.

```swift
@Suite(.serialized) struct StateServiceTests {
    // Checks a start with no file.
    @Test func startsEmpty() async throws { /* list is empty; no file is written before a change */ }
    // Checks that restored values are there before start.
    @Test func valuesExistBeforeStart() async throws { /* write a file; init; get gives the value with no start() call */ }
    // Checks that a change reaches the file.
    @Test func savesAfterChange() async throws {
        // publish a.x; waitUntil the file decodes to 1 entry with that value; the file mode is 0600
    }
    // Checks that a new service restores the file.
    @Test func restoresFromFile() async throws { /* service 1 publish + stop; service 2 start; get a.x has the value */ }
    // Checks that stop saves a change that the delay still holds.
    @Test func stopFlushes() async throws { /* writeDelay 10 s; publish; stop; the file has the entry */ }
    // Checks that expired entries do not come back.
    @Test func dropsExpiredAtLoad() async throws { /* write a file with expiresAt in the past and one live entry; start; only the live one */ }
    // Checks a file that is not JSON (Review Focus 4).
    @Test func badFileIsSetAside() async throws {
        // state.json = "{ nope"; start; list is empty; state.json.bad exists with the old text; a publish then saves a good file
    }
    // Checks that a TTL removes the entry in real time.
    @Test func ttlRemovesEntry() async throws {
        // subscribe "a.*"; publish a.x ttl 0.2; expect .set then .removed in less than 1 s
    }
    // Checks that a burst gives few writes.
    @Test func burstIsCoalesced() async throws { /* 50 publishes in a loop; after 300 ms the file has 50 entries; the file's write count is not asserted */ }
}
```

- [ ] **Step 2: Run `swift test --filter StateServiceTests`.** Expected: a build failure.
- [ ] **Step 3: Write `StateService`.**
- [ ] **Step 4: Run the suite 5 times in a row.** Expected: 9 tests pass each time.
- [ ] **Step 5: Controller commit:** `Add the state service with persistence and expiry`.

---

### Task 3: Protocol types and line framing

**Files:**
- Create: `Sources/EdgeCore/Protocol.swift`, `Sources/EdgeCore/LineBuffer.swift`
- Test: `Tests/EdgeCoreTests/ProtocolTests.swift`, `Tests/EdgeCoreTests/LineBufferTests.swift`

**Interfaces — consumes:** Task 1. **Produces:**

```swift
public enum EdgeProtocol { public static let version = 1; public static let maxLineBytes = 1_048_576 }
public enum ErrorCode: String, Sendable, Codable {
    case badRequest = "bad_request", unknownOp = "unknown_op", invalidTopic = "invalid_topic"
    case reservedTopic = "reserved_topic", tooLarge = "too_large", forbidden
    case notFound = "not_found", actionFailed = "action_failed"
}
public struct ProtocolError: Error, Sendable, Equatable, Codable { public var code: ErrorCode; public var message: String }
public enum Request: Sendable, Equatable {
    case ping
    case publish(topic: String, value: JSONValue, ttl: Double?)
    case delete(topic: String), get(topic: String), list(prefix: String?)
    case subscribe(pattern: String)
    case action(JSONValue)
    case reload
}
public struct RequestEnvelope: Sendable, Equatable { public var id: JSONValue?; public var request: Request }
public enum Reply: Sendable, Equatable {
    case ok, version(Int), entry(StateEntry), entries([StateEntry]), failure(ProtocolError)
}
public enum ServerMessage: Sendable, Equatable { case reply(id: JSONValue?, Reply), event(StateChange) }
public enum WireCodec {
    // Each encode returns one line that ends with "\n".
    public static func encode(_ request: Request, id: JSONValue?) -> Data
    public static func encode(_ reply: Reply, id: JSONValue?) -> Data
    public static func encode(_ event: StateChange) -> Data
    public static func decodeRequest(_ line: Data) -> Result<RequestEnvelope, ProtocolError>
    public static func decodeServerMessage(_ line: Data) throws -> ServerMessage
}
public struct LineBuffer: Sendable {
    public enum Overflow: Error, Sendable { case lineTooLong }
    public init(maxLineBytes: Int = EdgeProtocol.maxLineBytes)
    public mutating func append(_ data: Data) throws -> [Data]   // complete lines without "\n"; empty lines are skipped
}
```

Wire format (§9.4).
- Request: `{"id":1,"op":"publish","topic":"a.b","value":{…},"ttl":600}`. The `op` strings are `ping`, `publish`, `delete`, `get`, `list`, `subscribe`, `action`, `reload`. `list` has an optional `prefix`. `subscribe` has `pattern`. `action` has `action`.
- Reply: `{"id":1,"ok":true}`; for `version`: plus `"version":1`; for `entry`: plus `"entry":{…}`; for `entries`: plus `"entries":[…]`; for a failure: `{"id":1,"ok":false,"error":{"code":"…","message":"…"}}`. `id` is absent when the request had none.
- Event: `{"event":"set","entry":{…}}` or `{"event":"removed","topic":"a.b"}`.
- `decodeRequest` errors: not a JSON object, or no string `op`, or a field that is absent or has the wrong type → `bad_request`; an `op` that is not in the list → `unknown_op`. `id` is kept as it came, of any JSON type.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct ProtocolTests {
    @Test func requestRoundTrip() throws { /* each of the 8 requests: encode then decodeRequest gives the same envelope, with id 7 and with no id */ }
    @Test func requestWireShape() throws {
        // encode(.publish(topic:"a.b", value:.number(1), ttl:600), id:.number(1)) parses to a JSON object with
        // op "publish", topic "a.b", value 1, ttl 600, id 1; the line ends with "\n" and holds no other "\n"
    }
    @Test func badRequests() {
        // "[]", "nope", "{}", {"op":5}, {"op":"publish","topic":"a"} (no value), {"op":"get"}, {"op":"publish","topic":1,"value":1} -> bad_request
        // {"op":"dance"} -> unknown_op
    }
    @Test func replyRoundTrip() throws { /* each Reply case through encode and decodeServerMessage, with and without id */ }
    @Test func failureWireShape() throws { /* ok false; error.code "not_found"; error.message kept */ }
    @Test func eventRoundTrip() throws { /* .set(entry) and .removed(topic) */ }
    @Test func entryDatesAreSecondsOnTheWire() throws { /* the line of .entry(e) parses to JSON where entry.updatedAt is a number equal to e.updatedAt.timeIntervalSince1970 */ }
}
@Suite struct LineBufferTests {
    @Test func splitsLines() throws { /* "a\nb\n" -> ["a","b"]; "a" then "b\nc" -> [] then ["ab"]; "\n\n" -> [] */ }
    @Test func keepsPartialLine() throws { /* "abc" -> []; then "\n" -> ["abc"] */ }
    @Test func rejectsLongLine() { /* maxLineBytes 8: "123456789" throws; "12345678\n" is fine */ }
    @Test func handlesUTF8SplitAcrossChunks() throws { /* a 4-byte character split in two appends comes out whole */ }
}
```

- [ ] **Step 2: Run `swift test --filter "ProtocolTests|LineBufferTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the two files.** Build each line through `JSONValue` and `EdgeJSON.encoder()`, so no line holds a raw newline.
- [ ] **Step 4: Run the suites.** Expected: 11 tests pass.
- [ ] **Step 5: Controller commit:** `Add the socket protocol types and the line buffer`.

---

### Task 4: `SocketClient`

**Files:**
- Create: `Sources/EdgeCore/SocketClient.swift`
- Test: `Tests/EdgeCoreTests/SocketClientTests.swift`

**Interfaces — consumes:** Task 3. **Produces:**

```swift
public enum SocketClientError: Error, Sendable, Equatable {
    case notRunning            // no socket file, or nothing accepts
    case pathTooLong
    case timedOut
    case closed                // the server closed the connection
    case system(Int32)         // errno
    case badMessage(String)
}
public final class SocketClient: @unchecked Sendable {   // blocking; use from one thread at a time
    public init(path: String, timeout: TimeInterval) throws      // connects; timeout covers connect and each read and write
    public func send(_ request: Request, id: JSONValue?) throws
    public func readMessage() throws -> ServerMessage            // blocks for one line
    public func request(_ request: Request) throws -> Reply      // send with a new numeric id, then read until the reply with that id
    public func setReadTimeout(_ timeout: TimeInterval) throws   // 0 = no limit; `state watch` uses it after its reply
    public func close()
}
```

Rules. `AF_UNIX`, `SOCK_STREAM`. A path above 103 bytes: `.pathTooLong`. `ENOENT` and `ECONNREFUSED` on connect: `.notRunning`. Set `SO_NOSIGPIPE`. Set `SO_RCVTIMEO` and `SO_SNDTIMEO` from `timeout`; a timeout of 0 means no limit. `EAGAIN` on a read or a write: `.timedOut`. `request` skips events and replies with a different id.

- [ ] **Step 1: Write the failing tests.** The tests use a small in-test server: a POSIX listener on a temporary path, run on a thread, that accepts one connection and runs a closure with the descriptor.

```swift
@Suite(.serialized) struct SocketClientTests {
    // Checks the error for an absent socket file.
    @Test func absentSocketIsNotRunning() { /* init throws .notRunning */ }
    // Checks the error for a file that nothing listens on.
    @Test func staleSocketIsNotRunning() throws { /* bind then close without unlink -> .notRunning */ }
    // Checks the path limit.
    @Test func longPathIsRejected() { /* a path of 120 bytes -> .pathTooLong */ }
    // Checks one request and its reply.
    @Test func requestGetsReply() throws { /* server reads one line, asserts it decodes to .ping, writes a version reply with the same id; client gets .version(1) */ }
    // Checks that request skips events.
    @Test func requestSkipsEvents() throws { /* server writes an event line, then the reply; client returns the reply */ }
    // Checks the read timeout.
    @Test func readTimesOut() throws { /* server never answers; timeout 0.2 -> .timedOut in less than 1 s */ }
    // Checks the error when the server closes.
    @Test func serverCloseIsReported() throws { /* server closes after accept -> readMessage throws .closed */ }
    // Checks a changed read timeout.
    @Test func readTimeoutCanChange() throws { /* timeout 0.2, then setReadTimeout(0); the server answers after 0.6 s; the read gets the reply */ }
}
```

- [ ] **Step 2: Run `swift test --filter SocketClientTests`.** Expected: a build failure.
- [ ] **Step 3: Write `SocketClient`.**
- [ ] **Step 4: Run the suite 5 times in a row.** Expected: 8 tests pass each time.
- [ ] **Step 5: Controller commit:** `Add the blocking socket client`.

---

### Task 5: `SocketServer` and `EdgeRequestHandler`

**Files:**
- Create: `Sources/EdgeServices/SocketServer.swift`, `Sources/EdgeServices/RequestHandler.swift`
- Test: `Tests/EdgeServicesTests/SocketServerTests.swift`, `Tests/EdgeServicesTests/RequestHandlerTests.swift`

**Interfaces — consumes:** Tasks 1, 3, 4; `ActionRunner.run(_:origin:)`; `Action` (decode from `JSONValue` with `JSONValue.decode`). **Produces:**

```swift
public protocol RequestHandling: Sendable {
    func handle(_ request: Request) async -> Reply                 // never called with .subscribe
    func subscribe(pattern: String) async -> Result<AsyncStream<StateChange>, ProtocolError>
}
public final class SocketServer: @unchecked Sendable {
    public enum StartError: Error, Sendable, Equatable { case alreadyRunning, pathTooLong, system(Int32) }
    public init(path: String, handler: any RequestHandling)
    public func start() throws      // throws StartError
    public func stop()              // closes the listener and all connections; removes the socket file only if this server bound it
}
public struct EdgeRequestHandler: RequestHandling {
    public init(store: StateStore, runner: ActionRunner, reload: @escaping @Sendable () -> Void)
}
```

Server rules (§9.4).
- `start`: a path above 103 bytes → `.pathTooLong`. Try to connect to the path. If the connection succeeds → `.alreadyRunning`, and the file stays. Else remove the file, bind, set mode `0600`, listen.
- Each connection reads lines with a `LineBuffer` and handles its requests in order. A line that does not decode gets a failure reply (with no id) and the connection stays open. A line above the limit gets a `too_large` reply and then the server closes that connection.
- `subscribe` on success gets `{"ok":true}` and then one event line for each change, until the client closes. A connection can hold more than one subscription and can still send requests. All writes of one connection are in order, and a line is never mixed with another line.
- One connection never blocks another. Each connection has its own writer, a thread or a serial queue of its own. No blocking system call runs in a Swift task or on the cooperative pool, and no write runs while the connection table lock is held. A subscriber that does not read is closed when a write to it does not complete in 5 s (`SO_SNDTIMEO`).
- Each accepted descriptor gets `SO_NOSIGPIPE`. `EPIPE` on a write is a close, not a fault. Without this, a client that goes away kills the app with `SIGPIPE`.
- A server whose `start` threw must not remove the socket file in `stop`; the file belongs to the instance that runs.
- A client that disconnects ends its subscriptions and frees its descriptor.

Handler rules.
- `ping` → `.version(1)`.
- `publish`: a topic that `Topic.init` rejects → `invalid_topic`. A topic that is `core` or starts with `core.` → `reserved_topic`. `StateError.tooLarge` and `.tooManyTopics` → `too_large`. `.invalidTTL` → `bad_request`. Else `.ok`.
- `delete`: the same topic checks; an absent topic → `not_found`.
- `get`: `invalid_topic`, or `not_found`, or `.entry`. Reads of `core.` topics are allowed.
- `list` → `.entries`.
- `subscribe`: a pattern that `TopicPattern.init` rejects → `invalid_topic`.
- `action`: a value that does not decode to an `Action` → `bad_request`. Run it with the origin `.socket`. `ActionError.forbidden` → `forbidden`. Any other failure → `action_failed`, with a message that has no field value.
- `reload` → call the closure, then `.ok`.

- [ ] **Step 1: Write the failing tests.** `RequestHandlerTests` uses a real `StateStore` and an `ActionRunner` with fakes, as `ActionRunnerTests` does. `SocketServerTests` uses a real server on a temporary path, an `EdgeRequestHandler`, and `SocketClient`.

```swift
@Suite struct RequestHandlerTests {
    @Test func pingGivesVersion() async {}
    @Test func publishThenGet() async { /* .ok; get gives the entry */ }
    @Test func topicErrors() async { /* "A.b" -> invalid_topic; "core.x" and "core" publish -> reserved_topic; delete core.x -> reserved_topic; get core.x on an empty store -> not_found */ }
    @Test func limitsMapToTooLarge() async { /* an oversize value -> too_large; ttl 0 -> bad_request */ }
    @Test func deleteAbsentIsNotFound() async {}
    @Test func actionFromSocketIsLimited() async {
        // {"kind":"page","to":"next"} -> .ok and the fake pages got .next
        // {"kind":"open-url","url":"https://example.com"} -> forbidden, the fake workspace got no call
        // {"kind":5} -> bad_request
    }
    @Test func reloadCallsClosure() async {}
    @Test func subscribeRejectsBadPattern() async { /* "a.*.b" -> invalid_topic */ }
}
@Suite(.serialized) struct SocketServerTests {
    // Checks the socket file and its mode.
    @Test func startMakesSocketWithMode0600() throws {}
    // Checks one full request over the socket.
    @Test func publishAndGetOverSocket() throws {}
    // Checks the subscription stream.
    @Test func subscribeStreamsChanges() throws { /* client A subscribes "a.*"; client B publishes a.x then deletes it; A reads ok, set, removed */ }
    // Checks the one-instance rule and a stale file (Review Focus 5).
    @Test func secondServerIsRejectedAndStaleFileIsReplaced() throws {
        // server 2 on the same path -> StartError.alreadyRunning; then server2.stop(); server 1 still answers ping and the file exists
        // stop server 1; make a stale socket file (bind, close, no unlink); a new server starts and answers ping
    }
    // Checks bad input on a connection.
    @Test func badLinesGetErrorsAndConnectionSurvives() throws { /* raw "nope\n" -> bad_request; then a ping on the same connection -> version */ }
    // Checks the line limit.
    @Test func oversizeLineClosesConnection() throws { /* 1_048_577 bytes without "\n" -> too_large reply, then the read gives closed; a new client still gets ping */ }
    // Checks idle and broken clients (Review Focus 2).
    @Test func idleAndHalfLineClientsDoNotBlock() throws { /* client A connects and sends nothing; client B sends half a line and closes; client C ping answers in less than 1 s */ }
    // Checks a subscriber that does not read (Review Focus 3).
    @Test func stalledSubscriberDoesNotBlockOthers() throws { /* A subscribes "*" and never reads; B publishes 2000 values of 1 KB; each B reply and a final ping complete; total time below 5 s */ }
    // Checks the origin rule over the real socket.
    @Test func forbiddenActionOverSocket() throws { /* send .action for open-url with SocketClient -> failure with code forbidden; a page action -> ok */ }
    // Checks that a client that goes away does not kill the process.
    @Test func clientGoneDuringStreamIsHarmless() throws { /* A subscribes "*" and closes; B publishes 50 values; all replies arrive; the test process is alive */ }
    // Checks stop.
    @Test func stopRemovesSocketFile() throws { /* after stop the file is gone and a client gets .notRunning */ }
}
```

- [ ] **Step 2: Run `swift test --filter "RequestHandlerTests|SocketServerTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the two files.** The accept loop and each connection's reads run on Dispatch sources or on dedicated threads; the choice is yours. Guard the connection table with a lock that is held only for table changes.
- [ ] **Step 4: Run the two suites 5 times in a row.** Expected: 19 tests pass each time. A failure in one run is a fault to fix.
- [ ] **Step 5: Controller commit:** `Add the socket server and the request handler`.

---

### Task 6: `edgectl`

**Files:**
- Create: `Sources/EdgeCore/CLICommand.swift`, `Sources/EdgeCore/EdgePaths.swift`, `Sources/edgectl/main.swift`
- Modify: `Package.swift` (executable target `edgectl`, depends on `EdgeCore`), `Sources/EdgeServices/LayoutStore.swift` (`defaultDirectory` returns `EdgePaths.configDirectory`)
- Test: `Tests/EdgeCoreTests/CLICommandTests.swift`, `Tests/EdgeServicesTests/EdgectlIntegrationTests.swift`

**Interfaces — consumes:** Tasks 3, 4, 5. **Produces:**

```swift
public enum CLICommand: Sendable, Equatable {
    case ping
    case publish(topic: String, value: ValueSource, ttl: Double?)
    case stateGet(String), stateList(String?), stateDelete(String), stateWatch(String)
    case page(PageTarget)
    case reload
    case help
    public enum ValueSource: Sendable, Equatable { case literal(String), stdin }
    public static func parse(_ arguments: [String]) -> Result<CLICommand, UsageError>   // arguments without the program name
    public static let usage: String
}
public struct UsageError: Error, Sendable, Equatable { public var message: String }
public enum EdgePaths {
    public static var configDirectory: URL { get }     // ~/Library/Application Support/EdgeDashboard
    public static var socketPath: String { get }       // configDirectory/edge.sock
    public static let socketEnvironmentKey = "EDGE_SOCKET"
}
```

Command line (§9.5).

```
edgectl ping
edgectl publish <topic> <json|-> [--ttl <seconds>]
edgectl state get <topic>
edgectl state list [prefix]
edgectl state delete <topic>
edgectl state watch <pattern>
edgectl page <name|next|previous>
edgectl reload
edgectl help | --help | -h
```

Rules.
- The socket path is the value of the environment variable `EDGE_SOCKET`, or else `EdgePaths.socketPath`. The client timeout is 2 s; `state watch` calls `setReadTimeout(0)` after its reply.
- `publish` checks that the value text is JSON before it connects (any JSON value, also a bare string or number). `-` reads the value from stdin.
- `page next` and `page previous` send `{"kind":"page","to":…}`. Any other word sends `{"kind":"page","name":…}`.
- Output on stdout: `ping` prints `ok`. `publish`, `state delete`, `page` and `reload` print nothing. `state get` prints the value as one line of JSON. `state list` prints one line for each entry: the topic, a tab, the value as JSON. `state watch` prints `set`, a tab, the topic, a tab, the value, or `removed`, a tab, the topic; it flushes after each line and runs until the server closes or a signal stops it.
- Exit codes: `0` success; `1` a usage error or an error reply, with `edgectl: <code>: <message>` (or `edgectl: <message>` and the usage text) on stderr; `2` when the app does not run (`SocketClientError.notRunning`), with `edgectl: the app does not run` on stderr. Each other `SocketClientError` exits with `1` and one line on stderr.

- [ ] **Step 1: Write the failing tests.** The integration tests start a real `SocketServer` with an `EdgeRequestHandler` on a temporary path and run the built `edgectl` binary with `Process` and `EDGE_SOCKET`. Find the binary next to the test bundle: `Bundle(for: Token.self)` with a small token class in the test file gives the bundle, and its parent folder holds `edgectl`. `swift test` builds all products, so the binary is there.

```swift
@Suite struct CLICommandTests {
    @Test func parsesEachCommand() {
        // ["ping"]; ["publish","a.b","{\"x\":1}"] -> .publish(a.b, .literal, nil); ["publish","a.b","-","--ttl","600"] -> stdin, 600
        // ["--ttl","5","publish","a.b","1"] is a usage error (options come after the command)
        // ["state","get","a.b"]; ["state","list"] -> nil; ["state","list","a."]; ["state","delete","a.b"]; ["state","watch","a.*"]
        // ["page","Work"] -> .page(.name("Work")); ["page","next"] -> .page(.next); ["page","previous"]
        // ["reload"]; ["help"], ["--help"], ["-h"], [] -> .help
    }
    @Test func usageErrors() {
        // ["publish"], ["publish","a.b"], ["publish","a.b","1","--ttl"], ["publish","a.b","1","--ttl","x"], ["publish","a.b","1","extra"],
        // ["state"], ["state","get"], ["state","dance"], ["page"], ["dance"]
    }
}
@Suite(.serialized) struct EdgectlIntegrationTests {
    // Checks publish then get through the real binary.
    @Test func publishThenGet() throws { /* exit 0, no output; get prints {"label":"api tests","state":"running"} and exit 0 */ }
    // Checks a value from stdin and a TTL.
    @Test func publishFromStdinWithTTL() throws { /* the store entry has expiresAt set */ }
    // Checks list and delete.
    @Test func listAndDelete() throws { /* two lines "a.x\t1" and "a.y\t2"; delete a.x exit 0; delete again exit 1 with "not_found" on stderr */ }
    // Checks watch.
    @Test func watchPrintsChanges() throws { /* publish a.x 1 first; start watch "a.*" and wait for the line "set\ta.x\t1"; then delete a.x and wait for "removed\ta.x"; terminate the process */ }
    // Checks error replies and bad input.
    @Test func errorsExitWithOne() throws { /* publish core.x 1 -> exit 1, stderr has reserved_topic; publish a.b nope -> exit 1 before any connection; publish A.b 1 -> invalid_topic */ }
    // Checks the exit code when no server runs.
    @Test func noServerExitsWithTwo() throws { /* EDGE_SOCKET to an absent path -> exit 2 in less than 1 s */ }
    // Checks the page command. (edgectl has no command that sends a different action kind; Task 5 checks `forbidden` over the socket.)
    @Test func pageRuns() throws { /* page next -> exit 0 and the fake pages got .next; page Work -> the fake got .name("Work") */ }
    // Checks two publishers at the same instant (Review Focus 1).
    @Test func concurrentPublishers() throws { /* 20 processes publish 20 different topics at one time; all exit 0; list has 20 entries */ }
}
```

- [ ] **Step 2: Run `swift test --filter "CLICommandTests|EdgectlIntegrationTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the parser and `main.swift`.** `main.swift` holds no logic that the parser or `SocketClient` can hold.
- [ ] **Step 4: Run the two suites 3 times in a row.** Expected: 10 tests pass each time.
- [ ] **Step 5: Controller commit:** `Add the edgectl command line client`.

---

### Task 7: Key chords, the new action kinds, and `multi`

**Files:**
- Create: `Sources/EdgeCore/KeyChord.swift`
- Modify: `Sources/EdgeCore/Action.swift`, `Sources/EdgeServices/ActionRunner.swift`, `Sources/EdgeShell/AppDelegate.swift` (the `ActionRunner` call site only), `Tests/EdgeServicesTests/ActionRunnerTests.swift`, `Tests/EdgeCoreTests/ActionDecodeTests.swift`, `Tests/EdgeWidgetsTests/ButtonWidgetTests.swift`, `Tests/EdgeCoreTests/DefaultLayoutTests.swift` if it names a kind, and each other test that makes an `ActionRunner` (Tasks 5 and 6 added some)
- Create: `Sources/EdgeServices/KeystrokeExecutor.swift` and `Sources/EdgeServices/CommandExecutor.swift` with the two protocols and placeholder system types that throw `not implemented` (Task 8 replaces the bodies)
- Test: `Tests/EdgeCoreTests/KeyChordTests.swift`

**Interfaces — produces:**

```swift
// EdgeCore
public struct KeyChord: Sendable, Hashable {
    public enum Modifier: String, Sendable, CaseIterable { case cmd, shift, opt, ctrl, fn }
    public enum NamedKey: String, Sendable, CaseIterable {
        case `return`, tab, space, escape, delete, up, down, left, right, home, end, pageup, pagedown, plus
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12, f13, f14, f15, f16, f17, f18, f19, f20
    }
    public enum Key: Sendable, Hashable { case character(Character), named(NamedKey) }
    public var modifiers: Set<Modifier>
    public var key: Key
    public init(parsing text: String) throws      // throws KeyChordError
}
public enum KeyChordError: Error, Sendable, Equatable { case empty, unknownModifier(String), duplicateModifier(String), unknownKey(String) }

// Action gets four cases; `media` and unknown kinds stay .unsupported
case keystroke(KeyChord)                       // {"kind":"keystroke","keys":"cmd+shift+p"}
case shortcut(name: String)                    // {"kind":"shortcut","name":"…"}
case shell(command: String, cwd: String?)      // {"kind":"shell","command":"…","cwd":"…"}
indirect case multi(actions: [Action], delayMs: Int)   // {"kind":"multi","actions":[…],"delayMs":100}

// EdgeServices
public protocol KeystrokePosting: Sendable { func post(_ chord: KeyChord) async throws }
public struct CommandResult: Sendable, Equatable { public var exitCode: Int32 }
public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String], cwd: String?, timeout: Duration) async throws -> CommandResult
}
public struct SystemKeystrokes: KeystrokePosting { public init() }
public struct SystemCommands: CommandRunning { public init() }
// ActionRunner.init(workspace:keys:commands:pages:) — two new parameters with no default value
```

Rules (§9.2).
- Key chord text: split at `+`, trim spaces, lower case. The last part is the key; the parts before it are modifiers. A key is one of the `NamedKey` names, or exactly one character that is not a space. The literal plus key is the name `plus`. Errors: empty text or an empty part → `.empty`; a modifier that is not in the list → `.unknownModifier`; a modifier two times → `.duplicateModifier`; a key that is not one character and not a name → `.unknownKey`. So `a+b` gives `.unknownModifier("a")`.
- Decode errors for the actions: a key chord error; an empty `name`; an empty `command`; `multi` with no `actions` or an empty list; `delayMs` outside `0…10000` (default `0`). An action inside `multi` that is `.unsupported` is kept.
- Runner: `keystroke` → `keys.post`. `shortcut` → `commands.run("/usr/bin/shortcuts", ["run", name], cwd: nil, timeout: 30 s)`. `shell` → `commands.run("/bin/zsh", ["-lc", command], cwd: cwd, timeout: 30 s)`. A result with an exit code that is not 0 → `.failed("exit <code>")`. `multi` runs its actions in order with the delay between two actions, stops at the first failure, and returns that failure.
- Origin rule: from `.socket`, still only `page`. A `multi` from the socket is `forbidden`, also when it holds only `page` actions.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct KeyChordTests {
    @Test func parsesChords() throws {
        // "cmd+b" -> [cmd], .character("b"); "Cmd + Shift + P" -> [cmd, shift], "p"; "f5" -> [], .named(.f5)
        // "ctrl+opt+delete"; "cmd+plus" -> .named(.plus); "cmd+1"; "fn+up"; "cmd+/" -> .character("/")
    }
    @Test func rejectsHostileText() {
        // "" -> .empty; "cmd+" -> .empty; "+a" -> .empty; "cmd+cmd+a" -> .duplicateModifier("cmd");
        // "a+b" -> .unknownModifier("a"); "hyper+a" -> .unknownModifier("hyper"); "cmd+ab" -> .unknownKey("ab"); "cmd+f21" -> .unknownKey("f21")
    }
}
// Existing tests expect the four kinds to be .unsupported. Rewrite them: `ActionDecodeTests.decodesKinds` and
// `ButtonWidgetTests.unsupportedActionStillDecodes` now use the kind "media" for the unsupported case.
// ActionDecodeTests gains:
//   decodesNewKinds: keystroke cmd+b; shortcut "Toggle Focus"; shell with and without cwd; multi of two actions with delayMs 100; media -> .unsupported(kind: "media")
//   rejectsBadNewKinds: keystroke "cmd+"; shortcut ""; shell ""; multi []; multi with delayMs -1 and 10001; multi with no actions key
//   kindStrings covers the four new kinds
// ActionRunnerTests gains (FakeKeys records chords and can throw; FakeCommands records calls and returns a set exit code):
//   keystrokeGoesToPoster; shortcutBuildsCommand ("/usr/bin/shortcuts", ["run","Toggle Focus"], nil, 30 s);
//   shellBuildsCommand ("/bin/zsh", ["-lc","echo hi"], "/tmp", 30 s); nonZeroExitFails (.failed("exit 3"));
//   multiRunsInOrder (records the order across fakes); multiStopsAtFirstFailure (the third action does not run);
//   multiWaitsBetweenActions (two actions, delayMs 150 -> at least 140 ms between the two recorded times);
//   socketCannotRunNewKinds (keystroke, shell, shortcut, multi-of-page -> .forbidden, no fake got a call)
```

- [ ] **Step 2: Run `swift test --filter "KeyChordTests|ActionDecodeTests|ActionRunnerTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the code.** In `AppDelegate`, pass `SystemKeystrokes()` and `SystemCommands()`.
- [ ] **Step 4: Run the full `swift test`.** Expected: all suites pass; the three suites above have 2, 5 and 17 tests (the counts of milestone 1 were 3 and 9 for the last two).
- [ ] **Step 5: Controller commit:** `Add key chords and the keystroke, shortcut, shell and multi actions`.

---

### Task 8: System executors and the Accessibility permission

**Files:**
- Modify: `Sources/EdgeServices/KeystrokeExecutor.swift`, `Sources/EdgeServices/CommandExecutor.swift`
- Test: `Tests/EdgeServicesTests/KeyCodeMapTests.swift`, `Tests/EdgeServicesTests/SystemCommandsTests.swift`

**Interfaces — consumes:** Task 7. **Produces:**

```swift
public enum KeyCodeMap {
    public static func keyCode(for key: KeyChord.Key) -> CGKeyCode?           // US ANSI virtual key codes
    public static func flags(for modifiers: Set<KeyChord.Modifier>) -> CGEventFlags
}
public enum AccessibilityPermission {
    public static var isGranted: Bool { get }            // AXIsProcessTrusted()
    public static func prompt()                          // AXIsProcessTrustedWithOptions; use the key "AXTrustedCheckOptionPrompt" as CFString, because the imported global is not concurrency-safe
    public static let settingsURL: URL                   // x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility
}
```

Rules.
- `KeyCodeMap` covers `a`–`z`, `0`–`9`, the characters `` ` - = [ ] \ ; ' , . / ``, and each `NamedKey` (`plus` is the `=` key with no added flag; the user adds `shift`). A character with no entry gives `nil`.
- `SystemKeystrokes.post`: if `AccessibilityPermission.isGranted` is false, call `prompt()` the first time in this launch only (keep the flag in a `Mutex`), and throw an error whose logged cause is the fixed text `accessibility not granted`. A key with no code throws the fixed cause `no key code`. Else post a key down and a key up `CGEvent` with the flags to `.cgSessionEventTap`.
- `SystemCommands.run`: start the process with the arguments, the given `cwd` (or the home folder), no stdin, and stdout and stderr to pipes that are drained. Log the first 2000 bytes of the output at the debug level as private. At the timeout, send `SIGTERM`, then `SIGKILL` after 2 s, wait until the process ended, and then throw the fixed cause `timed out`. A missing executable throws the fixed cause `cannot start`. Reuse the internal fixed cause error type of milestone 1 (`FixedCauseError` in `SystemExecutors.swift`).

- [ ] **Step 1: Write the failing tests**

```swift
@Suite struct KeyCodeMapTests {
    @Test func lettersDigitsAndNames() {
        // a -> 0, s -> 1, b -> 11, p -> 35, 1 -> 18, 0 -> 29, "/" -> 44
        // return 36, tab 48, space 49, escape 53, delete 51, left 123, right 124, down 125, up 126, f1 122, f5 96, f12 111, plus 24
    }
    @Test func unknownCharacterIsNil() { /* "é" and "€" -> nil */ }
    @Test func everyNamedKeyHasACode() { /* for each NamedKey.allCases: != nil */ }
    @Test func flags() { /* [cmd, shift] -> contains .maskCommand and .maskShift, not .maskControl; [] -> empty; fn -> .maskSecondaryFn; opt -> .maskAlternate */ }
}
@Suite struct SystemCommandsTests {
    // Checks the exit code of a real, harmless process.
    @Test func exitCodes() async throws { /* /usr/bin/true -> 0; /bin/sh -c "exit 3" -> 3 */ }
    // Checks the working folder.
    @Test func usesCwd() async throws { /* /bin/sh -c "test \"$PWD\" = <temp folder real path>" with cwd -> exit 0 */ }
    // Checks a process that never ends (Review Focus 6).
    @Test func timeoutStopsProcess() async { /* /bin/sleep 30.4173 with timeout 200 ms throws in less than 4 s; then `pgrep -f "sleep 30.4173"` finds nothing */ }
    // Checks a missing executable.
    @Test func missingExecutableThrows() async { /* /nonexistent/tool throws */ }
    // Checks that much output does not block.
    @Test func largeOutputDoesNotDeadlock() async throws { /* /bin/sh -c "head -c 2000000 /dev/zero" -> exit 0 in less than 5 s */ }
}
```

`SystemKeystrokes` has no automatic test. No test calls `prompt()`.

- [ ] **Step 2: Run `swift test --filter "KeyCodeMapTests|SystemCommandsTests"`.** Expected: failures, because the placeholder types have no real bodies.
- [ ] **Step 3: Write the bodies.**
- [ ] **Step 4: Run the two suites 3 times in a row.** Expected: 9 tests pass each time.
- [ ] **Step 5: Controller commit:** `Add the system executors for keystrokes and commands`.

---

### Task 9: State in widgets, the generic topic widgets, and the button state

**Files:**
- Create: `Sources/EdgeWidgets/StateObserver.swift`, `Sources/EdgeWidgets/TextWidget.swift`, `Sources/EdgeWidgets/ProgressWidget.swift`, `Sources/EdgeWidgets/StatusListWidget.swift`
- Modify: `Sources/EdgeWidgets/WidgetRegistry.swift`, `GridView.swift`, `ButtonWidget.swift`, `ClockWidget.swift` (share one tile color), `BuiltIns.swift`, `Sources/EdgeShell/AppDelegate.swift` (pass a store to `GridView`), and the tests that make a `WidgetContext` or call `makeView`
- Test: `Tests/EdgeWidgetsTests/StateObserverTests.swift`, `TopicWidgetTests.swift`; `ButtonWidgetTests.swift` (modify)

**Interfaces — consumes:** Task 1. **Produces:**

```swift
@MainActor @Observable public final class TopicObserver {
    public private(set) var entry: StateEntry?
    public init(store: StateStore, topic: Topic)          // does not subscribe
    public func run() async                                // subscribes and follows the topic until the task is cancelled
}
@MainActor @Observable public final class TopicGroupObserver {
    public private(set) var entries: [StateEntry]         // sorted by topic name
    public init(store: StateStore, pattern: TopicPattern)
    public func run() async
}
// WidgetContext gets:  public let state: StateStore
// WidgetRegistry.makeView(for:metrics:actions:state:)   and   GridView.init(model:registry:actions:state:)
public enum WidgetTheme { public static let tileColor: Color; public static func color(hex: String?) -> Color? }

public enum TextWidget: BuiltInWidget {        // "core.text", SizeRule.any
    public struct Config { public var topic: Topic; public var placeholder: String? }
    public struct Content: Equatable { public var title: String?; public var text: String; public var colorHex: String? }
    static func content(from value: JSONValue?) -> Content?
}
public enum ProgressWidget: BuiltInWidget {    // "core.progress", .atLeast(2×1)
    public struct Config { public var topic: Topic; public var placeholder: String? }
    public enum State: String { case running, ok, failed }
    public struct Content: Equatable { public var label: String?; public var fraction: Double; public var state: State }
    static func content(from value: JSONValue?) -> Content?
}
public enum StatusListWidget: BuiltInWidget {  // "core.status-list", .atLeast(3×2)
    public struct Config { public var topic: Topic; public var placeholder: String? }
    public enum ItemState: String { case ok, warn, error, running, idle }
    public struct Item: Equatable { public var label: String; public var state: ItemState; public var detail: String? }
    static func items(from value: JSONValue?) -> [Item]?
}
// ButtonWidget.Config gets:  public var stateTopic: Topic?
// ButtonWidget gets:
struct Appearance: Equatable { var icon: String?; var label: String?; var colorHex: String?; var badge: String? }
static func appearance(config: Config, state: JSONValue?) -> Appearance
```

Rules (§10.2, §10.3).
- In each config, `topic` is necessary and must be a valid topic name; else the config is a decode error and the widget is an error tile. `stateTopic` is optional with the same check.
- A widget view keeps its observer in `@State` and calls `await observer.run()` from `.task`. The subscription then ends when the view goes away (§5.3), and no `deinit` is necessary. `run` must not keep the observer alive after its task is cancelled.
- `TextWidget.content`: a JSON string gives the text with no title; an object with a string `text` gives title, text and color; any other value, or no value, gives `nil`. With `nil` the widget shows the `placeholder` text, dimmed, or nothing.
- `ProgressWidget.content`: an object with a number `value`; the fraction is clamped to `0…1`; a `state` that is absent or unknown is `.running`; `.running` is the accent color, `.ok` green, `.failed` red. Any other value gives `nil`.
- `StatusListWidget.items`: an object with an `items` array; an element with no string `label` is skipped; a `state` that is absent or unknown is `.idle`. Dot colors: `ok` green, `warn` yellow, `error` red, `running` the accent color, `idle` grey. Rows that do not fit are cut, and the last visible row shows `+N more`.
- `ButtonWidget.appearance`: start from the config; when the state value is an object, each of its string fields `icon`, `label`, `color`, `badge` replaces the config value. A number `badge` is shown as an integer text. A state value that is not an object changes nothing. The badge is a small capsule at the top right corner of the tile.
- `ClockWidget` and `ButtonWidget` use `WidgetTheme.tileColor`. An empty `label` string counts as absent.
- All dimensions are multiples of `context.metrics.unit`.

- [ ] **Step 1: Write the failing tests**

```swift
@MainActor @Suite struct StateObserverTests {
    // Each test starts `Task { await observer.run() }` and cancels it at the end.
    // waitUntil(timeout: 2 s) checks a condition on the main actor each 10 ms.
    @Test func topicObserverFollowsTopic() async throws { /* nil; publish -> value; publish again -> new value; delete -> nil */ }
    @Test func topicObserverSeesExistingValue() async throws { /* value published before init arrives */ }
    @Test func groupObserverFollowsPrefix() async throws { /* a.y, a.x, b.z published -> entries a.x, a.y; delete a.x -> a.y */ }
    @Test func runEndsOnCancel() async throws { /* cancel the task that runs the observer; the task ends in less than 1 s; 10 more publishes do not change `entry` */ }
}
@Suite struct TopicWidgetTests {
    @Test func configNeedsValidTopic() { /* {} and {"topic":"A b"} throw for each of the three widgets; {"topic":"a.b"} decodes */ }
    @Test func textContent() {
        // .string("hi") -> Content(nil, "hi", nil); {"title":"T","text":"x","color":"#FF0000"} -> all three; {"title":"T"} -> nil; .number(1) -> nil; nil -> nil
    }
    @Test func progressContent() {
        // {"value":0.4,"label":"api","state":"ok"} -> (api, 0.4, .ok); {"value":7} -> fraction 1, .running; {"value":-1} -> 0; {"value":"x"} -> nil; {"value":0.5,"state":"weird"} -> .running
    }
    @Test func statusItems() {
        // {"items":[{"label":"a","state":"ok","detail":"d"},{"state":"ok"},{"label":"b","state":"??"}]} -> [a ok d, b idle nil]; {"items":5} -> nil; nil -> nil; {"items":[]} -> []
    }
    @Test func builtInsAreRegistered() { /* core.text allows 1×1; core.progress allows 2×1 and not 1×1; core.status-list allows 3×2 and 6×4 and not 2×2 */ }
}
// ButtonWidgetTests gains:
//   stateTopicIsOptionalAndChecked: absent -> nil; "a.b" -> Topic; "A b" -> decode throws
//   appearanceMergesState: config icon "mic", label "Mute"; state {"icon":"mic.slash","color":"#FF0000","badge":3} -> icon mic.slash, label Mute, color #FF0000, badge "3"
//   appearanceIgnoresNonObjectState: state .string("x") and nil -> the config values
//   emptyLabelCountsAsAbsent
```

- [ ] **Step 2: Run `swift test --filter "StateObserverTests|TopicWidgetTests|ButtonWidgetTests"`.** Expected: a build failure.
- [ ] **Step 3: Write the code.** In `AppDelegate`, make one `StateStore()` for now and pass it; Task 10 replaces it with the store of the `StateService`.
- [ ] **Step 4: Run the full `swift test` and `swift build`.** Expected: all suites pass, 0 warnings.
- [ ] **Step 5: Controller commit:** `Add state observers, the topic widgets and the button state`.

---

### Task 10: App wiring, the simulator panel, the bundle, and the README

**Files:**
- Modify: `Sources/EdgeShell/AppDelegate.swift`, `SimulatorWindow.swift`, `StatusItemController.swift`, `Sources/EdgeServices/LayoutStore.swift`, `Tests/EdgeServicesTests/LayoutStoreTests.swift`, `scripts/make-app.sh`, `Makefile`, `README.md`, `Sources/EdgeCore/LayoutValidator.swift` (one helper)

**Interfaces — consumes:** all earlier tasks. **Produces:**

```swift
extension ValidatedLayout { public func usesActionKind(_ kind: String) -> Bool }   // looks in each widget config, at any depth, for an object whose "kind" is that string
```

Wiring in `applicationDidFinishLaunching`, in this order:
1. Registry, `registerBuiltIns`, the dashboard model.
2. `LayoutStore` (made, not started). `LayoutStore` now sets mode `0700` also on a folder that exists. Make the config folder now, because the next steps need it.
3. `StateService(directory:)`. Its `init` loads `state.json`, so `stateService.store` is complete from here.
4. `ActionRunner` with `SystemWorkspace()`, `SystemKeystrokes()`, `SystemCommands()`.
5. `EdgeRequestHandler(store:runner:reload:)`, where `reload` calls `layoutStore.reloadNow()`.
6. `SocketServer(path: EdgePaths.socketPath, handler:)` and `start()`. If it throws `.alreadyRunning`: log it, set a flag `isSecondInstance`, call `NSApp.terminate(nil)`, and `return` from the wiring, so no window shows and nothing else starts. For any other start error, show `Socket not available` as a disabled menu item and continue.
7. Start the state service tasks (`Task { await stateService.start() }`) and the layout store.
8. The views, the panel, the display manager, the menu bar item, as in milestone 1, with the store passed to both `GridView`s.

Quit: for a second instance, or when the socket server never started, `applicationShouldTerminate` returns `.terminateNow` and touches nothing. Else it returns `.terminateLater`, stops the socket server, awaits `stateService.stop()`, then calls `reply(toApplicationShouldTerminate: true)`. It replies after at most 2 s also when the stop did not end.

Signals: `make stop` sends `SIGTERM`. Install a `DispatchSource` signal source for `SIGTERM` (with `signal(SIGTERM, SIG_IGN)`) that calls `NSApp.terminate(nil)`, so the state file is saved and the socket file is removed.

Simulator: `SimulatorWindow` becomes an `NSPanel` with the style mask `[.titled, .closable, .resizable, .nonactivatingPanel]`, and `canBecomeKey` and `canBecomeMain` return `false`. Set `hidesOnDeactivate = false`; a panel hides by default when the app is not active. A tap in it no longer activates the app, so a `keystroke` button in the simulator sends its keys to the app in front, as the panel does. The app shows the simulator with `orderFrontRegardless()` and no longer calls `NSApp.activate`.

Menu bar item: when `AccessibilityPermission.isGranted` is false and the layout `usesActionKind("keystroke")`, the menu shows `Grant Accessibility Permission…` after the error block. It opens `AccessibilityPermission.settingsURL`.

Bundle: `scripts/make-app.sh` also copies the `edgectl` binary to `Contents/MacOS/edgectl`, before the signature. The `Makefile` gets `install`: make `~/.local/bin` and put a symlink `~/.local/bin/edgectl` to the binary in `build/EdgeDashboard.app`.

README, new sections in short plain sentences:
- `edgectl`: each command of Task 6 with one example, the exit codes, `make install`.
- State: topic names, TTL, the limits, the reserved `core.` namespace.
- The three topic widgets and the button `stateTopic`, each with a config example and the `edgectl publish` line that feeds it.
- Actions: each kind with an example. State that the socket runs only `page`.
- Signature and permission: the Accessibility permission is bound to the signature, so an ad-hoc build loses it at each build. Steps to make a self-signed code signing certificate in Keychain Access (Certificate Assistant, Create a Certificate, type Code Signing), then `CODESIGN_IDENTITY="<name>" make app`. Steps to grant the permission.

- [ ] **Step 1: Add the tests.** `LayoutValidatorTests` gains `usesActionKind` (a button with a keystroke action → true for `keystroke`, false for `shell`; a `multi` that holds a keystroke → true). `LayoutStoreTests` gains a test that a folder with mode `0755` has mode `0700` after `start`.
- [ ] **Step 2: Write the code and the docs.**
- [ ] **Step 3: Run `make test`, `make app`, `codesign --verify --verbose build/EdgeDashboard.app`, and `ls -l build/EdgeDashboard.app/Contents/MacOS`.** Expected: all tests pass, 0 warnings, `valid on disk`, and both `EdgeDashboard` and `edgectl` are there.
- [ ] **Step 4: Check the app end to end with no person at the screen.** Start the bundle with `open`, find its pid, and use the bundled `edgectl` with the real socket:
  - `edgectl ping` prints `ok`; `ls -l` shows mode `srw-------` on `edge.sock` and `drwx------` on the folder.
  - `edgectl publish test.m2 '{"text":"hello"}' --ttl 5`, then `state get test.m2` prints the value; after 6 s it exits with `1` and `not_found`.
  - `edgectl publish core.x 1` exits with `1` and `reserved_topic`.
  - Start the binary a second time directly (`build/EdgeDashboard.app/Contents/MacOS/EdgeDashboard`); it exits by itself in less than 3 s, and the first instance still answers `ping`.
  - Publish `test.keep` with no TTL. Stop the app with `make stop` (the `SIGTERM` path). Then `state.json` holds `test.keep` and has mode `-rw-------`, and `edge.sock` is gone. Start again: `state get test.keep` prints the value. Delete `test.keep` at the end.
  - `edgectl ping` with no app prints the error and exits with `2`.
  - Stop only the process that you started. Leave `layout.json` as it was.
- [ ] **Step 5: Record the checks that need a person:** the three topic widgets on screen with live values; a button with `stateTopic`; a `shell` button; a `keystroke` button from the simulator with the Accessibility permission and a stable signature; the `Grant Accessibility Permission…` item; no focus change after a tap in the simulator.
- [ ] **Step 6: Controller commit:** `Wire the state service, the socket and edgectl into the app`.

---

## After the last task

- Add the departures of milestone 2 to a new `m2-deviations.md`, and write `handoff-m3.md`, both on `alan/design-docs`. Known from the plan: `WidgetContext.state` is the `StateStore` itself, not a `StateReader` type (§8.1); `publish` takes `ttl: TimeInterval?`, not a `Duration` (§9.1); the load of `state.json` is synchronous in `StateService.init`; `edgectl` has no command for a forbidden action, so the socket test covers that case of §13.
- Milestone 3 needs: the `media` action and its origin rule entry, the `claude-hook` operation, `NSAppleEventsUsageDescription` in `Info.plist`, and a check of the Claude Code hook fields against the page text (spec §10.5).
