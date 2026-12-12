# Edge Dashboard, Milestone 6: Touch Polish and Sliders — Design

Status: built, 2026-12-12. The owner checks on the Edge pass in part (see `../plans/m6-deviations.md`). This document is the design of milestone 6 in
§14 of `design.md`. Its sources are the owner decisions of 2026-12-11 and 2026-12-12, the brightness
spike and the touch-click spike (both 2026-12-11). The owner added **Dashboard On/Off** (section 10)
on 2026-12-12. Items that the author decided without the owner
have the mark **[call]**. Items that need a check on the real system have the mark **[verify]**.

## 1. Intent

The owner wants touch on the Edge to feel natural, as on a phone or a trackpad. Today a scroll
stops when the finger lifts, so a long web page needs many drags. After milestone 6, a flick goes
on and slows down.

The owner also wants quick control of two values that macOS hides in menus: the system volume and
the brightness of the Edge. A slider tile sets each value with one finger drag.

The Edge can also show a normal app on another Space (`edge-unlock.md`). Today a touch there does
nothing. As an experiment, the owner wants a tap and a scroll there to reach that app.

The owner also wants to turn the dashboard off for a time, so that the Edge shows a normal desktop.
The app keeps its other work: the socket, the state, the timers and the music in web tiles.

## 2. Goals, non-goals, anti-goals

### Goals

- A vertical flick in a scrollable tile goes on after the lift and slows down. This includes
  `core.web` tiles and each later native tile that scrolls.
- A new touch stops the momentum at once.
- A new tile type, `core.slider`, sets the system volume or the brightness of the Edge with a direct
  drag.
- The volume slider follows the default output device and shows changes from other sources, for
  example a volume key.
- The brightness slider sets VCP code 0x10 of the Edge over DDC/CI, and shows the value that the
  Edge reports.
- An experimental menu item, **Experimental: Touch Other Apps**, sends a tap and a scroll to the
  app under the finger. It acts only on a Space of the Edge without the panel, while **Unlock Edge**
  is on. It also acts while the dashboard is off.
- A menu row, **Dashboard**, with a switch, hides and shows the panel. Its state stays after a restart.

### Non-goals

- Momentum for a horizontal drag. A horizontal drag stays a page swipe.
- Brightness of the Samsung Odyssey, or of any display other than the Edge. The Odyssey refuses
  DDC/CI over DisplayPort (brightness spike). It can come later.
- A software dim (gamma table or overlay). It can come later.
- Edge brightness by time of day. It stays in §14.1 of `design.md`.
- A vertical slider, and a slider for a value other than volume and Edge brightness.
- `holdToDrag`: a slider that starts its drag only after a hold. It is a possible later option.
- Separate volume for each app, or a choice of output device.
- In other apps: a mouse drag, a hold, a right click, a double click, hover, modifier keys, menus
  and drag and drop. A horizontal swipe on another Space does nothing.
- A touch on a window of the dashboard process on another Space of the Edge. Examples are an "Open
  Web Tile" window and its pop-ups. The app drops this touch. It never passes the touch to a hidden
  window behind it **[call]**.
- Touch for other apps while **Unlock Edge** is off and the dashboard is on.
- Turn the screen of the Edge off with the DDC/CI power command (VCP 0xD6). The Edge can leave the
  display list while its screen is off, and macOS then moves the windows and the Spaces. It goes to
  §14.1 of `design.md`, next to Edge brightness by time of day.

### Anti-goals

The design fails, also if it works in other respects, when one of these occurs:

- The real cursor moves, also for one frame. This applies to each touch path, also the
  experimental one.
- The dashboard app becomes active, or a dashboard window becomes key. `AGENTS.md` has two
  exceptions: typing mode and the "Open Web Tile" window.
- A keystroke button sends its keys to a window of the dashboard.
- A touch on the Space of the panel reaches another app.
- A touch on another Space, or with the dashboard off, reaches an app while **Touch Other Apps** is
  off.
- With the dashboard off, a touch reaches the hidden panel or the main display.
- With the dashboard off, the socket, the state store, the timers or the timer notifications stop.
- A touch reaches an app while the screen is locked, the screen saver shows or the session is not
  active.
- A tap on a slider changes its value. Only a drag changes it.
- The app writes a DDC/CI VCP code other than 0x10, or writes to a display that is not the Edge.
- A socket request changes the volume or the brightness.
- An absent private symbol stops the app from start, or crashes it.
- `edgectl claude-hook` becomes slow or fails when the app does not run. Milestone 6 does not touch
  it.

## 3. Constraints

- The touch device sends a report each 8 ms while the finger is down, and none after the lift. A
  momentum series thus needs a frame clock in the app.
- The Edge runs at 60 Hz (§11.2 of `design.md`, Q6).
- AppKit and WebKit views do not make momentum themselves. They follow the momentum phase of the
  scroll events that they get.
- The touch injector sends scroll events straight to the view under the finger, with
  `scrollWheel(with:)`. A scroll event made from a `CGEvent` has no window (m4-touch.md §5.4).
- No public API reads or sets the backlight of a third-party display. `IOAVServiceCreateWithService`,
  `IOAVServiceReadI2C` and `IOAVServiceWriteI2C` are private exports of `IOKit.framework`.
- A DDC write returns success also when the monitor drops it. Only a read-back confirms the value.
  Sets with no gap drop values; a 50 ms gap gave 0 errors (brightness spike).
- A DDC read takes 10 to 50 ms and blocks its thread.
- Plain `CGEvent.postToPid` has no effect in an app. The click needs the window number (field 51,
  no public name) and the private `CGEventSetWindowLocation` (touch-click spike, M1d).
- A click from `postToPid` into an app that is not in front often only activates it, as a real first
  click does. An activation before the click gives the full effect (touch-click spike, M1e).
- `postToPid` needs the Accessibility permission. The app has it for keystroke buttons.
- The app is not sandboxed. No new TCC permission is necessary for DDC/CI.
- No third-party packages. No automatic test uses a real HID device, CoreAudio, DDC, a posted event
  or another app.

