# Milestone 6: Touch Polish and Sliders — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A flick on the Edge goes on after the lift. A `core.slider` tile sets the system volume or the Edge brightness. A menu item turns the dashboard off. An experimental menu item sends a tap and a scroll to the app under the finger.

**Architecture:** `EdgeCore` gets the pure parts first: the velocity window, the momentum curve, the interpreter states, the gate rules, the `level` action, the DDC packets and the Edge match, the write throttle, the slider math, the drag targets and the window pick. `EdgeServices` gets `VolumeService`, `EdgeBrightnessService` and `OtherAppSink`, each behind protocols with fakes in the tests. `EdgeWidgets` gets the slider tile. `EdgeShell` gets the frame ticker, the panel sink, the routes of the injector, the menu items and the wiring.

**Tech Stack:** Swift 6 language mode, SwiftUI, AppKit, CoreAudio (`AudioObject*`), the IOKit registry, `NSScreen.displayLink(target:selector:)`, `CGEvent.postToPid`, private symbols through `dlsym`, Swift Testing. No third-party packages.

**Spec:** `docs/edge-dashboard/specs/m6-touch-polish-sliders.md` on `alan/design-docs`. It controls this plan. Read all of it, with its decision log. Also read `AGENTS.md` at the repository root.

**Code location:** branch `alan/m6-touch-polish-sliders` in the worktree `.worktrees/m6-touch-polish-sliders`, made from `origin/main` at `775ced7`. At the end, the lead opens a draft PR to `main`.

**Execution:** subagent-driven development. One implementer subagent does one task. Implementers never run `git add` or `git commit`. The lead reviews each task, runs `swift test`, and commits.

## Global Constraints

- All constraints of milestones 1 to 5 stay: tools version 6.0, `.macOS(.v15)`, no third-party packages, a public memberwise `init` for each public struct, each size times `metrics.unit`, colors from `WidgetTheme`, zero build warnings.
- Swift 6 strict concurrency. TDD: write the test, see it fail for the right reason, then write the code.
- Each test has one plain comment line above it that says what it checks. Use Swift Testing (`@Test`, `#expect`, `@Suite`).
- `EdgeCore` logic never calls `Date()` or `ProcessInfo` itself. Pass `now` or a time.
- No automatic test uses a real HID device, CoreAudio, DDC, a display link, a posted event, a permission or another app. Each wait in a test has a limit: use `waitUntil` of `Tests/EdgeServicesTests/TestSupport.swift`. Never use a bare sleep to synchronize.
- Anti-goals of the spec, §2. These hold in each task:
  - The real cursor never moves. Never post at `.cghidEventTap` or `.cgSessionEventTap` for another app. Never call `CGWarpMouseCursorPosition`.
  - The dashboard never becomes active. No dashboard window becomes key, except in the two `AGENTS.md` cases.
  - A tap on a slider never changes its value. Only a drag changes it.
  - The app writes only DDC/CI VCP code `0x10`, and only to the Edge.
  - The socket never runs `level`. It gets `forbidden`.
  - An absent private symbol never stops the app. Load each private symbol with `dlsym` at the first use. Never use `@_silgen_name`.
  - `edgectl claude-hook` does not change.
- Topics: `core.volume` and `core.edge-brightness`. The socket cannot write `core.*` (this rule exists in `RequestHandler`). The topics are not private.
- Private mode (`EDGE_DASHBOARD_HOME`): no volume or brightness service, no touch device, no menu. `level` fails with the cause `not available`.
- Logs: new categories `volume` and `brightness`. The rules of spec §12 apply. No coordinates, speeds, levels, device names, app names or window numbers above the debug level. Use `privacy: .private` for a device name, an app name and a bundle identifier.
- Nothing new leaves the Mac.
- Commands: `swift build`, `swift test`, `swift test --filter <Suite>`. Run `make app` only in Task 17, after the owner quits the app and agrees.
- The lead commits with `git add <explicit paths>` and `git commit -m "<message>"`. The message is short, imperative, in sentence case, with no prefix and no co-author line.
- Never write the names or identifiers of the owner's employer or work projects.
- `m6-deviations.md` means `.worktrees/design-docs/docs/edge-dashboard/plans/m6-deviations.md`. Each departure from this plan or the spec gets a dated line there. Task 17 commits it on `alan/design-docs`.

### Tuning values (spec §6, §7.2)

All lengths and speeds are in points of the Edge at scale 1. Multiply each by `unit` (screen height / 720). Add them to `TouchTuning` in `Sources/EdgeCore/TouchInterpreter.swift`.

| Name | Value |
|---|---|
| `velocityWindowSeconds` | 0.1 |
| `velocitySampleLimit` | 32 samples |
| `maxFlingSpeed` | 6000 points/s |
| `minFlingSpeed` | 150 points/s |
| `momentumStopSpeed` | 20 points/s |
| `momentumMaxSeconds` | 4 |
| `momentumDecayPerMs` | 0.998 |
| `momentumFirstStep` | 1/60 s |
| `dragDeadZone` | 4 points |

### Spike facts

The spike reports are in a temporary folder. These are the facts that the tasks need.

**DDC/CI on the Edge (brightness spike, 2026-12-11, macOS 27.0.1, Mac mini M4):**

- Private exports of `IOKit.framework`, with these C types:
  - `IOAVServiceCreateWithService`: `@convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?`
  - `IOAVServiceReadI2C` and `IOAVServiceWriteI2C`: `@convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn`. The arguments are the service, the chip address, the data address (offset), the buffer and the size.
- Load each with `dlsym(UnsafeMutableRawPointer(bitPattern: -2), "<name>")` (`RTLD_DEFAULT`), then `unsafeBitCast` to the type above.
- Chip address `0x37`, data address `0x51`. The EDID EEPROM is at chip address `0x50`, data address `0`.
- Packet: `[0x80 | payload.count] + payload + [checksum]`. The checksum is the XOR of `0x6E`, `0x51` and each byte before it. Exact bytes:
  - Set 0x10 to 0: `84 03 10 00 00 A8`. To 95: `84 03 10 00 5F F7`. To 100: `84 03 10 00 64 CC`.
  - Get 0x10: `82 01 10 AC`.
- Reply: 11 bytes, `6E 88 02 <result> 10 <type> <max hi> <max lo> <cur hi> <cur lo> <checksum>`. The checksum is the XOR of `0x50` and bytes 0 to 9. Example for 95 of 100: `6E 88 02 00 10 00 00 64 00 5F 9F`. The null message is `6E 80 BE`.
- The Edge: brightness 95 of 100. A write call takes 2.3 to 2.5 ms and returns `kIOReturnSuccess` also when the monitor drops it. The read-back shows a new value after about 50 to 70 ms. A read takes 45 to 50 ms with a 40 ms wait. A retry waits 30 ms.
- Sets with no gap drop values. A gap of 50 ms gave 0 errors in 2 s drags at 20 and 40 sets/s.
- The Odyssey refuses I2C writes to `0x37` with `0xE0114000`. Its EDID read at `0x50` works.
- The registry walk (MonitorControl method): `IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, kIORegistryIterateRecursively)`. For each entry, `IOObjectGetClass`. An `IOMobileFramebufferShim` or `AppleCLCD2` entry gives `EDID UUID` (`IORegistryEntryCreateCFProperty`, a string). A `DCPAVServiceProxy` with `Location` = `External` (`IORegistryEntrySearchCFProperty`, not recursive) is the service. The spike reset the saved UUID after each proxy.
- `EDID UUID` text: `VVVVPPPP-…`. `VVVV` is the vendor ID. `PPPP` is the product ID with its two bytes swapped. The Edge has vendor `0x0E58` and product `0xED00`, so its UUID starts with `0E5800ED`. `CGDisplayVendorNumber` and `CGDisplayModelNumber` give the same two values.
- No TCC permission is necessary. The app is not sandboxed.

**Touch in another app (touch-click spike, 2026-12-11):**

- Method M1d: a `CGEvent` posted with `postToPid(pid)`, with these values set before the post:
  - `.mouseEventWindowUnderMousePointer` (field 91) and `.mouseEventWindowUnderMousePointerThatCanHandleThisEvent` (field 92) = the window number.
  - `CGEventField(rawValue: 51)!` = the window number. Field 51 has no public name. AppKit reads it as the window number of the event.
  - The private `CGEventSetWindowLocation`: `@convention(c) (CGEvent, CGPoint) -> Void`, loaded with `dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation")`. The location is the global point minus the window origin (top-left origin).
- Click: `CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown or .leftMouseUp, mouseCursorPosition: <global point>, mouseButton: .left)`, `.mouseEventClickState` = 1, `.mouseEventPressure` = 1 on the down event.
- Scroll: `CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)`, then `event.location = <global point>`.
- Without fields 51 and the window location, the event reaches the app with window number 0, and AppKit drops it.
- Activation: `NSRunningApplication(processIdentifier:)?.activate(options: [])` brought the app in front in 19 to 39 ms. The Accessibility fallback, `AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)`, took 22 to 31 ms.
- Without activation, Safari web content, TextEdit text and plain AppKit views ignore the click, and Chrome gives no text-input focus. Scroll works with no activation.
- A mouse drag fails in Chrome and Safari web content. The posted events moved the cursor in 0 of 30 runs of each case.
- The window list: `CGWindowListCopyWindowInfo`. The keys are `kCGWindowNumber`, `kCGWindowOwnerPID`, `kCGWindowLayer` and `kCGWindowBounds` (a dictionary with `X`, `Y`, `Width` and `Height`, global, top-left origin).
- `postToPid` needs the Accessibility permission. `CGPreflightPostEventAccess()` reads it with no prompt.

## Review Focus

