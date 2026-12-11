# Edge Dashboard, Milestone 4: Touch — Design

Status: approved by the owner, 2026-12-11. Built and checked on the hardware, 2026-12-11. This document is the separate design that §11.2 and §14 of
`design.md` ask for. It uses the answers of the touch spike in the decision log of
`design.md` (2026-12-11). Items that need a check on the hardware have the mark
**[verify]**.

## 1. Intent

The owner touches the Xeneon Edge to operate the dashboard. Today macOS maps the touch
of the Edge to the full main display, so a touch on the Edge moves the cursor and clicks
on the main display. After milestone 4, a touch on the Edge operates the dashboard on the
Edge, the cursor does not move, and the frontmost app does not change.

The owner wants four gestures: tap, hold, horizontal swipe and vertical scroll.

## 2. Goals, non-goals, anti-goals

### Goals

- A tap operates the widget under the finger, as a mouse click does now.
- A hold on a `core.button` with a `holdAction` runs that action. A hold on a button
  with no `holdAction` runs nothing. A hold on a different widget runs nothing at
  release.
- A horizontal swipe changes to the next or the previous page, everywhere on the
  page, also on a web widget.
- A vertical drag scrolls the content under the finger. In milestone 4 only `core.web`
  has content that scrolls.
- A swipe or a scroll never fires a tap or a hold.
- Touch continues after an unplug and replug of the Edge, and after sleep and wake.
- A touch does nothing while the screen is locked or covered (5.6).

### Non-goals

- Multi-touch. The device gives one point only (spike, Q1).
- Momentum after a scroll. The scroll stops when the finger leaves the screen. The owner
  parked momentum as a later improvement (§14 of `design.md`).
- Scroll in the session list, the status list or a different native widget. These
  widgets show "+N more" today; scroll in them is separate widget work.
- A page that follows the finger during a swipe. The page changes at release **[call]**.
- Page swipe with the mouse or the trackpad, in the panel or in the simulator.
- Portrait orientation, iCUE, and touch for a display that is not the Edge.
- Horizontal scroll in a web page. A horizontal drag always changes the page **[call]**.

### Anti-goals

The design fails, also if it works in other respects, when one of these occurs while the
app runs with the permission:

- A touch on the Edge moves the cursor or clicks on the main display.
- A swipe or a scroll fires a button, a session row or a link.
- A touch makes the dashboard app active or changes the key window.
- A touch runs an action while the screen is locked, the screen saver shows, or the
  displays sleep.

## 3. Constraints

- Touch comes from a separate USB device: vendor ID `0x27C0`, product ID `0x0859`. All
  input comes on its absolute-mouse interface (usage page `0x01`, usage `0x02`, report ID
  `0x07`, 7 bytes). The digitizer interface sends nothing (spike, Q1).
- Report `0x07`: byte 0 is the report ID, byte 1 holds the buttons (bit 0 is the touch),
  bytes 2–3 are X (little-endian, 0 to 16383, left to right), bytes 4–5 are Y
  (little-endian, 0 to 9599, top to bottom), and byte 6 is a wheel value that is always 0.
- While a finger touches, the device sends a report about each 8 ms, also when the
  finger does not move. The report with bit 0 clear is the release.
- A seize (`kIOHIDOptionsTypeSeizeDevice`) needs the Input Monitoring permission only.
  While the app holds the seize, the cursor does not move and the app gets each report.
  The system releases the seize when the process stops (spike, Q2 and Q3).
- Synthetic mouse events operate SwiftUI buttons and `WKWebView` in the panel, and the
  panel does not become key (spike, Q4 and Q5).
- `WebPageCoordinator` sees input through `NSEvent.addLocalMonitorForEvents`, for its
  return to the config page after 120 s. An event that goes directly to
  `NSWindow.sendEvent` can skip that monitor. The injection path must let the monitor see
  each synthetic event **[verify]**.
- No third-party packages. No automatic test opens a real HID device or posts a real
  event (as for the other system types, §13 of `design.md`).