## 4. Approaches

### 4.1 Momentum

**A. Momentum in `EdgeCore`, sent as system momentum events (picked by the owner).** At the lift,
the touch interpreter finds the finger velocity from the last 100 ms of samples. It then makes a
series of scroll events that decay, one for each display frame. The events have the macOS momentum
phase marks.
Each view gets the same events as from a trackpad, so each view moves in its normal way.

**B. Each view animates from a lift velocity.** Rejected by the owner: AppKit and WebKit views do not
make momentum themselves. They only follow system momentum events.

### 4.2 Sliders

**A. One tile type with a direct drag (picked by the owner).** `core.slider` has a `control` field:
`volume` or `edgeBrightness`. A drag that starts on the slider changes the value at once, after a
small dead zone. A tap alone does nothing.

Rejected by the owner:

- **A hold, then a drag.** It is slow, and nothing shows the owner that a hold is necessary.
- **Two tile types**, one for each control. The code of the two types is almost the same.

### 4.3 Touch for other apps

The owner picked method M1d of the touch-click spike, with an activation before each tap (M1e).
`postToPid` puts each event in the queue of the target app only. The window server never gets a new
cursor position, so the cursor never moves.

Rejected, from the spike:

- Post at the HID or session tap, then move the cursor back (M3a, M3b, M4a). The cursor moves for
  3 to 130 ms. This breaks an anti-goal.
- Accessibility actions only (M2). They cannot click a view with no accessibility action, and Chrome
  web content gives no action.
- The private SkyLight post (M4b). It gives nothing more than M1d and adds a second private symbol.

## 5. Architecture

```
HIDTouchSource ─▶ TouchInjector ─▶ TouchGate (EdgeCore)
                       │             ├─ deliver ──▶ TouchInterpreter ─▶ PanelSink ─▶ panel views
                       │             ├─ otherApp ─▶ TouchInterpreter ─▶ OtherAppSink ─▶ postToPid
                       │             └─ drop / wakeAndDrop
                       └─ FrameTicker (display link of the Edge) ─▶ TouchInterpreter.tick

core.slider ─level action─▶ ActionRunner ─┬─▶ VolumeService ─▶ CoreAudio ─▶ core.volume
                                          └─▶ EdgeBrightnessService ─▶ DDC/CI ─▶ core.edge-brightness
```

The pure parts are in `EdgeCore`. They are the interpreter, the velocity estimate, the momentum
curve and the gate, with the `dashboardOn` input. They are also the DDC packets, the write throttle, the slider math and the window
pick. The services and the
system calls are in `EdgeServices`, behind protocols. `EdgeShell` keeps the AppKit glue thin.

## 6. Momentum scroll

### 6.1 Velocity at the lift

- The interpreter keeps the down samples of the current scroll with their times. It drops each
  sample older than 100 ms before the newest **[call]** for the window length.
- At the lift, the velocity is the change in y from the oldest kept sample to the newest, divided
  by the time between them. The release sample does not count **[call]**.
- With fewer than two kept samples, or a time span of 0, the velocity is 0. A finger that stops
  before the lift thus gives no momentum.
- The interpreter limits the speed to 6000 points/s **[call]**. Each value is in points of the Edge
  at scale 1, times `unit`, as in m4-touch.md §5.3.

### 6.2 The momentum curve

`MomentumCurve` in `EdgeCore` is pure. Its input is the start velocity and the time since the lift.

- The speed decays as on iOS: `v(t) = v0 × r^(t in ms)`, with `r = 0.998` **[call]**.
- The distance at time `t` comes from the closed form of that decay. Each frame sends the distance
  at its time minus the distance at the last frame. A late or dropped frame thus does not change the
  total distance.
- The momentum ends when the speed is below 20 points/s, or 4 s after the lift **[call]**.
- A start speed below 150 points/s gives no momentum **[call]**.
- All values are tunable constants in `TouchTuning`.

### 6.3 Interpreter changes

New states, outputs and calls of `TouchInterpreter`:

| Item | Change |
|---|---|
| State `coasting` | After a scroll lift with enough speed. It holds the start velocity and the lift time. |
| Output `momentum(dy:phase:)` | `phase` is `begin`, `continue` or `end`. |
| `tick(time:)` | Gives the `momentum` output for one frame. In other states it gives nothing. |
| `needsFrames` | True in the `coasting` state only. The injector runs the frame clock while it is true. |
| `stopMomentum()` | Replaces `reset()` on each down sample **[call]**. In `coasting`, it gives `momentum(dy: 0, phase: .end)` and returns `true`. Else it returns `false`. |
| Stop touch | If `stopMomentum()` returned `true`, the interpreter marks the next touch as a stop touch. |
| `reset()` | Stays for the cases of rule 5. In `coasting`, gives `momentum(dy: 0, phase: .end)`. |

Rules:

1. A scroll lift with enough speed gives `scroll(phase: .ended)`, then `momentum(phase: .begin)`
   with the first distance **[call]**. Later ticks give `.continue`. The last tick gives `.end`.
2. A scroll lift with too little speed gives only `scroll(phase: .ended)`, as today.
3. The injector calls `stopMomentum()` before the gate decides. In `coasting`, the call gives
   `momentum(dy: 0, phase: .end)` at once. Then the touch goes on as a new touch.
4. A stop touch gives no `press`, so at its lift no tap occurs **[call]**. This rule holds
   everywhere: on the panel, on another Space and in another app. This is the behaviour of iOS: a
   touch that stops a flick does not open the link under it. A stop touch can still become a scroll
   or a swipe when the finger moves. Its lift gives no tap.
5. A page change, a screen change, a device removal, a lost release, and a change of the gate input
   to `drop` all call `reset()`. Thus no momentum goes to a view that is gone.

### 6.4 Injector changes

- `FrameTicker` is a protocol in `EdgeShell` with `start`, `stop` and an `onFrame(time)` call. The
  real one uses `NSScreen.displayLink(target:selector:)` on the screen of the Edge **[call]**. Tests
  of the interpreter need no ticker, because they call `tick(time:)` with fixed times.