1. **Touch sample times that do not go up.** Two samples with the same time, a sample older than the last one, or a frame tick before the lift. Expected: no NaN, no infinite speed, no negative frame step, and no second momentum event for the same tick time. Task 1 tests `timeGoesBack`. Task 2 tests `tickClockOddities`.
2. **The default output device changes during a volume drag** (headphones plugged in). Expected: the next `set` goes to the new device only, and the listeners of the old device go away. Task 9 tests `deviceChangeMidDrag`.
3. **The Edge does not answer, or goes away, during a brightness drag.** Expected: no write before a first good read, a failed read gives `no-answer`, and the next read connects again. No write goes to another monitor. Task 10 tests `setBeforeReadFails` and `displayChangeReconnects`.
4. **A stale `core.volume` or `core.edge-brightness` in `state.json` from the last run.** Expected: the slider never shows a value that no service read in this run. Task 9 deletes both topics at launch, and Task 10 tests `noEdgeReplacesStaleValue`.
5. **The target app quits between the window pick and the post.** Expected: the sink drops the rest of that tap with a debug log, and the next tap works. Task 11 tests `appGoneQuiet`.

---

### Task 1: Fling velocity and the momentum curve

**Files:**
- Modify: `Sources/EdgeCore/TouchInterpreter.swift` (`TouchTuning`: the values of the table above)
- Create: `Sources/EdgeCore/Momentum.swift`
- Test: `Tests/EdgeCoreTests/MomentumTests.swift`

**Interfaces:**
- Produces:
  - `public struct VelocityWindow: Sendable, Equatable` with `public init()`, `public mutating func add(y: CGFloat, time: TimeInterval)` and `public func velocity(unit: CGFloat) -> CGFloat`.
    - `add` drops each sample older than `velocityWindowSeconds` before the newest. A sample exactly that old stays. A sample with a time before the newest clears the window, then stays as its only sample. At most `velocitySampleLimit` samples stay; the oldest goes first.
    - `velocity` is (newest y − oldest y) / (newest time − oldest time). It is 0 with fewer than two samples or a span of 0. It is limited to ±`maxFlingSpeed × unit`.
  - `public struct MomentumCurve: Sendable, Equatable` with:
    - `public init?(velocity: CGFloat, unit: CGFloat)`: nil when `|velocity| < minFlingSpeed × unit`. It does not limit the speed; the interpreter does.
    - `public let velocity: CGFloat`
    - `public let duration: TimeInterval`: the time when `|v(t)| < momentumStopSpeed × unit`, at most `momentumMaxSeconds`.
    - `public func distance(at t: TimeInterval) -> CGFloat`: signed points. `t` is clamped to `0...duration`.

The closed form, with `r = momentumDecayPerMs` and `t` in seconds:

```swift
// v(t) = v0 × r^(t × 1000) points/s
distance(t) = velocity * (pow(r, t * 1000) - 1) / (1000 * log(r))
duration    = min(log(stop / |velocity|) / log(r) / 1000, momentumMaxSeconds)
```

- [ ] **Step 1: Write the tests that fail** (`@Suite struct MomentumTests`):
  - `velocityFromSamples`: y 0, 10, 20 at t 0, 0.008, 0.016 give 1250 with unit 1.
  - `windowBoundary`: y 0 at t 0 and y 100 at t 0.1 give 1000. Then add y 100 at t 0.1001: the first sample drops, and the velocity is 0.
  - `tooFewSamples`: no sample gives 0. One sample gives 0. Two samples with the same time give 0, not NaN.
  - `speedLimit`: y 0 at t 0 and y 1000 at t 0.01 give 6000 with unit 1 and 12000 with unit 2. The same move upward gives −6000.
  - `timeGoesBack` (Review Focus 1): samples at t 0.1 and t 0.2, then a sample at t 0.05. The velocity is 0 and finite.
  - `curveDistance`: velocity 1000, unit 1: `distance(at: 1.0/60)` ≈ 16.392 and `distance(at: duration)` ≈ 489.51 (±0.01). Velocity −1000 gives −489.51. `distance(at: -1)` is 0.
  - `endsBelowStopSpeed`: velocity 1000 gives `duration` ≈ 1.9541 (±0.001). Velocity 6000 gives ≈ 2.8490.
  - `fourSecondLimit`: velocity 100 000 gives `duration` 4, and `distance(at: 5) == distance(at: 4)`.
  - `startThreshold`: 149 gives nil and 150 does not, with unit 1. With unit 2, 299 gives nil and 300 does not. −150 does not give nil.
- [ ] **Step 2: Run** `swift test --filter MomentumTests`. Expected: build failure, `VelocityWindow` is not defined.
- [ ] **Step 3: Implement** the constants, `VelocityWindow` and `MomentumCurve`.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the fling velocity and the momentum curve`.

### Task 2: Momentum in the touch interpreter

**Files:**
- Modify: `Sources/EdgeCore/TouchInterpreter.swift`
- Test: `Tests/EdgeCoreTests/TouchInterpreterTests.swift`

**Interfaces:**
- Consumes: `VelocityWindow`, `MomentumCurve`, the `TouchTuning` values (Task 1).
- Produces:
  - `public enum MomentumPhase: Sendable, Equatable { case begin, `continue`, end }`
  - `TouchOutput.momentum(dy: CGFloat, phase: MomentumPhase)`
  - `public mutating func tick(time: TimeInterval) -> [TouchOutput]`
  - `public var needsFrames: Bool { get }`: true only in `coasting`.
  - `public mutating func stopMomentum() -> (outputs: [TouchOutput], stopped: Bool)`
  - `reset()` in `coasting` gives `[.momentum(dy: 0, phase: .end)]`. `reset()` also clears the stop mark.

Rules (spec §6.3):
- The `scrolling` state keeps a `VelocityWindow`. It adds the sample that begins the scroll and each later down sample, also a sample with dy 0. The release sample does not count.
- A scroll lift makes `MomentumCurve(velocity: window.velocity(unit:), unit:)`. Nil gives `[.scroll(dy: 0, phase: .ended)]`, as today.
- Else the state is `coasting(curve, liftTime, sentUntil)` and the lift gives `[.scroll(dy: 0, phase: .ended), .momentum(dy: curve.distance(at: momentumFirstStep), phase: .begin)]`. `sentUntil` is `momentumFirstStep`.
- `tick(time:)` in `coasting`: `elapsed = min(time − liftTime, curve.duration)`. If `elapsed <= sentUntil`, it gives `[]`. Else it gives `.momentum(dy: distance(elapsed) − distance(sentUntil), phase:)` and sets `sentUntil = elapsed`. The phase is `.end` when `elapsed == duration`; the state is then `idle`. Else it is `.continue`. In other states, `tick` gives `[]`.
- `stopMomentum()` in `coasting` gives `([.momentum(dy: 0, phase: .end)], true)`, sets `idle`, and marks the next touch as a stop touch. In other states it gives `([], false)` and changes nothing.
- `handle(down: true, …)` in `coasting` first does what `stopMomentum()` does, so a caller that forgets the call still gets no tap. `handle(down: false, …)` in `coasting` gives `[]`.
- A stop touch gives no `press`. The `pressing` and `locked` states keep a `pressed: Bool`. With `pressed == false`, the paths that give `.release` or `.cancelPress` give nothing in their place. The axis rule and the swipe still apply. The mark holds for one touch only.

- [ ] **Step 1: Write the tests that fail.** Use the `Feeder` of the suite (8 ms steps). A "flick" is a down at (500, 100), then y + 12 for each sample until 10 samples after the scroll begins, then a lift: 1500 points/s.
  - `flickGivesMomentum`: the lift gives `.scroll(dy: 0, phase: .ended)`, then `.momentum(phase: .begin)` with dy ≈ 24.588 (±0.01). Ticks at lift + k/60 give `.continue` outputs, then exactly one `.end`. After the `.end`, `needsFrames` is false, and the next tick gives `[]`.
  - `totalSameAtAnyRate`: the same flick with ticks at 30 Hz, at 60 Hz, and at 60 Hz with the 10th tick left out. In each run, the sum of all momentum dy ≈ 739.26, equal to `MomentumCurve(velocity: 1500, unit: 1)!.distance(at: duration)` (±0.001).
  - `slowLiftNoMomentum`: y + 1 per sample (125 points/s) after the scroll begins. The lift gives only `[.scroll(dy: 0, phase: .ended)]`, and `needsFrames` is false.
  - `pauseBeforeLiftNoMomentum`: a flick, then 15 still samples (120 ms), then the lift. No momentum.
  - `stopMomentumInCoasting`: after a flick, `stopMomentum()` gives `([.momentum(dy: 0, phase: .end)], true)`, `needsFrames` is false, and a tick gives `[]`. In `idle`, it gives `([], false)`.
  - `stopTouchGivesNoTap`: after the stop, a still touch gives `[]` at the down and `[]` at the lift.
  - `stopTouchCanScroll`: after the stop, a vertical drag gives `.scroll(phase: .began)` with no `.cancelPress` before it, and no `.release` at its lift.
  - `stopTouchCanSwipe`: after the stop, a left drag of 150 points gives `[.page(.next)]` at the lift and no `.cancelPress`.
  - `stopTouchHoldGivesNothing`: after the stop, a still touch of 0.6 s gives `[]` at its lift.
  - `markLastsOneTouch`: after the stop touch ends, a still touch gives `.press` and `.release`.
  - `resetInCoasting`: after a flick, `reset()` gives `[.momentum(dy: 0, phase: .end)]`. After `stopMomentum()` and then `reset()`, a still touch gives `.press` and `.release`.
  - `downInCoastingStops`: after a flick, `handle(down: true, …)` gives `[.momentum(dy: 0, phase: .end)]` and no `.press`.
  - `tickClockOddities` (Review Focus 1): a second tick with the same time gives `[]`. A tick with a time before the lift gives `[]`. A tick in `idle` gives `[]`.
- [ ] **Step 2: Run** `swift test --filter TouchInterpreterTests`. Expected: build failure, `momentum` is not a member of `TouchOutput`.
- [ ] **Step 3: Implement** the state, the outputs, `tick`, `needsFrames`, `stopMomentum` and the stop mark.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, also the M4 interpreter tests. 0 warnings. `TouchInjector.send` must stay exhaustive: add a `.momentum` case that does nothing until Task 13.
- [ ] **Step 5: The lead commits** `Add momentum to touch scroll`.

### Task 3: Drag targets in the touch interpreter

**Files:**
- Modify: `Sources/EdgeCore/TouchInterpreter.swift`
- Test: `Tests/EdgeCoreTests/TouchInterpreterTests.swift`

**Interfaces:**
- Consumes: `TouchTuning.dragDeadZone` (Task 1), the stop mark (Task 2).
- Produces:
  - `public mutating func handle(down: Bool, point: CGPoint, time: TimeInterval, onDragTarget: Bool = false) -> [TouchOutput]`. Only the first down sample of a touch reads `onDragTarget`.
  - `TouchOutput.dragChanged(CGPoint)` and `TouchOutput.dragEnded(CGPoint)`.

Rules (spec §7.2), with new states `targetPressing(start, time, held)`, `dragging(last)` and `inert`:
- Down on a target gives `[.press(point)]` and `targetPressing`.
- A sample past `dragDeadZone × unit` from the start, in any direction, sets `dragging(last: point)` and gives `[.dragChanged(point)]`. Each later down sample gives `[.dragChanged(point)]`. Slop, axis, swipe, scroll and momentum do not apply.
- In `targetPressing`, a still finger past `holdSeconds` sets `held`. A later move still starts `dragging`.
- A lift in `targetPressing` gives `[.release(start)]`, or `[.cancelPress]` when `held`.
- A lift in `dragging` gives `[.dragEnded(last)]`, where `last` is the last down point.
- `reset()` gives `[.cancelPress]` in `targetPressing` and `[.dragEnded(last)]` in `dragging`.
- **Your call, spec gap:** a stop touch that starts on a target goes to `inert`. It gives no output up to its lift. Rule 4 of spec §6.3 forbids its press, and a slider allows no scroll or swipe.

- [ ] **Step 1: Write the tests that fail:**
  - `targetTap`: a down on a target at (500, 300) gives `[.press]`. Three samples within 3 points give `[]`. The lift gives `[.release(CGPoint(x: 500, y: 300))]`.
  - `targetDrag`: a down, then (505, 300) gives `[.dragChanged(505, 300)]`, then (515, 300) gives `[.dragChanged(515, 300)]`. A lift at (520, 300) gives `[.dragEnded(515, 300)]`. No `.cancelPress`, and `needsFrames` is false.
  - `targetNoPageNoScroll`: a 300-point drag to the left gives no `.page` and no `.cancelPress`. A fast 200-point vertical drag gives no `.scroll` and no `.momentum`.
  - `targetHoldThenRelease`: still for 0.6 s, then a lift, gives `[.cancelPress]` at the lift.
  - `targetHoldThenMove`: still for 0.6 s, then + 20 points, gives `.dragChanged`. The lift gives `.dragEnded`.
  - `deadZoneUsesUnit`: with unit 2, a move of 6 points gives no drag, and a move of 9 points gives a drag.
  - `onDragTargetReadOnce`: a touch with `onDragTarget: false` at the down and `true` later is a normal vertical scroll.
  - `resetOnTarget`: `reset()` in `dragging` gives `[.dragEnded(last)]`. In `targetPressing` it gives `[.cancelPress]`.
  - `stopTouchOnTarget`: after `stopMomentum()` returns `true`, a touch with `onDragTarget: true` that moves 100 points gives `[]` at each sample and at the lift.
- [ ] **Step 2: Run** `swift test --filter TouchInterpreterTests`. Expected: build failure, `dragChanged` is not a member.
- [ ] **Step 3: Implement** the parameter, the states and the outputs. Add `.dragChanged` and `.dragEnded` cases that do nothing to `TouchInjector.send` until Task 13.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add slider drag targets to the touch interpreter`.