## 4. Approaches

Three approaches were considered.

**A. One touch interpreter that sends normal mouse input (picked by the owner).** A new
part follows the finger and decides the gesture. A tap or a hold becomes a mouse press
and release. A horizontal swipe becomes a page change. A vertical drag becomes
scroll-wheel events. The widgets see only mouse input, so only `core.button` changes, for
`holdAction`. The hold of a button also works with the mouse.

**B. Raw pass-through.** The finger becomes mouse down, drag and up, and the grid gets a
SwiftUI drag gesture for the swipe. This is the smallest change, but a vertical drag in a
web page selects text and does not scroll, and a swipe that starts on a button can fire
it. B does not meet the goals.

**C. A touch interface for widgets.** Each widget gets tap, hold and scroll callbacks in
place of mouse input. This gives the most control, but each widget changes, the web
widget needs injected JavaScript, and the mouse and the touch paths become different.

The owner picked A on 2026-12-11.

## 5. Architecture

```
TouchScreen (USB HID) ──seize──▶ HIDTouchSource          (EdgeServices)
                                      │ TouchSample(down, x, y, time)
                                      │ (dropped while the screen is locked, 5.6)
                                      ▼
                                 TouchInterpreter         (EdgeCore, pure)
                                      │ TouchOutput
                                      ▼
                                 TouchInjector            (EdgeShell)
                     ┌────────────────┼──────────────────┐
              mouse events      scroll events      DashboardModel.switchPage
              to the panel      to the panel       (.next / .previous)
```

`TouchService` (§11.1 of `design.md`) stays the one interface for input from the Edge.
`HIDTouchInput` replaces `PointerInput` as its implementation in the normal mode.

### 5.1 `TouchReport` (EdgeCore)

A pure parser. It turns the bytes of report `0x07` into a `TouchSample`: `down` (bit 0
of byte 1), and `x` and `y` as fractions from 0 to 1 of the logical ranges (16383 and
9599), with the origin at the top left. A report with a different ID or a different
length gives no sample.

### 5.2 `HIDTouchSource` (EdgeServices)

- Uses `IOHIDManager` with a match on vendor ID `0x27C0` and product ID `0x0859`, and
  opens with `kIOHIDOptionsTypeSeizeDevice`. It seizes each interface of the device, so
  that no interface can move the cursor.
- Gets device-match and device-removal callbacks. After an unplug, a replug or a wake, the
  device comes back as a new match, and the source seizes it again.
- Delivers each sample with the time of the report on the main actor.
- Sits behind a protocol, so that tests can give recorded samples.
- Holds the seize while the app runs, also when no panel is on the Edge. Without the
  seize, a touch clicks on the main display (anti-goal). Samples that arrive when the
  panel is not on the Edge are dropped.

### 5.3 `TouchInterpreter` (EdgeCore)

A pure state machine. Input: `TouchSample` values with their times. Output: a list of
`TouchOutput` values. It needs no timer, because the device sends a report each 8 ms
while the finger is down.

States and rules. The values are **[call]**, tunable constants in points of the Edge at
scale 1:

| Value | Start value |
|---|---|
| Slop: the movement that starts a drag | 10 points |
| Hold time | 500 ms |
| Swipe: the smallest horizontal distance at release | 120 points |
| Swipe or scroll: the direction rule | The larger axis is at least 1.5 times the smaller axis |

1. **Down.** The interpreter gives `press(at:)` at once, so that the press style shows
   with no delay.
2. **Still, within the slop.** At release the interpreter gives `release(at:)` at the
   start point. The widget decides tap or hold from the press time. A button with a
   `holdAction` runs it when the press reaches the hold time (5.5).
3. **Still for the hold time.** The touch becomes a locked press. Later movement does
   not start a drag. At release the interpreter gives `cancelPress`, so no widget sees a
   click. A button with a `holdAction` has already run it at the hold time (5.5). This
   rule is for touch only; the mouse keeps the normal click of each widget.