- A momentum event is a `CGEvent` scroll event in pixel units. Its
  `scrollWheelEventMomentumPhase` field is 1 (begin), 2 (continue) or 3 (end). Its
  `scrollWheelEventScrollPhase` field is 0.
- In the panel, the momentum events go to the scroll target of the gesture with
  `scrollWheel(with:)`, as the finger scroll does. `WKWebView` and `NSScrollView` must follow them
  **[verify]**.
- In another app, they go to the window of the gesture with `postToPid` (section 9).
- The remainder of the integer round (m4-touch.md §5.4) also applies to momentum events.
- The injector calls `stopMomentum()` on each new down sample before the gate decides **[call]**. A
  touch on a Space without the panel thus also stops a fling on the panel. The stop touch gives no
  tap on the panel, on another Space or in another app.

## 7. Slider tile

### 7.1 Config

```json
{ "id": "volume", "type": "core.slider", "frame": [10, 3, 3, 1],
  "config": { "control": "volume", "label": "Volume" } }
```

| Field | Values | Default | Rule |
|---|---|---|---|
| `control` | `volume` or `edgeBrightness` | none | Necessary. Another value is a config error. |
| `label` | text | `Volume` or `Edge` | Cut with `BoundedText.cut` to 40 characters **[call]**. |
| `muteTap` | `true` or `false` | `true` for `volume` | A tap on the speaker icon mutes and unmutes. `true` with `edgeBrightness` is a config error **[call]**. |

- Look: the Control Center look of macOS and iOS **[owner]**. The whole tile is a pill.
- Sizes: 1×2 and larger, or 2×1 and larger. The size 1×1 is a config error **[call]**.
- Orientation follows the tile shape **[call]**. A tile taller than wide is vertical: the fill grows
  from the bottom, and a drag up raises the value. Any other tile is horizontal: the fill grows
  from the left, and a drag right raises the value.
- A slider with a config error is an error tile. An error tile is not a drag target.

### 7.2 Touch on a slider

The interpreter needs to know at the first down sample if the finger is on a slider.

- `DragTargets` in `EdgeCore` is a pure function **[call]**. Its input is the validated layout, the
  index of the page that shows, the `GridMetrics` and the point. It gives true for a point in a
  `core.slider` tile with no problem.
- The injector asks it at each new touch, and gives the answer to the interpreter. In the
  `otherApp` path, the answer is always false.

New state and outputs:

| Item | Change |
|---|---|
| Input `onDragTarget` | Read at the first down sample only. |
| State `dragging` | The finger moved past the dead zone on a drag target. |
| Output `dragChanged(CGPoint)` | The injector posts `leftMouseDragged` to the panel. |
| Output `dragEnded(CGPoint)` | The injector posts `leftMouseUp` at that point. |

Rules on a drag target:

1. Down gives `press(at:)` at once, as today.
2. Movement past the dead zone of 4 points **[call]**, in any direction, starts `dragging`. Each
   later sample gives `dragChanged`. The slop, the axis rule and the swipe do not apply, so a page
   swipe cannot start on a slider.
3. A release in the dead zone, before the hold time, gives `release(at:)` at the start point. The
   tile treats it as a tap.
4. A still finger past the hold time, then a release, gives `cancelPress`, as the M4 hold rule. A
   still finger past the hold time, then movement, still starts `dragging` **[call]**.
5. The release of a drag gives `dragEnded` at the last point. A momentum never follows a drag.
6. `reset()` in `dragging` gives `dragEnded` at the last point.

The mouse uses the same path, because the tile sees normal mouse down, drag and up events.

### 7.3 Value from a drag

`SliderMath` in `EdgeCore` is pure **[call]**.

- The value is relative to the start. The change is the movement along the slider axis past
  the dead zone, divided by the track length. Up is positive for a vertical slider. Right is
  positive for a horizontal slider. The value thus never jumps to the finger.
- The value is clamped to 0...1. A finger that goes past the end and comes back moves the value
  again only when it is back on the track **[call]**.
- A tap on the pill changes nothing. A tap on the speaker icon of a `volume` slider with `muteTap`
  sends `toggle-mute`.
- A press on a slider that has no current value (a problem state) does nothing.

### 7.4 The `level` action kind

New action kind **[call]**. The tile sends it through `WidgetContext.actions`, so its origin is
`.layout`.

```json
{ "kind": "level", "control": "volume", "op": "set", "value": 0.4, "final": true }
{ "kind": "level", "control": "volume", "op": "toggle-mute" }
```

- `control` is `volume` or `edgeBrightness`. `op` is `set` or `toggle-mute`.
- `value` is necessary for `set`. It is a finite number from 0 to 1. NaN, an infinite value, or a
  value out of range is a decode error.
- `final` is `false` during a drag and `true` at the lift. Its default is `true`, so a button sends
  one complete set.
- `toggle-mute` with `edgeBrightness` is a decode error.
- The socket gets `forbidden` for `level`, by the origin rule (§9.3 of `design.md`). A script loop
  could otherwise wear the EEPROM of the Edge.
- A `core.button` can send it, for example a button that sets the Edge to 30 %. The button puts it
  in `action` or `holdAction`, also inside a `multi` **[call]**.
- In private mode, `level` fails with the fixed cause `not available` **[call]**.

During a drag, the tile sends `set` with `final: false` at most once for each display frame
**[call]**. The service throttles more where the device needs it (7.6).

### 7.5 Topics and the tile look

The services publish to topics under the reserved prefix `core.` **[call]**, so scripts can read
the values and the socket cannot write them.

```json
core.volume:           { "level": 0.42, "muted": false }
core.volume:           { "problem": "no-volume-control" }
core.edge-brightness:  { "level": 0.95, "raw": 95, "max": 100 }
core.edge-brightness:  { "problem": "no-answer" }
```

- The whole tile is a rounded pill. The corner radius is half the short side. The empty part is a
  dark translucent `WidgetTheme` color. A light fill grows from the start end: the bottom for a
  vertical slider, the left for a horizontal slider.