### Task 4: Touch gate for other apps and Dashboard On/Off

**Files:**
- Modify: `Sources/EdgeCore/TouchGate.swift`
- Test: `Tests/EdgeCoreTests/TouchGateTests.swift`

**Interfaces:**
- Produces:
  - `SessionConditions.touchOtherApps: Bool` (default `false`) and `SessionConditions.dashboardOn: Bool` (default `true`). Add both as the last `init` parameters, with these defaults.
  - `TouchDecision.otherApp`
  - `public var currentDecision: TouchDecision { get }`: the result of the rules now, with no latch. `decide(down:)` uses it.

The rule order (spec §8): 1. displays asleep: `wakeAndDrop`. 2. locked, screen saver or session not active: `drop`. 3. `!panelOnEdge`: `drop`. 4. `!dashboardOn`: `otherApp` if `touchOtherApps`, else `drop`. 5. `edgeUnlocked && !panelSpaceVisible`: `otherApp` if `touchOtherApps`, else `drop`. 6. `deliver`.

- [ ] **Step 1: Write the tests that fail:**
  - `ruleOrder`: one `#expect` for each row. Each row has `panelOnEdge` true unless the row says other.
    - asleep and locked: `wakeAndDrop`.
    - locked, unlocked Edge, hidden Space, `touchOtherApps`: `drop`. The same with the screen saver, and with the session not active.
    - `panelOnEdge` false, unlocked Edge, hidden Space, `touchOtherApps`: `drop`.
    - unlocked Edge, hidden Space, `touchOtherApps`: `otherApp`. Without `touchOtherApps`: `drop`.
    - unlocked Edge, Space visible, `touchOtherApps`: `deliver`.
    - locked Edge (`edgeUnlocked` false), `panelSpaceVisible` false, `touchOtherApps`: `deliver`.
    - dashboard off: `drop`. Dashboard off with `touchOtherApps`: `otherApp`. Dashboard off, locked, `touchOtherApps`: `drop`. Dashboard off, asleep: `wakeAndDrop`.
  - `otherAppLatches`: `otherApp` at the down. Then `touchOtherApps` goes false: the next samples still give `otherApp` up to the release. The next touch gives `drop`.
  - `dashboardOffLatches`: a touch delivered at the down stays `deliver` when `dashboardOn` goes false mid-touch. The next touch gives `drop`.
  - `currentDecisionHasNoLatch`: during a delivered touch, a lock makes `currentDecision` give `drop`, while `decide(down: true)` still gives `deliver`.
- [ ] **Step 2: Run** `swift test --filter TouchGateTests`. Expected: build failure.
- [ ] **Step 3: Implement** the inputs, the case and the order. Change an M4 test only when it expected the old order, and record it in `m6-deviations.md`. `TouchInjector` must compile: treat `.otherApp` as `.drop` until Task 14.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the other-app and dashboard rules to the touch gate`.

### Task 5: The `level` action

**Files:**
- Create: `Sources/EdgeCore/LevelControl.swift`
- Modify: `Sources/EdgeCore/Action.swift`, `Sources/EdgeCore/LaunchMode.swift`, `Sources/EdgeServices/ActionRunner.swift`, `Sources/EdgeServices/PrivateModeExecutors.swift`
- Test: `Tests/EdgeCoreTests/ActionDecodeTests.swift`, `Tests/EdgeCoreTests/LaunchModeTests.swift`, `Tests/EdgeServicesTests/ActionRunnerTests.swift`, `Tests/EdgeServicesTests/RequestHandlerTests.swift`

**Interfaces:**
- Produces:
  - `public enum LevelControl: String, Sendable, Hashable, CaseIterable, Decodable { case volume, edgeBrightness }` with `public var topic: Topic` (`core.volume`, `core.edge-brightness`), `public var defaultLabel: String` (`Volume`, `Edge`) and `public var problemText: String` (`No volume control`, `Edge does not answer`).
  - `public enum LevelOp: Sendable, Hashable { case set(value: Double, final: Bool); case toggleMute }`
  - `Action.level(control: LevelControl, op: LevelOp)` with `kind == "level"`. JSON keys: `control`, `op` (`set` or `toggle-mute`), `value`, `final` (default `true`).
  - Decode errors: no `control` or an unknown one; an unknown `op`; `set` with no `value`, a value that is not finite, or a value outside `0...1`; `toggle-mute` with `edgeBrightness`.
  - `LaunchMode.controlsVolume` and `LaunchMode.controlsEdgeBrightness`: `!isPrivate`.
  - `struct LevelNotAvailable: FixedCauseError` with the cause `not available`. `ActionRunner.execute` gives it for `.level` until Task 9.

- [ ] **Step 1: Write the tests that fail:**
  - `ActionDecodeTests.decodesLevel`: the two spec examples of §7.4 give `.level(control: .volume, op: .set(value: 0.4, final: true))` and `.level(control: .volume, op: .toggleMute)`. No `final` gives `true`. `"final": false` gives `false`. Values 0 and 1 decode.
  - `ActionDecodeTests.levelErrors`: each throws: `set` with no `value`; `-0.1`; `1.1`; `1e999`; `"value": "x"`; `"control": "brightness"`; `"op": "mute"`; `toggle-mute` with `edgeBrightness`. Also `JSONValue.object([… "value": .number(.nan)]).decode(Action.self)` throws.
  - `LaunchModeTests`: private mode gives `controlsVolume` and `controlsEdgeBrightness` false. The normal mode gives true.
  - `ActionRunnerTests.levelNotAvailable`: the layout origin gives `.failed("not available")`.
  - `RequestHandlerTests.levelActionForbidden`: the socket action `{"kind":"level","control":"edgeBrightness","op":"set","value":0.3}` gives `forbidden`.
- [ ] **Step 2: Run** `swift test --filter "ActionDecodeTests|LaunchModeTests|ActionRunnerTests|RequestHandlerTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the types, the decode, the flags and the `.level` case.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the level action`.