4. **Movement past the slop before the hold time.** The interpreter gives
   `cancelPress`, and then picks the axis by the direction rule.
   - **Horizontal:** a swipe, on each widget type. At release, a horizontal distance
     of at least 120 points gives `page(.next)` for a finger that moves to the left, or
     `page(.previous)` for a finger that moves to the right. A shorter distance gives
     nothing.
   - **Vertical:** scroll. Each new sample gives `scroll(dx:dy:phase:)` with the change
     since the last sample. The phases are `began`, `changed` and `ended`, so that
     WebKit treats it as a scroll gesture.
   - **No clear axis:** nothing until the movement gives a clear axis.
5. **Release in a drag.** A scroll gives `scroll(phase: .ended)`. A swipe gives its page
   output or nothing.

### 5.4 `TouchInjector` (EdgeShell)

- Maps a sample to a point on the screen of the Edge: `x` times the width and `y` times
  the height of `NSScreen.frame`, with the y axis flipped for AppKit. This works in the
  1x and in the HiDPI mode. Before it accepts touch, it checks that the panel is on a
  screen whose localized name contains `XENEON EDGE`. The touch device and the display
  have no link in the system, so the name is the link **[call]**.
- Makes `NSEvent` values: `leftMouseDown` and `leftMouseUp` for press and release, with
  the panel window number and a click count of 1. For `cancelPress` it sends
  `leftMouseUp` at a point outside each widget, so that no button fires **[verify]**.
  For scroll it makes a `CGEvent` scroll event in pixel units with the phase, and turns it
  into an `NSEvent`.
- Sends each mouse event with `NSApp.postEvent(_:atStart:)`, so that the local event
  monitors see it. A scroll event made from a `CGEvent` has no window, and AppKit sends it
  to the window under the real cursor. So the injector hit-tests the panel at the start of
  a scroll and gives each scroll event of that gesture to that view with
  `scrollWheel(with:)` (checked on the hardware, 2026-12-11).
- Calls `DashboardModel.switchPage(.next)` or `.previous` for a page output.
- Never moves the cursor, never activates the app and never makes the panel key.

### 5.5 `core.button` with `holdAction`

- New optional config field `holdAction`: an action, as `action`. It runs with the same
  origin as `action` (`.layout`). Layout validation checks it as it checks `action`.
- A button with a `holdAction` runs it when the press reaches the hold time, while the
  finger or the mouse button is still down. The release after that does not run
  `action`.
- At the hold time the tile gives a short pulse, so that the owner knows the hold action
  ran **[call]**.
- A button with no `holdAction` runs `action` at a release before the hold time. A
  release after the hold time runs nothing, and the tile gives no pulse.
- The mouse gets the same hold, because the button sees the same press and release.

### 5.6 Locked screen, screen saver, sleep

The seize stays in all these states, so a touch never reaches the main display.

- While the screen is locked, the screen saver shows, or the user session is not active
  (fast user switch), the injector drops each touch **[call]**. AppKit does not check
  whether the lock screen covers the panel, so without this rule a touch on a locked Mac
  can run an action that nobody sees.
- While the displays sleep, the first touch only wakes them, with
  `IOPMAssertionDeclareUserActivity`, and the injector drops the rest of that touch
  **[call]**. A seized device sends no input to the system, so without this rule a touch
  on a dark Edge does not wake it.
- The sources for these states are the distributed notifications
  `com.apple.screenIsLocked` and `com.apple.screenIsUnlocked`,
  `com.apple.screensaver.didstart` and `com.apple.screensaver.didstop`, and the
  `NSWorkspace` notifications for session activity and screen sleep **[verify]**. The
  rule that decides "drop" is pure and in `EdgeCore`, so a test can cover it.

### 5.7 Permission

- The app checks Input Monitoring with `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)`.
- At the first start with the touch device present and the permission not decided, the
  app calls `IOHIDRequestAccess` once, which shows the system prompt **[call]**.