- The icon is inside the pill, near the start end. It takes the accent color of `WidgetTheme` when
  the fill covers it. Otherwise it is light on dark.
- At rest, the tile shows no label and no percent. During a drag, the percent shows near the far
  end: the top for a vertical slider, the right for a horizontal slider. The label stays only for
  accessibility.
- The icon of `volume` shows the level in SF Symbols `speaker.wave.1` to `speaker.wave.3`, and
  `speaker.slash` while muted. The icon of `edgeBrightness` is `sun.max`.
- A muted slider shows the icon `speaker.slash` and its fill dim. A drag on a muted slider changes the level and unmutes
  **[call]**, as the macOS volume slider does.
- During a drag, the tile shows its own drag value and ignores the topic. At the lift it follows the
  topic again **[call]**. The read-back of the Edge can thus correct the value after the lift.
- `no-volume-control` shows "No volume control". `no-answer`, or no topic value, shows "Edge does
  not answer". The pill shows the icon and this text. A drag then does nothing.
- Colors come from `WidgetTheme`. Sizes scale by `metrics.unit`.

### 7.6 `VolumeService`

- It uses the public CoreAudio API on the default output device: the volume scalar and the mute,
  in the output scope.
- It reads the main element first. If the main element has no volume, it uses channels 1 and 2
  **[call]**. It sets both, and reports their mean. Check this on the owner's devices **[verify]**.
- `AudioObjectIsPropertySettable` decides if the device has a settable volume. Without one, the
  service publishes `no-volume-control`.
- It listens for a change of the default output device, and for volume and mute changes on the
  device. It moves its device listeners at each device change.
- Each change, also from a volume key or another app, publishes a new `core.volume` value.
- It starts when the layout has a `core.slider` with `volume`, or any `level` action with `volume`
  in the `action` or `holdAction` of a button, also inside a `multi` **[call]**. The weather service
  learns its cities from the layout in the same way. A layout with none of these does not start it.
- The CoreAudio calls sit behind a protocol, `AudioOutput`, so tests use a fake.

### 7.7 `EdgeBrightnessService`

**The match to the Edge.** The match is a heuristic, from the spike and MonitorControl:

1. Find the display whose localized name contains `XENEON EDGE`. Take its vendor and model number
   (`0x0E58` and `0xED00`).
2. Walk the I/O registry in service-plane order. Each framebuffer (`IOMobileFramebufferShim` or
   `AppleCLCD2`) with an `EDID UUID` comes before its `DCPAVServiceProxy`.
3. Take the first proxy with `Location` = `External` whose framebuffer `EDID UUID` gives that
   vendor and product. The product ID in the UUID is byte-swapped.
4. Read the EDID header at I2C address 0x50 through that service **[call]**. Use the service only
   when the header is `00 FF FF FF FF FF FF 00` and its vendor and product bytes match the Edge.

Risk of the heuristic: the order of the registry is not documented. An update can change it, as
`AppleCLCD2` and `IOMobileFramebufferShim` changed in the past. A wrong match sends a brightness
write to another monitor. Step 4 guards against this, because it reads the identity from the
monitor itself. Two Edges on one Mac would need the serial number; this is out of scope.

**Calls.**

- The three `IOAVService` functions load with `dlsym` at the first use **[call]**. They are never
  linked by name (no `@_silgen_name`), because a symbol that a macOS update removes would then stop
  the app at launch. An absent symbol gives `no-answer`.
- The I2C calls run on one actor for the Edge, off the main thread.
- Read of 0x10: write the request, wait 40 ms **[call]**, read 11 bytes. Up to 3 tries **[call]**.
  A failure of all tries gives `no-answer`.
- When to read: at start, after a wake, after a display change, and when a page with a brightness
  slider shows **[call]**. The Edge buttons can change the value.
- It starts when the layout has a `core.slider` with `edgeBrightness`, or any `level` action with
  `edgeBrightness` in the `action` or `holdAction` of a button, also inside a `multi` **[call]**. A
  layout with none of these does not start it.

**Writes.**

- During a drag, at most one set each 50 ms. `BrightnessThrottle` in `EdgeCore` decides with an
  injected clock: send now, or keep the newest value for later.
- A set with `final: true` sends the newest value at once, after the 50 ms gap. Then the service
  reads 0x10 back after 70 ms **[call]**.
- If the read-back differs from the set, the service sets once more and reads again **[call]**. It
  publishes the value that the Edge reports, not the value that it sent.
- The raw value is `round(level × max)`, with `max` from the last read reply.
- The only VCP code that the service writes is 0x10. The packet builder in `EdgeCore` takes no
  other code.

**Packets** (`DDCPacket` in `EdgeCore`). Chip address 0x37, data address 0x51.

| Packet | Bytes |
|---|---|
| Set 0x10 | `84 03 10 <hi> <lo> <checksum>`, checksum = XOR of 0x6E, 0x51 and the bytes |
| Get 0x10 | `82 01 10 <checksum>` |
| Reply | `6E 88 02 <result> 10 <type> <max hi> <max lo> <cur hi> <cur lo> <checksum>`, checksum = XOR of 0x50 and the bytes |

The builder confirms the exact bytes against `ddc.swift` of the spike before the first write.

The DDC calls sit behind a protocol, `DDCTransport` (read and write of I2C), so tests use a fake.

## 8. Touch gate

`SessionConditions` gets two new inputs: `touchOtherApps` (default `false`) and `dashboardOn`
(default `true`). `TouchDecision` gets one new case, `otherApp`.

The order of the rules **[call]**:

1. Displays asleep: `wakeAndDrop`.
2. Screen locked, screen saver, or session not active: `drop`.
3. Panel not on the Edge: `drop`. The target display of the panel decides, also while the dashboard
   is off.
4. Dashboard off: `otherApp` if `touchOtherApps` is true, else `drop`.
5. **Unlock Edge** on and the Space of the panel hidden: `otherApp` if `touchOtherApps` is true,
   else `drop`.
6. Else: `deliver`.