### Task 6: DDC packets, the Edge match and the write throttle

**Files:**
- Create: `Sources/EdgeCore/DDC.swift`, `Sources/EdgeCore/LevelThrottle.swift`
- Test: `Tests/EdgeCoreTests/DDCTests.swift`, `Tests/EdgeCoreTests/LevelThrottleTests.swift`

**Interfaces:**
- Produces:
  - `public enum DDCPacket` with `chipAddress: UInt32 = 0x37`, `dataAddress: UInt32 = 0x51`, `edidAddress: UInt32 = 0x50`, `brightness: UInt8 = 0x10`, `replyLength = 11`, and:
    - `public static func set(vcp: UInt8, value: Int) -> [UInt8]?`: nil unless `vcp == 0x10` and `value` is in `0...0xFFFF`.
    - `public static func get(vcp: UInt8) -> [UInt8]?`: nil unless `vcp == 0x10`.
    - `public static func parseReply(_ bytes: [UInt8]) -> VCPReading?`: nil unless the count is 11, byte 1 is `0x88`, byte 2 is `0x02`, byte 3 (result) is 0, byte 4 is `0x10`, the checksum is correct, `max > 0` and `current <= max`.
  - `public struct VCPReading: Sendable, Equatable { public var current: Int; public var max: Int }`
  - `public struct DisplayIDs: Sendable, Hashable { public var vendor: UInt32; public var product: UInt32 }`
  - `public enum EDIDIdentity`:
    - `public static let edge = DisplayIDs(vendor: 0x0E58, product: 0xED00)`
    - `public static func ids(fromUUID text: String) -> DisplayIDs?`: the text must be 36 characters, in the form 8-4-4-4-12, hex digits in any case. Vendor = characters 0–3. Product = characters 4–7 with the two bytes swapped.
    - `public static func headerMatches(_ bytes: [UInt8], ids: DisplayIDs) -> Bool`: at least 12 bytes. Bytes 0–7 are `00 FF FF FF FF FF FF 00`. Bytes 8–9 are the vendor, big-endian. Bytes 10–11 are the product, little-endian.
  - `public enum AVServiceMatch` with `public enum Entry: Sendable, Equatable { case framebuffer(edidUUID: String?), proxy(external: Bool), other }` and `public static func pick(_ entries: [Entry], ids: DisplayIDs) -> Int?`. A framebuffer saves its UUID. A proxy takes the saved UUID and clears it. The result is the index of the first external proxy whose UUID gives `ids`.
  - `public struct LevelThrottle<Value: Sendable & Equatable>: Sendable, Equatable` with `public static var edgeBrightnessGap: TimeInterval { 0.05 }`, `public static var frameGap: TimeInterval { 1.0 / 60 }`, `public init(gap: TimeInterval)`, and:
    - `public mutating func offer(_ value: Value, final: Bool)`: the newest offer replaces a value that waits.
    - `public mutating func take(now: TimeInterval) -> ThrottledValue<Value>?`: the value that waits, when no take returned a value yet or `now >= last + gap`. A returned value counts as sent at `now`.
    - `public func nextTime() -> TimeInterval?`: nil when no value waits.
  - `public struct ThrottledValue<Value: Sendable & Equatable>: Sendable, Equatable { public var value: Value; public var final: Bool }`

**Your call, spec gap:** the byte order of the EDID vendor and product bytes is not in the spec. The rule above is the EDID standard, and Task 17 confirms it on the Edge.

- [ ] **Step 1: Write the tests that fail.** Use the exact bytes of "Spike facts".
  - `setPackets`: values 0, 95 and 100 give the three set packets.
  - `getPacket`: gives `[0x82, 0x01, 0x10, 0xAC]`.
  - `onlyBrightnessCode`: `set(vcp: 0x12, value: 50)`, `set(vcp: 0xD6, value: 1)`, `get(vcp: 0x12)`, `set(vcp: 0x10, value: -1)` and `set(vcp: 0x10, value: 0x10000)` each give nil.
  - `parsesReply`: the example reply gives `VCPReading(current: 95, max: 100)`.
  - `refusesBadReplies`: each gives nil: checksum `0x9E`; VCP code `0x12` (with a correct checksum); byte 2 `0x03`; 10 bytes; result `0x01`; max 0; current 101 with max 100; `[0x6E, 0x80, 0xBE]`; the null message padded with zeros to 11 bytes. Compute each correct checksum with a helper in the test file.
  - `uuidIDs`: `"0E5800ED-0000-0000-0000-000000000000"` and its lowercase form give `EDIDIdentity.edge`.
  - `badUUID`: each gives nil: `""`, `"0E58"`, the 32 hex digits with no `-`, `"0E5800EG-0000-0000-0000-000000000000"`, and 37 characters.
  - `edidHeader`: `00 FF FF FF FF FF FF 00 0E 58 00 ED` matches `edge`. Each gives false: one header byte wrong; product bytes `ED 00`; 11 bytes; vendor `4C 2D`.
  - `registryPick`: [Odyssey framebuffer, external proxy, Edge framebuffer, external proxy] gives 3. [Edge framebuffer, internal proxy] gives nil. [external proxy] alone gives nil. [Edge framebuffer, other, external proxy] gives 2. [Edge framebuffer, internal proxy, external proxy] gives nil. A framebuffer with a bad UUID or a nil UUID gives nil.
  - `LevelThrottleTests.dragOfTwoSeconds`: gap 0.05. For i in 0..<240 at t = i/120: `offer(i % 101, final: false)`, then `take(now: t)`. At t = 2.0, `offer(42, final: true)`, then `take` at `nextTime()` until nil. At most 41 values come out, and the last is `ThrottledValue(value: 42, final: true)`.
  - `firstOfferAtOnce`: the first `take(now: 0)` returns the first offer.
  - `newestWins`: offers 10 and 20 inside the gap. A take after the gap returns 20, the next take returns nil, and `nextTime()` is nil.
- [ ] **Step 2: Run** `swift test --filter "DDCTests|LevelThrottleTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the packets, the parse, the identity, the pick and the throttle.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the DDC packets, the Edge match and the write throttle`.

### Task 7: Slider config, level topics, slider math and drag targets

**Files:**
- Create: `Sources/EdgeCore/Slider.swift`, `Sources/EdgeCore/LevelTopics.swift`
- Test: `Tests/EdgeCoreTests/SliderTests.swift`, `Tests/EdgeCoreTests/LevelTopicsTests.swift`

**Interfaces:**
- Consumes: `LevelControl`, `Action.level` (Task 5), `VCPReading` (Task 6), `GridMetrics.rect(for:)`, `BoundedText.cut`.
- Produces:
  - `public struct SliderConfig: Decodable, Sendable, Equatable { public var control: LevelControl; public var label: String; public var muteTap: Bool }`, with `maxLabelLength = 40`. `label` defaults to `control.defaultLabel` and is cut with `BoundedText.cut`. `muteTap` defaults to `true` for `volume` and `false` for `edgeBrightness`. `muteTap: true` with `edgeBrightness` is a decode error.
  - `public enum SliderMath`:
    - `public static func level(start: Double, dx: CGFloat, trackLength: CGFloat, deadZone: CGFloat) -> Double`: `start + sign(dx) × max(0, |dx| − deadZone) / trackLength`, clamped to `0...1`. A `trackLength` that is not finite or not above 0 gives `start`.
    - `public static func isTap(from: CGPoint, to: CGPoint, deadZone: CGFloat) -> Bool`: distance ≤ `deadZone`.
  - `public enum DragTargets { public static func contains(_ point: CGPoint, layout: ValidatedLayout?, pageIndex: Int, metrics: GridMetrics) -> Bool }`: true for a point in `metrics.rect(for:)` of a `core.slider` on that page with no placed problem and a config that decodes. `point` has a top-left origin in the panel content.
  - `public enum LevelReading: Sendable, Equatable { case level(Double, muted: Bool); case problem; public static func parse(_ value: JSONValue?) -> LevelReading }`. `.level` needs a finite number `level` in `0...1`. `muted` is a bool, or absent for `false`. Each other value gives `.problem`.
  - `public enum LevelTopicValue` with `volume(level: Double, muted: Bool) -> JSONValue`, `noVolumeControl: JSONValue`, `edgeBrightness(_ reading: VCPReading) -> JSONValue` and `noAnswer: JSONValue`, in the shapes of spec §7.5.
  - `public enum LevelServices`:
    - `public static func wanted(_ layout: ValidatedLayout?) -> Set<LevelControl>`: the controls of each `core.slider` with no problem and a good config, and of each `level` action in the `action` or `holdAction` of a `core.button` with no problem, also inside a `multi`. Decode the action from the config with `Action`. A nil layout gives `[]`.
    - `public static func sliders(onPage index: Int, of layout: ValidatedLayout?) -> Set<LevelControl>`