- While the permission is not granted, the menu has the item "Grant Input Monitoring
  Permission…", which opens the Input Monitoring pane of System Settings. This follows the
  item for Accessibility.
- Touch then behaves as today: it moves the cursor on the main display.
- After a grant the seize can need a restart of the app **[verify]**. If it does, the
  menu item says so.
- The stable signature identity `Edge Dashboard Signing` keeps the permission over a
  build.

### 5.8 Private mode

In private mode (`EDGE_DASHBOARD_HOME`) the app never opens the touch device and never
asks for the permission. `LaunchMode` gets a flag for this, as for the other system
features.

### 5.9 Logs

A new log category, `touch`. Logs contain the device events (match, removal, seize
result), the permission state and the gesture kinds. They contain no coordinates above
the debug level.

## 6. Tests

- `TouchReport`: the recorded bytes from the spike, a report with a different ID, a short
  report.
- `TouchInterpreter`: recorded sample sequences for a tap, a hold, a swipe in each
  direction, a short swipe, a vertical scroll, a horizontal scroll on a web widget, jitter
  within the slop, a diagonal drag, two fast taps, and a hold followed by movement. A
  horizontal drag that starts on a web widget is a swipe.
- The drop rule of 5.6 for each state.
- `core.button`: decode and validation of `holdAction`; the rule for tap and hold with an
  injected clock, where the view logic allows it.
- The real HID device, the event injection and the permission get manual checks only.

## 7. Manual checks

Add these to the manual checklist in the README:

- A tap on each widget type operates it. The cursor does not move.
- A hold on a button with a `holdAction` runs that action, and its release runs nothing.
- A swipe changes the page in both directions. A swipe that starts on a button or on
  the web widget does not fire it and changes the page.
- A vertical drag scrolls the web widget, and its 120-second return counts the touch as
  input.
- The four corners: a touch at each corner of the Edge hits within a few points of it
  **[verify]**.
- Unplug and replug, sleep and wake: touch works again.
- With the screen locked, a touch on a button runs nothing. With the screen saver on, a
  touch runs nothing. With the displays asleep, a touch wakes them and runs nothing.
- The frontmost app and the key window do not change after each gesture.
- With the permission removed, the menu item shows, and touch moves the cursor as before.

## 8. Done when

All the manual checks pass on the Edge, and the owner uses touch for a full work day.

## 9. Changes to `design.md`

- §10.2: the `holdAction` field.
- §11.1: `HIDTouchInput` replaces `PointerInput` in the normal mode; the gestures as
  built.
- §6.5: the menu item for Input Monitoring.
- §11.1: the drop rule for the locked screen, the screen saver and sleep.
- §12: the `touch` log category.
- §14: milestone 4 content.

## 10. Left to the builder

- Internal type names and the file layout in each target.
- The exact tuning of the constants in 5.3, after a test on the Edge.
- The look of the hold pulse.
- How the button finds the hold time (a SwiftUI gesture or its own press tracking), if
  the rules of 5.5 hold.

## 11. Decision log

- 2026-12-11: The owner wants tap, hold, horizontal swipe and vertical scroll.
- 2026-12-11: A hold runs a new optional `holdAction` of `core.button`. Picked by the owner
  over a hold that does nothing yet and a hold as a right-click.
- 2026-12-11: Approach A, one touch interpreter that sends normal mouse input. Picked by
  the owner.
- 2026-12-11: Builder check. A horizontal drag is a page swipe on each widget, also on a
  web widget, so that a page with a large web widget can still change. A touch does
  nothing while the screen is locked, the screen saver shows or the session is not
  active. The first touch on sleeping displays only wakes them. These are calls of the
  designer, for the owner to check.
- 2026-12-11: After the hardware checks, the owner decided that a hold on a button with
  no `holdAction` runs nothing, because a long press that still opens the app feels
  wrong. Momentum scroll is parked as a later improvement.
- 2026-12-11: The owner extended the hold rule to each tile: after a touch hold, the
  release runs nothing. Only a button with a `holdAction` acts on a hold.