The first down sample still decides for the whole touch. The lock rule now comes before the Space
rule, so a locked screen never sends a touch to another app.

## 9. Touch for other apps

### 9.1 Menu item

- **Experimental: Touch Other Apps** comes after **Unlock Edge**. A check mark shows the state.
- The app saves it in `UserDefaults` under `touchOtherApps` **[call]**. It is off by default.
- The item is always available. Its tooltip says that it acts only while **Unlock Edge** is on or
  the dashboard is off.
- **Grant Accessibility Permission…** also shows while this item is on and the permission is not
  granted **[call]**.
- Private mode has no menu, and never sends touch to another app.

### 9.2 Window pick

`WindowPick` in `EdgeCore` is pure **[call]**. Its input is a copy of the window list and a point
in global Quartz coordinates.

- The window list comes from `CGWindowListCopyWindowInfo` with on-screen windows only, front to
  back. Each entry has the window number, the owner pid, the layer and the bounds.
- The pick does not skip any window. It looks at the top window whose bounds contain the point.
- If that window belongs to the dashboard process, `WindowPick` returns drop **[call]**. Examples
  are an "Open Web Tile" window, its pop-ups and any other window of the app. The touch never
  passes through to a hidden window behind it.
- If that window has a layer other than 0 (a menu, a pop-up, the menu bar), the touch is dropped
  **[call]**. A click must not go under an open menu.
- If no window contains the point (the desktop), the touch is dropped.
- The window location is the point minus the window origin.

The window list sits behind a protocol, so tests give fixed lists.

### 9.3 Gestures

The interpreter is the same as for the panel, with no drag targets. `OtherAppSink` maps its outputs:

| Output | Action |
|---|---|
| `press` | Nothing. A swipe or a scroll can still follow. |
| `release` (a tap) | Pick the window at the start point. Activate its app. Post a left mouse down and up. |
| `cancelPress` (after a hold or a movement) | Nothing. |
| `scroll` | At `began`, pick the window at the point. Post each event of the gesture to it. |
| `momentum` | Post to the window of the gesture. |
| `page` | Nothing. A horizontal swipe does nothing on another Space. |

- **Activation.** `NSRunningApplication.activate(options: [])` (spike method A). The sink waits for
  `didActivateApplicationNotification` of that pid, with a limit of 150 ms **[call]**. If the app is
  not active at the limit, the sink sets `kAXFrontmostAttribute` on it once (method F), then posts
  the click anyway **[call]**.
- **Click.** A `CGEvent` left mouse down and up, click count 1, at the global point. Field 51 is the
  window number. `CGEventSetWindowLocation` sets the window location. `postToPid` sends each event
  to the owner pid.
- **Scroll.** The same scroll events as in the panel, with field 51 and the window location, posted
  with `postToPid`.
- **Never** post at `.cghidEventTap` or `.cgSessionEventTap`, and never call
  `CGWarpMouseCursorPosition`. These move the cursor.
- The activation brings another app to the front. This is the purpose of the feature. The
  dashboard itself never becomes active and no dashboard window becomes key.

### 9.4 Quiet failure

Each failure drops the touch, as today, with a debug-level log only:

- `CGEventSetWindowLocation` is absent. The sink loads it with `dlsym` once. Field 51 is a fixed
  raw value.
- The Accessibility permission is not granted (`CGPreflightPostEventAccess()` is false).
- No window, or a window at a layer other than 0.
- The event cannot be made, or the app quits before the post.

The seize of the touch device stays in all states, so a dropped touch never reaches the main
display.

### 9.5 Activation from the real app

The spike sender was a child of the terminal, not an app that LaunchServices started. The real app
is an `LSUIElement` agent that is never active. macOS can refuse its activation request. The
fallback of 9.3 covers this, and the hardware check confirms it **[verify]**.

## 10. Dashboard On/Off

### 10.1 Menu item

- **Dashboard** is the first row of the menu **[call]**, with a separator below it. A switch on
  the right of the row shows that the dashboard is on.
- The app saves it in `UserDefaults` under `dashboardOn` **[call]**, as **Start at Login** keeps its
  state. It is on by default.
- Private mode has no menu and no panel. The item does not apply there.

### 10.2 Off

The app does these steps in this order:

1. It ends typing mode of a web tile, so that the panel gives the keyboard back.
2. It closes each "Open Web Tile" window, as a layout removal does. The live page goes back to its
   tile.
3. It orders the panel out. The Edge then shows a normal desktop.

While the dashboard is off:

- The display manager keeps its target. A display change does not order the panel in.
- The app keeps the seize of the touch device. A touch never reaches the main display.
- The touch gate drops each touch (rule 4 of section 8). With **Touch Other Apps** on, the touch
  goes to the app under the finger, as on another Space (section 9). `WindowPick` drops a touch on a
  window of the dashboard process.
- The web tiles stay loaded. Music in a web tile plays on, as on a hidden page **[verify]**. If
  WebKit pauses the media in a window that is ordered out, the fallback is to keep the panel ordered
  in, with alpha 0 and `ignoresMouseEvents`. Then `WindowPick` skips a window of the dashboard with
  alpha 0 **[call]**.
- The socket, the state store, the services, the timers and the timer notifications run as before.
- A momentum that runs stops at the next frame, because the gate input changes (rule 5 of 6.3).
- The simulator window does not change **[call]**.

### 10.3 On

- The app orders the panel in on the screen of the target. With **Unlock Edge** on, the panel goes
  on the Space of the Edge that shows now.
- With no target (no Edge connected), the panel stays out until the Edge comes back, as today.

### 10.4 Logs

- `display`: `dashboard on=<true|false>` at the info level.

## 11. Untrusted input

- **Touch samples.** Times come from the system clock, but the gap between two samples can be 0.
  The velocity estimate never divides by 0. The speed limit of 6.1 bounds each momentum.
- **DDC replies.** A reply is untrusted. The parser checks the length, the opcode 0x02, the result
  code 0, the VCP code 0x10 and the checksum. It refuses a `max` of 0 and a current value above
  `max`. The null message `6E 80 BE` is a failure. A bad reply is a failed try, not a crash.