- [ ] **Step 1: Write the tests that fail:**
  - `configDecode`: the spec example gives `volume`, `"Volume"` and `muteTap` true. `{"control":"edgeBrightness"}` gives `"Edge"` and `muteTap` false. A 60-character label is cut to 40. `"label": ""` stays `""`.
  - `configErrors`: each throws: `{}`; `"control": "brightness"`; `"control": 3`; `"label": 5`; `"muteTap": "yes"`; `edgeBrightness` with `"muteTap": true`.
  - `relativeChange`: start 0.5, dx 104, track 400, dead zone 4 gives 0.75.
  - `deadZoneNoJump`: dx 3, 4 and −4 give 0.5. dx 5 gives 0.5025.
  - `clampAndReturn`: start 0.9 with dx 204 gives 1.0, and dx 1000 gives 1. dx 24 gives 0.95. dx −1000 gives 0.
  - `badTrack`: track 0, −5 and `.nan` give the start.
  - `tapRule`: 4 points gives true. 5 points gives false.
  - `dragTargetHit`: a grid of 16 × 4 in a 2560 × 720 container. A slider at `[10, 3, 3, 1]`. Point (1700, 600) gives true. (1500, 600) gives false. (1602, 600) in the 4-point inset gives false.
  - `dragTargetProblems`: the same slider with `{"control":"x"}`, or with the placed problem `.overlaps("a")`, gives false. A `core.button` at the point gives false.
  - `dragTargetPages`: a slider on page 1. Page 0 gives false, page 1 gives true, page 5 gives false, and a nil layout gives false.
  - `LevelTopicsTests.readingParse`: `{"level":0.42,"muted":false}` gives `.level(0.42, muted: false)`. `{"level":0.95,"raw":95,"max":100}` gives `.level(0.95, muted: false)`. `.problem` for each: `{"problem":"no-answer"}`, nil, level 1.5, level −0.1, level `"x"`, `"muted": "no"`, `.string("x")` and `{}`.
  - `topicValues`: `volume(level: 0.42, muted: false)` is `{"level":0.42,"muted":false}`. `edgeBrightness(VCPReading(current: 95, max: 100))` is `{"level":0.95,"raw":95,"max":100}`. `noAnswer` is `{"problem":"no-answer"}`. `noVolumeControl` is `{"problem":"no-volume-control"}`. Each value parses back to the expected reading.
  - `startRule`: a volume slider only gives `[.volume]`. A button whose `action` is `level` with `edgeBrightness` gives `[.edgeBrightness]`. A button whose `holdAction` is a `multi` with a `level` of `volume` gives `[.volume]`. A layout with no slider and no `level` gives `[]`. Nil gives `[]`. A slider with a placed problem gives `[]`. A `level` of `volume` never gives `edgeBrightness`.
  - `slidersOnPage`: page 0 with a volume slider and page 1 with a brightness slider. Page 1 gives `[.edgeBrightness]`. Page 9 gives `[]`.
- [ ] **Step 2: Run** `swift test --filter "SliderTests|LevelTopicsTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the config, the math, the targets, the reading, the values and the start rule.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the slider config, math, topics and drag targets`.

### Task 8: Window pick

**Files:**
- Create: `Sources/EdgeCore/WindowPick.swift`
- Test: `Tests/EdgeCoreTests/WindowPickTests.swift`

**Interfaces:**
- Produces:
  - `public struct WindowEntry: Sendable, Equatable { public var number: UInt32; public var pid: Int32; public var layer: Int; public var bounds: CGRect }`
  - `public enum WindowPick` with `maxEntries = 500` and:
    - `public static func entries(from raw: [[String: Any]]) -> [WindowEntry]`: reads the first 500 raw entries only, in order. It skips an entry with an absent field, a value of a wrong type, a bound that is not finite, or a width or height that is not above 0. The keys are the literal strings `"kCGWindowNumber"`, `"kCGWindowOwnerPID"`, `"kCGWindowLayer"` and `"kCGWindowBounds"` with `"X"`, `"Y"`, `"Width"` and `"Height"`. Read numbers with `as? NSNumber`.
    - `public static func pick(_ entries: [WindowEntry], at point: CGPoint, ownPID: Int32) -> Result`
    - `public enum Result: Sendable, Equatable { case window(number: UInt32, pid: Int32, location: CGPoint); case drop(DropReason) }`
    - `public enum DropReason: Sendable, Equatable { case ownWindow, notNormalLayer, noWindow }`
  - The pick looks at the first entry whose bounds contain the point. Own pid gives `.drop(.ownWindow)`. A layer other than 0 gives `.drop(.notNormalLayer)`. No entry gives `.drop(.noWindow)`. Else the location is the point minus the bounds origin.

- [ ] **Step 1: Write the tests that fail:**
  - `frontToBack`: two app windows of pids 501 and 502 contain (3000, 1500). The first in the list wins. Its origin (2800, 1440) gives the location (200, 60).
  - `ownWindowDrops`: the top window has `ownPID`, and an app window lies behind it. The result is `.drop(.ownWindow)`.
  - `layerDrops`: the top window has layer 25, and a layer-0 window lies behind it. The result is `.drop(.notNormalLayer)`.
  - `noWindow`: an empty list, and a list with no window at the point, give `.drop(.noWindow)`.
  - `badEntries`: entries with no number, a pid as a string, no bounds, a width of `"x"`, a width of −5 and an `X` of NaN are skipped. A good entry after them is the result.
  - `entryLimit`: 600 raw entries with the target at index 550 gives `.drop(.noWindow)`. The target at index 499 gives the window.
- [ ] **Step 2: Run** `swift test --filter WindowPickTests`. Expected: build failure.
- [ ] **Step 3: Implement** `WindowPick`.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the window pick for touch in other apps`.

### Task 9: Volume service and the level route

**Files:**
- Create: `Sources/EdgeServices/VolumeService.swift`, `Sources/EdgeServices/CoreAudioOutput.swift`
- Modify: `Sources/EdgeServices/ActionRunner.swift`, `Sources/EdgeServices/EdgeLog.swift` (`volume`), `Sources/EdgeShell/AppDelegate.swift`
- Test: `Tests/EdgeServicesTests/VolumeServiceTests.swift`, `Tests/EdgeServicesTests/ActionRunnerTests.swift`

**Interfaces:**
- Consumes: `LevelControl`, `LevelOp`, `LevelNotAvailable` (Task 5), `LevelTopicValue`, `LevelServices.wanted` (Task 7).
- Produces:
  - `public protocol LevelControlling: Sendable { func perform(_ op: LevelOp) async throws }`
  - `ActionRunner.init` gets a last parameter `levels: [LevelControl: any LevelControlling] = [:]`. `.level` calls `perform`. A control with no entry fails with `LevelNotAvailable`.
  - `public protocol AudioOutput: Sendable` with:
    - `func defaultOutputDevice() -> UInt32?`
    - `func hasVolume(device: UInt32, element: UInt32) -> Bool`, `func isVolumeSettable(device: UInt32, element: UInt32) -> Bool`
    - `func volume(device: UInt32, element: UInt32) -> Float?`, `func setVolume(_ value: Float, device: UInt32, element: UInt32) -> Bool`
    - `func isMuted(device: UInt32) -> Bool?`, `func setMuted(_ muted: Bool, device: UInt32) -> Bool`
    - `func deviceName(_ device: UInt32) -> String?`
    - `func observeDefaultDevice(_ onChange: @escaping @Sendable () -> Void)`
    - `func observe(device: UInt32, elements: [UInt32], _ onChange: @escaping @Sendable () -> Void)`, `func stopObserving(device: UInt32)`
  - `public actor VolumeService: LevelControlling` with `public init(store: StateStore, output: any AudioOutput)`, `public func start() async` and `public func stop() async`.
  - `public final class CoreAudioOutput: AudioOutput` (`public init()`): `kAudioHardwarePropertyDefaultOutputDevice` on `kAudioObjectSystemObject`, `kAudioDevicePropertyVolumeScalar` and `kAudioDevicePropertyMute` in `kAudioDevicePropertyScopeOutput`, `AudioObjectIsPropertySettable`, and `AudioObjectAddPropertyListenerBlock` on a private serial queue. Element 0 is `kAudioObjectPropertyElementMain`.
  - `EdgeLog.volume`.

Behaviour (spec §7.6):
- The elements: `[0]` when element 0 has a volume. Else the channels of `[1, 2]` that have a volume. The volume is settable when each element is settable. No device, no element, or no settable volume publishes `LevelTopicValue.noVolumeControl`.
- The level is the mean of the elements. NaN gives `noVolumeControl`. A value outside `0...1` is clamped. No mute property gives `muted: false`.
- `start()` reads, publishes, observes the default device and observes the device. A second `start()` does nothing.
- A default-device change stops the observation of the old device, observes the new one, reads and publishes. A device change reads and publishes.
- `perform(.set(value:final:))` sets each element, and sets `muted` false when it was true. Then it publishes. `perform(.toggleMute)` flips the mute and publishes. With no settable volume, both throw a `FixedCauseError` with the cause `no volume control`. With no mute property, `toggleMute` throws the cause `no mute`.
- Logs: device changes and the settable state at the info level, as fixed words. The device name at the debug level only, with `privacy: .private`.
- AppDelegate:
  - In the normal mode, before `layoutStore.start`, delete `core.volume` and `core.edge-brightness` from the store (Review Focus 4).
  - With `mode.controlsVolume`, make `VolumeService(store:output: CoreAudioOutput())` and give it to `ActionRunner(levels:)`.
  - In the layout callback, start it once when `LevelServices.wanted(snapshot.layout)` contains `.volume`.
  - Stop it in `applicationShouldTerminate`, as the weather service.

- [ ] **Step 1: Write the tests that fail.** The fake output keeps devices in a `Mutex`, records each call, and lets the test fire the saved callbacks.
  - `startPublishes`: device 7, element 0 at 0.42, settable, not muted. `core.volume` is `{"level":0.42,"muted":false}`.
  - `channelFallback`: element 0 has no volume. Channels 1 at 0.4 and 2 at 0.6 give level 0.5. `set(0.8)` sets both channels to 0.8.
  - `notSettable`: publishes `{"problem":"no-volume-control"}`, and `set` throws with the cause `no volume control`.
  - `noDevice`: a nil default device publishes the problem.
  - `deviceChangeMoves`: set the default to device 9 and fire the default-device callback. The fake shows `stopObserving(7)` and `observe(9)`, and the topic has the level of device 9.
  - `outsideChangePublishes`: set device 7 to 0.3 in the fake and fire its callback. The topic shows 0.3 within `waitLimit`.
  - `setUnmutes`: muted device. `set(0.6, final: false)` gives volume 0.6 and `muted` false.
  - `toggleMute`: not muted, then `toggleMute` gives `"muted": true` in the topic.
  - `badValues`: a volume of NaN publishes the problem. A volume of 1.3 publishes level 1.
  - `deviceChangeMidDrag` (Review Focus 2): `set(0.3)` on device 7. Then the default changes to 9 and the callback fires. `set(0.4)` changes device 9 only, and device 7 stays at 0.3.
  - `ActionRunnerTests.levelRoutes`: a fake `LevelControlling` for `.volume` gets `.set(value: 0.4, final: true)`. `.edgeBrightness` with no entry gives `.failed("not available")`.
- [ ] **Step 2: Run** `swift test --filter "VolumeServiceTests|ActionRunnerTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the protocols, the service, `CoreAudioOutput`, the route, the log category and the AppDelegate changes.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the volume service`.

