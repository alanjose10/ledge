# Milestone 4: Touch — Deviations and Hardware Results

Plan: `m4-touch.md`. Spec: `../specs/m4-touch.md`. Code on `main`, commits `ac58028` to `42b72e6`.

## Deviations from the plan

| Area | Plan | As built | Why |
|---|---|---|---|
| Scroll delivery (Task 6) | Post each event with `NSApp.postEvent` | Mouse events use `postEvent`. Scroll events go to the view that a hit test of the panel finds at the start of the scroll, with `scrollWheel(with:)`. | A scroll event made from a `CGEvent` has window number 0 and a location in screen space. AppKit sent it to the window under the real cursor, on the main display. `postEvent`, `NSApp.sendEvent`, `panel.sendEvent` and `CGEvent.postToPid` all failed in a test; the hit test worked. |
| Scroll rounding (Task 6) | `Int32(dy.rounded())` | The injector carries the rounding remainder inside one scroll. | A slow drag moves less than one point for each report, so the content stalled. |
| Lock notifications (Task 6) | Observe the four distributed notifications | With `suspensionBehavior: .deliverImmediately`, and one read of `CGSSessionScreenIsLocked` at start. | The app never becomes active, so AppKit can hold distributed notifications. The start read covers an app that starts on a locked screen. |
| Run loop mode (Task 5) | Main run loop | Common modes | In the default mode, HID callbacks stop while a menu or a mouse-tracking loop runs, which can deadlock against an injected press. |
| Gate on device removal (Task 6) | Not stated | A fresh gate keeps the conditions; removal handling is idempotent (it comes once for each of the three interfaces). | A lost release must not leave a stale decision for the next touch. |
| A touch cut by a screen change (Task 6) | Not stated | The rest of that touch is ignored. | Otherwise the next sample starts a press in the middle of a touch. |
| `outcome` signature (Task 4) | `outcome(pressSeconds:hasHoldAction:holdFired:endedInside:)` with `.hold` | `outcome(heldPastHoldTime:endedInside:)` with `{ tap, none }` | The other parameters and `.hold` had no use. |
| Scroll and the local event monitors (Task 6) | Each injected event passes the app's local monitors | Mouse events do. Scroll events go straight to the view, so the web widget's 120 s home watch sees only the press at the start of each scroll. | A result of the scroll fix. A scroll always starts with a press, so the watch still sees the touch. |
| Stray release (Task 6) | Not stated | A release with no touch down gives no wake and no event. | A release that arrives after a gate change must not act. |
| Lost release (final review) | Not stated | A gap of more than 0.1 s between reports while the finger is down ends the old touch, and the new report starts a new touch through the gate. | A lost release with the device still connected (sleep with the finger down) left a press and the gate latch set, so the next touch could act on a locked screen. Known limit: a main-thread stall over 0.1 s in a touch restarts the press at the current point. |
| Fast flick (final review) | A release in the still state gives a tap at the start point | A release past the slop gives `cancelPress`, and the swipe rule applies to the release point. | A flick with no middle report fired the widget under the start point. |
| Release after a hold (owner, 2026-12-11) | The release comes at the start point | The release gives `cancelPress`, so no tile acts on it. | The owner's decision: only a button with a `holdAction` acts on a hold. The mouse keeps the normal click. |
| Hold on a button with no `holdAction` (Task 8) | The release runs `action` | A release after 0.5 s runs nothing | The owner's decision after the hardware checks. Each button now uses the press-tracking gesture, not a SwiftUI `Button`, so a plain button lost the VoiceOver button trait. `.accessibilityAddTraits(.isButton)` and `.accessibilityAction` can restore it if VoiceOver matters. |

## Hardware results (2026-12-11, macOS 27, Apple M4, Edge on USB-C)

| Check | Result |
|---|---|
| Seize: cursor stays still, samples arrive | Pass: 783 samples, 0 cursor moves |
| Tap on buttons, session row, music control; cursor and frontmost app unchanged | Pass |
| Four corners | Pass: each corner acts; no offset was necessary |
| Swipe both ways, also from the web widget | Pass |
| Hold on a `holdAction` button: action and pulse, release runs nothing | Pass |
| Long press on a plain button runs nothing; a tap runs the action | Pass |
| Vertical scroll on the web widget | Fail with `postEvent`; pass after the hit-test fix (`b0c5694`) |
| Locked screen: a touch runs nothing | Pass |
| Display sleep: the first touch wakes the displays only | Pass |
| Unplug and replug | Pass |
| Input Monitoring after a build | Kept by the stable signature; no prompt showed |

## Open

- Momentum scroll: parked by the owner (`design.md` §14).
- The first-start prompt (permission not yet decided) was not run on the hardware: the permission was granted in the spike. A check needs `tccutil reset ListenEvent`, which removes the owner's grant.
- A grant of Input Monitoring with the app running: the menu retries the seize. Not checked, because the permission was already granted.
- The temporary "Touch test" page is still in the owner's `layout.json`, by the owner's choice. The original is `layout.json.before-touch-test` in the config folder.