- **EDID bytes and `EDID UUID` text.** The parser checks the length and the hex format. A bad value
  gives no match.
- **The window list.** Each entry can lack a field, or have a value of a wrong type. The pick skips
  that entry. It reads at most 500 entries **[call]**.
- **CoreAudio values.** A volume outside 0...1, or NaN, is clamped or refused before it goes into
  a topic.
- **Topic values.** The tile parses `core.volume` and `core.edge-brightness` as untrusted, with
  limits, as each tile parses its topic. A bad value shows the problem text.
- **`layout.json`.** The slider config and the `level` action decode with the rules of 7.1 and 7.4.
  A bad value gives an error tile or a failed action, never a crash.

## 12. Logs and privacy

- New log categories `volume` and `brightness` **[call]**.
- `volume`: device changes, the settable state and errors, as fixed values and codes. The name of
  an output device (for example the name of a headset) goes only to the debug level, with
  `privacy: .private`.
- `brightness`: the match result, read and write failures with their `IOReturn` codes, and
  read-back mismatches. Brightness values go to the debug level only.
- `touch`: `fling` and `momentum stop` at the info level, with no coordinates and no speed. The
  speed goes to the debug level.
- `touch`, other apps: `other tap` and `other scroll` at the info level. The app name, the bundle
  identifier and the window number go only to the debug level, with `privacy: .private`. Each
  failure of 9.4 goes to the debug level only.
- Nothing new leaves the Mac. DDC/CI goes over the display cable to the Edge.

## 13. Private mode

In private mode (`EDGE_DASHBOARD_HOME`), the volume and brightness services do not start. The
sliders show "No volume control" and "Edge does not answer". `level` fails with `not available`.
The touch device is never opened, as today. `LaunchMode` gets a flag for each service.

## 14. Tests

TDD, as `AGENTS.md` asks. Each test has one plain comment line that says what it checks.

- **`TouchInterpreter`**, with recorded samples and fixed times:
  - A fast flick gives `scroll(.ended)`, then `momentum(.begin)`, `.continue` and one `.end`.
  - A slow lift, and a pause before the lift, give no momentum.
  - `stopMomentum()` in `coasting` gives `momentum(.end)` and returns `true`. Outside `coasting`, it
    gives nothing and returns `false`.
  - A stop touch gives no `press` and no tap at its lift.
  - That stop touch can become a scroll or a swipe, and its lift then gives no tap.
  - `reset()` in `coasting` and in `dragging`.
  - On a drag target: `press` at once; a release in the dead zone is a tap; a drag gives
    `dragChanged` and `dragEnded`.
  - On a drag target, a long horizontal drag gives no `page`, and a vertical drag gives no scroll.
  - On a drag target, a hold then a release gives `cancelPress`; a hold then movement drags.
- **Velocity**: the 100 ms window boundary, one sample, two samples with the same time, the speed
  limit.
- **`MomentumCurve`**: the total distance is the same at 30 Hz, at 60 Hz and with a dropped frame.
  The end below 20 points/s, the 4 s limit and the start threshold.
- **`TouchGate`**: each rule of section 8. A locked screen with `touchOtherApps` drops. The latch
  of the first sample holds for `otherApp`. With the dashboard off, a touch drops, or goes to
  `otherApp` with `touchOtherApps`. A locked screen with the dashboard off drops.
- **`DragTargets`**: a point in a slider, out of it, in a slider with a config error, on another
  page.
- **`SliderMath`**: the relative change, the dead zone with no jump, the clamp and the return from
  past the end.
- **Slider config and topic parsers**: each field rule of 7.1, the size rule, absent fields, wrong
  types, NaN and long text.
- **`level` action**: decode of each op, a value of NaN, infinity, -0.1 and 1.1, `toggle-mute` with
  `edgeBrightness`. The socket gets `forbidden`.
- **`DDCPacket`**: the set and get packets for 0, 95 and 100. The builder refuses a VCP code other
  than 0x10.
- **DDC reply parse**: a good reply and the null message. A bad checksum, a wrong VCP code, a wrong
  opcode and a short reply. A result code other than 0, and `max` 0.
- **EDID**: the `EDID UUID` parse with the byte swap, and bad text. The EDID header check.
- **`BrightnessThrottle`**, with an injected clock: a drag of 2 s at 120 sets/s gives at most 41
  writes. The last write is the final value.
- **`EdgeBrightnessService`**, with a fake `DDCTransport`:
  - A read failure publishes `no-answer`.
  - A final set reads back. A mismatch sets once more.
  - Each write packet has VCP code 0x10.
- **`VolumeService`**, with a fake `AudioOutput`:
  - A device change moves the listeners and publishes.
  - A device with no settable volume publishes `no-volume-control`.
  - An outside change publishes. The channel fallback works.
- **`WindowPick`**: the order from front to back. A top window of the dashboard process returns
  drop, also when an app window lies behind it. A top window at layer 25, and no window. Bad
  entries, the limit of 500 entries, and the window location.
- **Service start rule**: the volume and Edge brightness services start for a `core.slider` of
  their control. They also start for a `level` action of their control in `action` or `holdAction`
  of a button, also inside a `multi`. A layout with none of these starts neither service. A `level`
  action of one control does not start the service of the other control.
- **`OtherAppSink`**, with fakes for the window list, the activator and the poster:
  - A tap activates the app. Then it posts down and up with field 51 and the window location.
  - The activation limit and the AX fallback.
  - An absent symbol drops the touch with no post. `page` posts nothing.
- `SnapshotTests.sampleState` gets sample `core.volume` and `core.edge-brightness` values.
- The real display link, CoreAudio, DDC, `postToPid` and activation get manual checks only.

## 15. Changes to the README

- **Touch**: momentum after a flick, and the stop with a new touch. The slider drag. Remove "There
  is no momentum".
- **Slider** (new section): config fields, sizes, the two controls, the tap rule, the problem texts,
  and the topics `core.volume` and `core.edge-brightness`.