### Task 10: Edge brightness service

**Files:**
- Create: `Sources/EdgeServices/EdgeBrightnessService.swift`, `Sources/EdgeServices/IOAVConnector.swift`
- Modify: `Sources/EdgeServices/EdgeLog.swift` (`brightness`), `Sources/EdgeWidgets/DashboardModel.swift` (`onPageChange`), `Sources/EdgeShell/AppDelegate.swift`
- Test: `Tests/EdgeServicesTests/EdgeBrightnessServiceTests.swift`, `Tests/EdgeWidgetsTests/DashboardModelTests.swift`

**Interfaces:**
- Consumes: `DDCPacket`, `VCPReading`, `DisplayIDs`, `EDIDIdentity`, `AVServiceMatch`, `LevelThrottle` (Task 6), `LevelTopicValue`, `LevelServices` (Task 7), `LevelControlling` (Task 9).
- Produces:
  - `public protocol DDCTransport: Sendable { func write(address: UInt32, offset: UInt32, bytes: [UInt8]) -> Int32; func read(address: UInt32, offset: UInt32, count: Int) -> (result: Int32, bytes: [UInt8]) }`. 0 is success (`kIOReturnSuccess`).
  - `public protocol DDCConnecting: Sendable { func connect(ids: DisplayIDs) -> (any DDCTransport)? }`
  - `public actor EdgeBrightnessService: LevelControlling` with `public init(store: StateStore, connector: any DDCConnecting, ids: @escaping @Sendable () async -> DisplayIDs?, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }, now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime })`, `public func start() async`, `public func refresh() async` and `public func displayChanged() async`.
  - `public struct IOAVConnector: DDCConnecting` (`public init()`): loads the three symbols with `dlsym` once. It walks the registry as in "Spike facts" and makes `[AVServiceMatch.Entry]`. It calls `IOAVServiceCreateWithService` only on the picked proxy. Then it reads 12 bytes at `edidAddress`, offset 0, and returns a transport only when `EDIDIdentity.headerMatches` is true. An absent symbol gives nil.
  - `DashboardModel.onPageChange: (@MainActor (Int) -> Void)?`: called when `pageIndex` gets a different value.
  - `EdgeLog.brightness`.

Behaviour (spec §7.7):
- All I2C work runs in one serial job chain of the actor. A write never comes between the request and the reply of a read.
- A read: `get` packet, sleep 40 ms, read 11 bytes, `parseReply`. Up to 3 tries, with a 30 ms sleep between tries. Success publishes `edgeBrightness(reading)` and keeps `max`. Failure of all tries publishes `noAnswer` and drops the transport.
- `start()` and `refresh()`: when no transport exists, call `ids()` and `connect(ids:)`. No ids or no transport publishes `noAnswer`. Else read.
- `displayChanged()` drops the transport, then does `refresh()`.
- `perform(.set(value:final:))`: with no reading, throw a `FixedCauseError` with the cause `no answer`, and write nothing. Else `raw = Int((value × max).rounded())`, clamped to `0...max`. Offer it to `LevelThrottle(gap: edgeBrightnessGap)` and return. The job chain takes values at `nextTime()` and writes `DDCPacket.set(vcp: DDCPacket.brightness, value: raw)`.
- After a final write: sleep 70 ms, read, publish. If the current value differs from `raw`, write once more, sleep 70 ms, read and publish. Never a third write.
- `perform(.toggleMute)` throws the cause `no mute`. (The decode refuses it; this is a guard.)
- Logs: the match result, each failure with its `IOReturn` code, and a read-back mismatch, at the info level. Levels and raw values at the debug level only.
- AppDelegate:
  - With `mode.controlsEdgeBrightness`, make the service with `IOAVConnector()` and an `ids` closure. The closure runs on the main actor. It finds the `NSScreen` whose `localizedName` contains `XENEON EDGE`, takes `NSScreenNumber`, and gives `CGDisplayVendorNumber` and `CGDisplayModelNumber`.
  - Give the service to `ActionRunner(levels:)`, and start it once when `LevelServices.wanted` contains `.edgeBrightness`.
  - Call `refresh()` at `didWakeNotification`. Call `displayChanged()` at `NSApplication.didChangeScreenParametersNotification`. Call `refresh()` from `model.onPageChange` when `LevelServices.sliders(onPage:of:)` contains `.edgeBrightness`.

- [ ] **Step 1: Write the tests that fail.** The fake transport records writes and reads in one ordered log, and answers reads from a queue of replies. The fake sleep records each duration. For `serialI2C`, a gated fake sleep waits until the test opens it.
  - `startReads`: a reply of 95/100 publishes `{"level":0.95,"raw":95,"max":100}`. The writes are `[get packet]`, and the sleeps are `[40 ms]`.
  - `readFailureNoAnswer`: three bad replies publish `{"problem":"no-answer"}` after exactly 3 get writes.
  - `noEdgeReplacesStaleValue` (Review Focus 4): the store holds an old `{"level":0.5,…}`. A connector that returns nil makes `start()` publish `noAnswer`.
  - `finalReadsBack`: after a read of 95/100, `perform(.set(value: 0.3, final: true))` writes the set packet for 30, sleeps 70 ms, then writes a get. The topic shows the reply.
  - `mismatchSetsOnce`: the read-back is 50 after a set of 30. One more set of 30 and one more get follow, then no write.
  - `onlyVCP10`: after 20 sets, each write has byte 2 `0x10` and byte 0 `0x84` or `0x82`.
  - `dragThrottled`: 20 sets with `final: false`, with the fake clock + 5 ms between them. The writes are at least 50 ms apart by the fake clock.
  - `serialI2C`: a set offered while a read waits in its 40 ms sleep gives its write after the read call in the log.
  - `setBeforeReadFails` (Review Focus 3): with no reading, `perform(.set(value: 0.5, final: true))` throws with the cause `no answer`, and the log has no write.
  - `displayChangeReconnects` (Review Focus 3): after `start()`, `displayChanged()` calls `connect` a second time before the next get write.
  - `DashboardModelTests.pageChangeCallback`: with two pages, `switchPage(.next)` calls `onPageChange(1)`. With one page, `switchPage(.next)` does not call it.
- [ ] **Step 2: Run** `swift test --filter "EdgeBrightnessServiceTests|DashboardModelTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the protocols, the service, the connector, the callback, the log category and the AppDelegate changes.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the Edge brightness service over DDC`.

### Task 11: Scroll event values and the other-app sink

**Files:**
- Create: `Sources/EdgeCore/ScrollEvents.swift`, `Sources/EdgeServices/OtherAppSink.swift`, `Sources/EdgeServices/OtherAppSystem.swift`
- Test: `Tests/EdgeCoreTests/ScrollEventsTests.swift`, `Tests/EdgeServicesTests/OtherAppSinkTests.swift`

**Interfaces:**
- Consumes: `TouchOutput`, `MomentumPhase` (Tasks 2–3), `WindowPick`, `WindowEntry` (Task 8).
- Produces:
  - `public struct ScrollRounder: Sendable, Equatable` with `public init()` and `public mutating func whole(_ dy: CGFloat, starts: Bool, ends: Bool) -> Int32`. `starts` clears the rest before the add. `ends` clears the rest after the round. The result is clamped to the `Int32` range. This is the round of `TouchInjector.sendScroll` today.
  - `public enum ScrollEventValues { public static func scrollPhase(_ phase: ScrollPhase) -> Int64; public static func momentumPhase(_ phase: MomentumPhase) -> Int64 }`: 1, 2, 4 for `began`, `changed`, `ended`. 1, 2, 3 for `begin`, `continue`, `end`.
  - `@MainActor public protocol WindowListing: AnyObject { func windows() -> [WindowEntry] }`
  - `public protocol AppFronting: Sendable { func activate(pid: Int32, limit: Duration) async -> Bool; func setFrontmost(pid: Int32) async }`
  - `public struct OtherAppEvent: Sendable, Equatable` with `public enum Kind: Sendable, Equatable { case mouseDown, mouseUp, scroll(dy: Int32, scrollPhase: Int64, momentumPhase: Int64) }`, `kind`, `pid: Int32`, `windowNumber: UInt32`, `globalPoint: CGPoint` and `windowLocation: CGPoint`.
  - `public protocol OtherAppPosting: Sendable { var isAvailable: Bool { get }; func post(_ event: OtherAppEvent) -> Bool }`
  - `@MainActor public final class OtherAppSink` with `public init(windows: any WindowListing, fronting: any AppFronting, poster: any OtherAppPosting, ownPID: Int32, activationLimit: Duration = .milliseconds(150))`, `public func send(_ output: TouchOutput, at globalPoint: CGPoint)` and `public func drain() async`.
  - Real types in `OtherAppSystem.swift`:
    - `SystemWindowList`: `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)`, then `WindowPick.entries(from:)`.
    - `SystemAppFronting`: method A, then a wait for `NSWorkspace.didActivateApplicationNotification` of that pid with the limit. `setFrontmost` is method F. See "Spike facts".
    - `PrivateEventPoster`: `isAvailable` is `CGEventSetWindowLocation` loaded and `CGPreflightPostEventAccess()`. `post` makes the M1d event of "Spike facts", sets fields 91, 92 and 51 and the window location, and calls `postToPid`. A scroll gets `.scrollWheelEventScrollPhase` and `.scrollWheelEventMomentumPhase`. It returns false when the event cannot be made.

Behaviour (spec §9.3, §9.4):
- `send` queues the work in one serial chain, so the outputs keep their order while an activation waits.
- `.release`: drop when `!poster.isAvailable`. Pick at the point. A drop logs its reason at the debug level. Else `activate(pid:limit:)`. On `false`, call `setFrontmost(pid:)` once. Then post `mouseDown` and `mouseUp`. If a post returns false, post nothing more for that tap. Log `other tap` at the info level.
- `.scroll(phase: .began)`: pick at the point and keep the window for the gesture, or keep nothing on a drop. Log `other scroll`. Post each scroll and momentum event of the gesture to the kept window. Use one `ScrollRounder`. Clear the window at a momentum `.end`, and at a scroll `.ended` that no momentum `.begin` follows in the same `send` batch. A new `.began` picks again.
- `.press`, `.cancelPress`, `.page`, `.dragChanged` and `.dragEnded` post nothing.
- The sink never activates `ownPID`. `WindowPick` drops own windows, so this holds.
- Logs: the app name, the bundle identifier and the window number at the debug level only, with `privacy: .private`.

- [ ] **Step 1: Write the tests that fail.** The fakes record into one ordered log of calls.
  - `ScrollEventsTests.rounderKeepsRest`: ten calls with 0.3 give a sum of 3. `starts: true` drops an old rest of 0.4. After `ends: true`, the next call starts from 0.
  - `ScrollEventsTests.phaseValues`: the six values above.
  - `tapActivatesThenClicks`: an app window of pid 501, number 77, origin (2800, 1440). A `.release` at (3000, 1500) gives `activate(501)`, then `mouseDown` and `mouseUp` with window 77, location (200, 60) and global (3000, 1500).
  - `activationFallback`: `activate` returns false. The log has `setFrontmost(501)` once, then the down and the up.
  - `absentSymbolDrops`: `isAvailable` false gives no activation and no post.
  - `othersPostNothing`: `.press`, `.cancelPress`, `.page(.next)`, `.dragChanged` and `.dragEnded` give an empty log.
  - `scrollToGestureWindow`: a `.began` on window 77. Then the list puts another window on top. The `.changed`, `.ended` and `.momentum` events still go to 77, with the phase values. After the momentum `.end`, a new `.began` picks the new top window.
  - `scrollDropsOnOwnWindow`: a `.began` on a window of `ownPID` gives no event for the whole gesture.
  - `appGoneQuiet` (Review Focus 5): `post` returns false for the down. No up follows. The next tap posts its down and up.
- [ ] **Step 2: Run** `swift test --filter "ScrollEventsTests|OtherAppSinkTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the rounder, the values, the protocols, the sink and the real types.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: The lead commits** `Add the sink for touch in other apps`.

### Task 12: Slider tile

**Files:**
- Create: `Sources/EdgeWidgets/SliderWidget.swift`
- Modify: `Sources/EdgeWidgets/BuiltIns.swift`, `Tests/EdgeWidgetsTests/SnapshotTests.swift` (`sampleState`)
- Test: `Tests/EdgeWidgetsTests/SliderWidgetTests.swift`

**Interfaces:**
- Consumes: `SliderConfig`, `SliderMath`, `LevelReading` (Task 7), `LevelThrottle` (Task 6), `Action.level` (Task 5), `TouchTuning.dragDeadZone`.
- Produces:
  - `public enum SliderWidget: BuiltInWidget`: `type = "core.slider"`, `displayName = "Slider"`, `sizeRule = .atLeast(GridSize(columns: 2, rows: 1))`, `Config = SliderConfig`.
  - `static func symbol(control: LevelControl, level: Double, muted: Bool) -> String`: `sun.max` for `edgeBrightness`. For `volume`: `speaker.slash` when muted, else `speaker.wave.1` below 1/3, `speaker.wave.2` below 2/3, and `speaker.wave.3` from 2/3.
  - `static func percentText(_ level: Double) -> String`: rounded percent, for example `42%`.
  - `struct Display: Equatable { var level: Double?; var muted: Bool; var problem: String? }` and `static func display(reading: LevelReading, dragLevel: Double?, control: LevelControl) -> Display`. A `dragLevel` replaces the level of the reading. `.problem` gives `control.problemText`, also with a `dragLevel`.

View (spec §7.2 to §7.5):
- The tile shows the icon, the label, the track with the fill and the percent. It follows `control.topic` with `TopicObserver`.
- One `DragGesture(minimumDistance: 0)` on the tile. At the first change, keep the start point, the start level of the reading, and whether the start is on the icon. With `.problem`, the gesture does nothing.
- A start on the icon with `muteTap`: at the end, `SliderMath.isTap` inside the tile sends `.level(control:, op: .toggleMute)`. Nothing else.
- Each other start: each change computes `SliderMath.level(start:dx:trackLength:deadZone: dragDeadZone × unit)` and sets `dragLevel`. Offer it to a `LevelThrottle<Double>(gap: frameGap)`, and send `.set(value:final: false)` when `take(now:)` returns a value. At the end, when the finger moved past the dead zone, send `.set(value: dragLevel, final: true)`. A tap sends nothing.
- At the end, clear `dragLevel`. The tile then follows the topic again.
- A muted slider draws its fill at a lower opacity. Colors come from `WidgetTheme`. Each size is a multiple of `unit`.
- Send each action with `Task { await context.actions.run(…) }`. Use `ProcessInfo.processInfo.systemUptime` for the throttle time in the view.

- [ ] **Step 1: Write the tests that fail:**
  - `sizeRule`: with the registry size rules, `LayoutLoader` gives `.unsupportedSize` for 1×1 and no problem for 2×1, 3×1 and 4×2.
  - `badConfigIsErrorTile`: `registry.problem(for:)` gives `.badConfig` for `{"control":"x"}`.
  - `symbols`: volume 0.1, 0.5 and 0.9 give `speaker.wave.1`, `.2` and `.3`. Muted gives `speaker.slash`. Brightness gives `sun.max`.
  - `percent`: 0.424 gives `42%`. 1 gives `100%`. 0 gives `0%`.
  - `displayRule`: `.level(0.42, muted: false)` with no drag gives 0.42. With `dragLevel` 0.7 it gives 0.7. `.problem` for `volume` gives `No volume control`, and for `edgeBrightness` gives `Edge does not answer`.
- [ ] **Step 2: Run** `swift test --filter SliderWidgetTests`. Expected: build failure.
- [ ] **Step 3: Implement** the tile and the registration. Add `core.volume` `{"level":0.42,"muted":false}` and `core.edge-brightness` `{"level":0.95,"raw":95,"max":100}` to `sampleState`.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings. Then write a layout with a volume slider at 3×1, a brightness slider at 2×1 and a muted volume slider. Run `EDGE_SNAPSHOT_DIR=$(mktemp -d) EDGE_SNAPSHOT_LAYOUT=<file> swift test --filter SnapshotTests`. Open each PNG and examine the three sliders.
- [ ] **Step 5: The lead commits** `Add the slider tile`.

### Task 13: Momentum and the slider drag on the panel

**Files:**
- Create: `Sources/EdgeShell/FrameTicker.swift`, `Sources/EdgeShell/PanelTouchSink.swift`
- Modify: `Sources/EdgeShell/TouchInjector.swift`, `Sources/EdgeShell/AppDelegate.swift`

**Interfaces:**
- Consumes: the interpreter API (Tasks 2–3), `TouchGate.currentDecision` (Task 4), `DragTargets` (Task 7), `ScrollRounder`, `ScrollEventValues` (Task 11), `DashboardModel.onPageChange` (Task 10).
- Produces:
  - `@MainActor protocol FrameTicking: AnyObject { var onFrame: ((TimeInterval) -> Void)? { get set }; func start(on screen: NSScreen); func stop() }`
  - `@MainActor final class DisplayLinkTicker: FrameTicking`: `screen.displayLink(target:selector:)`, added to `RunLoop.main` in `.common` mode. Each callback calls `onFrame(ProcessInfo.processInfo.systemUptime)`, the clock of the touch samples. `start` on a running ticker for the same screen does nothing.
  - `@MainActor final class PanelTouchSink` with `init(panel: DashboardPanel, pages: any PageSwitching)` and `func send(_ outputs: [TouchOutput], lastPoint: CGPoint, screen: NSScreen?)`. It holds the panel code of `TouchInjector.send` today, and adds:
    - `.momentum`: a scroll event to the scroll target of the gesture, with `.scrollWheelEventScrollPhase` 0 and `.scrollWheelEventMomentumPhase` from `ScrollEventValues`. `ScrollRounder` with `starts` at `.begin` and `ends` at `.end`. Keep the scroll target from the scroll `.began` up to the momentum `.end`, or up to a scroll `.ended` with no momentum after it.
    - `.dragChanged(p)`: `leftMouseDragged` at the window point of `p`, with the panel `windowNumber`, as `postMouse` does.
    - `.dragEnded(p)`: `leftMouseUp` at the window point of `p`.
  - `TouchInjector.init` gets `model: DashboardModel` in place of `pages`, and `ticker: any FrameTicking`. New `func pageChanged()`.

Behaviour (spec §6.3 to §6.4, §7.2):
- At each new touch (the first down sample), before the gate: call `stopMomentum()` and send its outputs to the sink of the momentum. Log `momentum stop` at the info level when `stopped`.
- After the gate: a new touch with `.drop` or `.wakeAndDrop` calls `reset()` and sends its outputs. This clears the stop mark.
- `.deliver`: at a new touch, `onDragTarget = DragTargets.contains(point, layout: model.layout, pageIndex: model.pageIndex, metrics: GridMetrics(container: screen.frame.size, grid: layout.grid))`. Pass it to `handle`.
- After each `send`, start the ticker when `interpreter.needsFrames`, else stop it.
- At each frame: refresh the conditions as `handle` does. If `gate.currentDecision` differs from the decision of the gesture, send `reset()`. Else send `tick(time:)`. Then update the ticker.
- `pageChanged()`, `screenChanged`, a device removal and a lost release call `reset()`, as today, and stop the ticker.
- Logs: `fling` at the info level at a momentum `.begin`, with no speed. The speed at the debug level.
- AppDelegate: make `DisplayLinkTicker()`. Set `model.onPageChange` to call `touchInjector?.pageChanged()` and the brightness refresh of Task 10.

- [ ] **Step 1: Build.** Run `swift build` and `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 2: Check private mode.** Run `EDGE_DASHBOARD_HOME=$(mktemp -d)/home .build/debug/EdgeShell` in the background, and stop it by its process id after 5 s. Expected: the log has no `touch`, `volume` or `brightness` entry.
- [ ] **Step 3: The lead commits** `Send momentum and slider drags to the panel`.