- **Actions**: the `level` row. It works only from the layout.
- **State**: `core.volume` and `core.edge-brightness` as app topics that scripts can read.
- **Security**: the socket cannot run `level`. The app writes only VCP code 0x10, only to the Edge.
  The private APIs: `IOAVService` for DDC, and `CGEventSetWindowLocation` and field 51 for touch in
  other apps. Nothing new leaves the Mac.
- **The menu bar item**: **Dashboard On/Off** and **Experimental: Touch Other Apps**.
- **Dashboard On/Off** (new section): what off hides, what runs on, and the touch rule while off.
- **Unlock the Edge**: a new subsection for touch in other apps.
  - What works: a tap, and a vertical scroll with momentum.
  - What does not work: a drag, a hold, a swipe, menus and hover.
  - Each tap brings the app to the front.
- **Signature and permissions**: Accessibility is also necessary for **Touch Other Apps**.
- **Manual panel checklist**: the items of section 16.

## 16. Manual panel checklist

Add these to the README, on the Edge:

Momentum:

- [ ] A flick in a long web page goes on after the lift and slows down.
- [ ] A slow drag that stops before the lift does not go on.
- [ ] A touch during a fling stops it at once, and does not open the link under the finger.
- [ ] A touch during a fling of a web page in another app stops it, and gives no click there.
- [ ] A swipe to the next page during a fling stops the fling, and the page changes.
- [ ] Lock the screen during a fling. After the unlock, the page does not move.

Sliders:

- [ ] Drag the volume slider. The volume changes with the finger, and the macOS volume shows the
  same value.
- [ ] Tap the volume pill. The value does not change.
- [ ] Tap the speaker icon. The volume mutes; tap again, it unmutes.
- [ ] Press a volume key. The slider shows the new value in 1 s or less.
- [ ] Change the output to headphones. The slider shows the volume of the headphones.
- [ ] Select an output with no volume control, for example a display over HDMI. The tile shows
  "No volume control".
- [ ] Drag the Edge brightness slider from 100 % to 10 % and back. The Edge follows with no visible
  lag, and the value at the lift stays.
- [ ] Change the brightness with the buttons of the Edge, then change the page and come back. The
  slider shows the new value.
- [ ] A horizontal drag that starts on a slider does not change the page. This holds for a
  vertical slider and for a horizontal slider.
- [ ] On a vertical pill, a drag up raises the value. On a horizontal pill, a drag right raises it.
- [ ] A drag that starts beside a slider and goes over it changes the page, not the slider.
- [ ] With the mouse, a drag on a slider works, and a click on the pill does nothing.
- [ ] The Odyssey brightness does not change during any brightness check.

Dashboard On/Off:

- [ ] Turn the dashboard off. The Edge shows a normal desktop. A touch there does nothing, and the
  log shows `drop`.
- [ ] A touch with the dashboard off never clicks on the main display.
- [ ] Open a web tile in a window, then turn the dashboard off. The window closes. After **On**, the
  page shows in its tile.
- [ ] Play music in a web tile, then turn the dashboard off. The music plays on.
- [ ] Start a 1-minute timer, then turn the dashboard off. The notification shows at the end.
- [ ] With the dashboard off, publish a topic with `edgectl`. After **On**, the tile shows the value.
- [ ] With the dashboard off, turn on **Experimental: Touch Other Apps**. A tap on an app on the Edge
  operates it, and the cursor does not move.
- [ ] Restart the app with the dashboard off. The dashboard stays off, and the switch is off.
- [ ] Turn the dashboard on. The panel shows on the Edge, also after a display change while off.
- [ ] Turn the dashboard off during a fling. After **On**, the page does not move.

Touch for other apps, with **Unlock Edge** on and an app on another Space of the Edge:

- [ ] With **Experimental: Touch Other Apps** off, a touch there does nothing. The log shows `drop`.
- [ ] Turn it on. A tap on a button of the app operates it, and the app comes to the front.
- [ ] The cursor does not move, also for one frame. Watch it during 20 taps and 10 scrolls.
- [ ] Check that the activation works from the app started by LaunchServices (Start at Login, or
  from the Finder), not only from `make run`.
- [ ] A tap in a text field of TextEdit, Safari and Chrome puts the caret there. Type: the keys go
  to that app.
- [ ] A vertical drag scrolls the app under the finger, with momentum.
- [ ] A horizontal swipe and a hold do nothing.
- [ ] A tap on an open menu of the app does nothing.
- [ ] Open an "Open Web Tile" window over an app on another Space. A tap on the window does
  nothing, and the app behind it gets no touch.
- [ ] After a tap, a keystroke button on the dashboard sends its keys to that app.
- [ ] Switch the Edge back to the panel. A tap operates the dashboard, and no event reaches the app.
- [ ] Lock the screen. A touch on the other Space does nothing.
- [ ] Restart the app. The switch is still on.
- [ ] Remove the Accessibility permission. A touch on the other Space does nothing, and the app
  does not crash.

## 17. Risks

- **`IOAVService` is private.** A macOS update can remove or change the three functions with no
  compile error. `dlsym` turns a removal into "Edge does not answer". A change of the call
  convention could still crash in the call. No guard exists for that.
- **The registry match** depends on an undocumented order (7.7). The EDID check of step 4 stops a
  write to a wrong monitor, but a layout change can still stop the match. The slider then shows
  "Edge does not answer".
- **EEPROM wear.** Some monitors save the brightness on each set. The 50 ms throttle and the
  layout-only action limit the writes. The spike did not measure the wear of the Edge.
- **`CGEventSetWindowLocation` and field 51** are private and undocumented. A macOS update can break
  touch for other apps with no compile error. Field 51 can get a different function. The click then
  does nothing, or goes to a wrong place in the window. The feature is experimental and off
  by default for this reason.
- **Activation.** macOS can refuse activation from an agent app, or change the rules in an update.
  The AX fallback needs the Accessibility permission.
- **Web content in other apps.** A mouse drag fails in Chrome and Safari, and hover never occurs.
  Code in an app that reads the global cursor position can act at the wrong point.
- **Not tested in the spike:** menus, pop-up buttons, full-screen Spaces, Electron apps, and the Edge
  itself. The spike ran on the main display.
- **Momentum in `WKWebView`.** The panel sends momentum events straight to the view. If WebKit
  ignores momentum that does not come through the window, the fallback is to post the events with
  the window of the panel **[verify]**.

## 18. Done when

All the manual checks of section 16 pass on the Edge. The owner uses the sliders and momentum for a
full work day. Touch for other apps is experimental: its checks must pass, but a fail of one app
does not block the milestone.

## 19. Changes to `design.md` at build time

- §6.5: **Dashboard** as the first menu row, and **Experimental: Touch Other Apps** after
  **Unlock Edge**.
- §9.1: `core.volume` and `core.edge-brightness`. §9.2: the `level` row. §9.3: `level` is layout
  only.
- §10: a section for `core.slider`. §11.1: momentum, the slider drag, the `otherApp` rule and the
  `dashboardOn` rule.
- §12: the `volume` and `brightness` log categories. §13: the new tests.
- §14: milestone 6 as built.

## 20. Left to the builder

- Internal type names and the file layout in each target.
- The final value of each constant in 6.1, 6.2 and 7.2, after a test on the Edge.
- The look of the slider: the pill, the fill, the icon color, the percent text, and the dim mute state.
- The exact DDC bytes, after a check against the spike code. The read wait, if 40 ms is too slow.
- The CoreAudio property for the volume, after a check on the owner's devices. The options are the
  main element, the channels, or the virtual main volume of AudioToolbox.
- How the injector runs the frame clock, if `FrameTicker` stays behind a protocol.
- The tooltip text of the menu item.

## 21. Decision log

- 2026-12-11: The owner parked momentum scroll after milestone 4 (m4-touch.md).
- 2026-12-11: The brightness spike: DDC/CI over `IOAVService` works on the Edge (0 to 100, 50 ms
  between sets). The Odyssey refuses DDC/CI over DisplayPort.
- 2026-12-11: The touch-click spike: M1d clicks in another app with no cursor movement. An
  activation before the click (M1e) gives the full effect.
- 2026-12-12: Momentum, approach A: velocity from the last 100 ms at the lift, then system momentum
  events at the frame rate. A new touch stops it. It applies to dashboard tiles, web tiles and other
  apps. The owner rejected approach B (each view animates).
- 2026-12-12: Sliders, approach A: one `core.slider` with `control`, and a direct drag after a dead
  zone. A tap does not change the value. `volume` has an optional mute tap. A page swipe cannot
  start on a slider. The owner rejected a hold before the drag and two tile types. `holdToDrag` is a possible
  later option only.
- 2026-12-12: Volume uses the public CoreAudio API on the default output device, and follows device
  changes. A device with no settable volume shows "No volume control".
- 2026-12-12: Edge brightness uses DDC/CI VCP 0x10 over `IOAVService`, only for the Edge. At most
  one set each 50 ms in a drag, a final set at the lift, then a read-back. No other VCP code is
  written. Odyssey brightness and a software dim are non-goals.
- 2026-12-12: Touch for other apps is experimental and off by default, with a saved menu check
  item. It acts only in the `.drop` case of `TouchGate` for a hidden panel Space. A tap activates the
  app, then posts with M1d. A vertical pan scrolls with momentum. A swipe and a hold do nothing. A
  failure drops the touch with a debug log only. The cursor never moves.
- 2026-12-12: **[call]** A touch on a dashboard window on another Space is dropped. `WindowPick`
  checks the top window under the point. If it belongs to the dashboard process, the result is
  drop. The touch never passes to a window behind it. This replaces the skip of own windows.
- 2026-12-12: **[call]** Rule 4 of 6.3 holds everywhere. The touch that stops momentum gives no
  tap on the panel, on another Space or in another app. The interpreter gets `stopMomentum()`,
  which replaces `reset()` on each down sample and returns whether momentum ran. A stop touch can
  still scroll or swipe. The injector calls `stopMomentum()` before the gate decides.
- 2026-12-12: **[call]** The volume and Edge brightness services also start for a `level` action
  of their control in a button `action` or `holdAction`, also inside a `multi`. A `core.slider` is
  no longer the only start condition.
- 2026-12-12: Calls of the author, for the owner to check:
  - Momentum: the constants, and no tap from the touch that stops a fling.
  - Sliders: the `level` action kind with origin `.layout` only, and the topics `core.volume` and
    `core.edge-brightness`.
  - Sliders: the 1×1 refusal, the orientation rule, the 4-point dead zone and the `muteTap` field.
  - Brightness: the EDID check before a write, and `dlsym` for each private symbol.
  - Other apps: the lock rule before the Space rule, the drop under a menu, and the 150 ms
    activation limit with the AX fallback.
  - The log categories `volume` and `brightness`.
- 2026-12-12: The owner added **Dashboard On/Off** (section 10). Off ends typing mode, closes the
  "Open Web Tile" windows and orders the panel out. The touch device stays seized. A touch drops,
  or goes to the app under the finger with **Touch Other Apps**. The socket, the state, the timers,
  the notifications and the music in web tiles run on. `TouchGate` gets the input `dashboardOn`.
  **[call]**: the item comes before **Unlock Edge**, and the `UserDefaults` key is `dashboardOn`.
- 2026-12-12: The owner parked the Edge screen off (DDC/CI VCP 0xD6). It goes to §14.1 of
  `design.md`, next to Edge brightness by time of day, because the Edge can leave the display list
  while its screen is off.
- 2026-12-12: The owner asked for the Control Center look for sliders. The slider is a pill, and its orientation follows the tile shape.
- 2026-12-12: The owner asked for a switch like other macOS menu items. The menu now has a first row **Dashboard** with a self-drawn switch. It replaces the check item of section 10.1.
- 2026-12-12: The owner parked a sideways scroll inside web tiles. A sideways swipe still changes the page. The owner will revisit it later.