### Task 14: Touch for other apps in the injector and the menu

**Files:**
- Modify: `Sources/EdgeShell/TouchInjector.swift`, `Sources/EdgeShell/StatusItemController.swift`, `Sources/EdgeShell/AppDelegate.swift`

**Interfaces:**
- Consumes: `TouchDecision.otherApp`, `SessionConditions.touchOtherApps` (Task 4), `OtherAppSink` and the real types (Task 11).
- Produces:
  - `TouchInjector.init` gets `otherApps: OtherAppSink`. New property `var touchOtherApps: Bool`.
  - `StatusItemController.touchOtherAppsKey = "touchOtherApps"`.

Behaviour (spec §9):
- The injector sets `current.touchOtherApps` from its property before the gate.
- `.otherApp`: the interpreter gets `onDragTarget: false`. Its outputs go to `otherApps.send(_:at:)`. The point of a `.release` is its own point. The point of each other output is the last finger point. Convert each with `TouchMapping.quartzPoint(_:screenFrame:primaryHeight:)`, as `sendScroll` does today.
- The injector keeps the sink of the gesture: panel or other app. Momentum ticks and the stop outputs go to that sink.
- Menu: **Experimental: Touch Other Apps** right after **Unlock Edge**, with a check mark from `UserDefaults` key `touchOtherApps` (default false). Its tooltip: "Experimental: a tap or a scroll on an Edge desktop without the dashboard goes to the app under the finger. It acts only while Unlock Edge is on, or while the dashboard is off." A click flips the key and sets `touchInjector.touchOtherApps`.
- Show **Grant Accessibility Permission…** also when `touchOtherApps` is on and `AccessibilityPermission.isGranted` is false.
- AppDelegate: make `OtherAppSink(windows: SystemWindowList(), fronting: SystemAppFronting(), poster: PrivateEventPoster(), ownPID: ProcessInfo.processInfo.processIdentifier)`. Read the key at start.

- [ ] **Step 1: Build.** Run `swift build` and `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 2: The lead commits** `Send touch to other apps on another Space`.

### Task 15: Dashboard On/Off

**Files:**
- Modify: `Sources/EdgeShell/DisplayManager.swift`, `Sources/EdgeShell/WebTileWindows.swift`, `Sources/EdgeShell/StatusItemController.swift`, `Sources/EdgeShell/TouchInjector.swift`, `Sources/EdgeShell/AppDelegate.swift`

**Interfaces:**
- Consumes: `SessionConditions.dashboardOn` (Task 4), the other-app route (Task 14).
- Produces:
  - `DisplayManager.dashboardOnKey = "dashboardOn"` and `var dashboardOn: Bool` (default true through `defaults.register`). The setter saves the key and applies it.
  - `WebTileWindows.closeAll()`: closes each window as its close button does.
  - `DisplayManager` gets `var beforeDashboardOff: (@MainActor () -> Void)?`. AppDelegate sets it to call `typingHost?.endTyping()` and `webTileWindows?.closeAll()`.

Behaviour (spec §10):
- Off: call `beforeDashboardOff`, then `panel.detach()`. Log `dashboard on=false` in `display`.
- While off, `refresh()` keeps the target and the screen, and calls `touchInjector?.screenChanged`, but never `panel.attach(to:)`.
- On: `panel.attach(to: screen)` when a target exists. Log `dashboard on=true`.
- `start()` applies the saved state before the first attach, so an off dashboard never shows at launch.
- The injector sets `current.dashboardOn` from `displayManager.dashboardOn` before the gate. The touch device stays seized.
- Menu: **Dashboard On/Off** right before **Unlock Edge**, with a check mark when on.

- [ ] **Step 1: Build.** Run `swift build` and `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 2: The lead commits** `Add the Dashboard On/Off menu item`.

### Task 16: Full test run and README

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Update the README** as spec §15 says:
  - "Touch": momentum and its stop, the slider drag. Remove "There is no momentum".
  - A new "Slider" section: the config fields, the sizes, the two controls, the tap rule, the problem texts and the two topics.
  - "Actions": the `level` row, layout only.
  - "State": `core.volume` and `core.edge-brightness`.
  - "Security": no `level` from the socket. Only VCP `0x10`, only to the Edge. The private APIs: `IOAVService*`, `CGEventSetWindowLocation` and field 51. Nothing new leaves the Mac.
  - "The menu bar item": **Dashboard On/Off** and **Experimental: Touch Other Apps**.
  - A new "Dashboard On/Off" section.
  - "Unlock the Edge": a subsection for touch in other apps.
  - "Signature and permissions": Accessibility for **Touch Other Apps**.
  - "Manual panel checklist": each item of spec §16.
- [ ] **Step 2: Run** `swift test 2>&1 | tail -5`. Expected: all pass. Record the test count. Run `swift build 2>&1 | grep -c "warning:"`. Expected: `0`.
- [ ] **Step 3: The lead commits** `Document momentum, sliders, Dashboard On/Off and touch in other apps`.

### Task 17: Owner checks on the Edge and the design docs

**Files:**
- Modify on `alan/design-docs` (worktree `.worktrees/design-docs`): `docs/edge-dashboard/specs/design.md` (spec §19), `docs/edge-dashboard/specs/m6-touch-polish-sliders.md` (status), `docs/edge-dashboard/plans/m6-deviations.md`
- Modify on the branch if a check fails: the code of the task that owns the failure.

- [ ] **Step 1: Ask the owner to quit the app that runs now, and to agree to the build.** Then run `CODESIGN_IDENTITY="Edge Dashboard Signing" make app` in the worktree, and open `build/EdgeDashboard.app`. Read the logs with `/usr/bin/log stream --info --predicate 'subsystem == "io.github.alanjose10.EdgeDashboard"'`.
- [ ] **Step 2: Check the [verify] items of the spec with the owner,** and write each result in `m6-deviations.md`:
  - `WKWebView` and `NSScrollView` follow the momentum events from `scrollWheel(with:)`. If WebKit ignores them, post them with the panel window number, and record it.
  - The volume element on each output device of the owner: main element or channels.
  - The EDID check accepts the Edge. If it fails, log the 12 bytes at the debug level, fix the byte order, and record it.
  - The activation works from the app that LaunchServices started (Start at Login, or the Finder), not only from `make run`.
  - Music in a web tile plays on while the dashboard is off. If WebKit pauses it, use the fallback of spec §10.2 (alpha 0, `ignoresMouseEvents`, and `WindowPick` skips an own window with alpha 0), and record it.
- [ ] **Step 3: Run each item of spec §16 with the owner.** Write pass, fail, or the tuned value in `m6-deviations.md`. A tuned constant changes in `TouchTuning`, with a test run after it.
- [ ] **Step 4: The full-day check.** The owner uses the sliders and momentum for a full work day (spec §18). Write the result.
- [ ] **Step 5: Run `swift test` again** if any code changed. The lead commits each fix with its own message.
- [ ] **Step 6: Open the draft PR.** Push the branch after the owner agrees. Then run `GH_TOKEN="$(gh auth token --user alanjose10)" gh pr create --draft --repo alanjose10/xenon-edge-poc-macos`. The PR body has the test count and the warning count.
- [ ] **Step 7: Update the design docs.** Make the `design.md` changes of spec §19, with a decision log line. Set the status line of the spec to built, with the date.
- [ ] **Step 8: The lead commits on `alan/design-docs`:** `git -C .worktrees/design-docs add docs/edge-dashboard/specs/design.md docs/edge-dashboard/specs/m6-touch-polish-sliders.md docs/edge-dashboard/plans/m6-deviations.md`, then `git -C .worktrees/design-docs commit -m "Record milestone 6 as built"`. Do not push.
