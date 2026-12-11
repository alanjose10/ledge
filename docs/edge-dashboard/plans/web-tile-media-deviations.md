# YouTube Music in a Web Tile: Iterations, Deviations and Hardware Results

Spec: `../specs/web-tile-media.md`. Code on the branch `alan/web-safari`, commits `3f183d2` to the head of the branch.
The owner tested each step on the Edge on 2026-12-11. Each row below has the finding and the fix.

## Iterations and departures

| Step | Owner finding on the Edge | Fix |
|---|---|---|
| Ads only, then autoplay (`3f183d2`, `8bf7469`) | The tile played the ad. Then the music waited for a tap. The same wait came after each song. | The tile identifies itself as Safari. The new field `autoplay` lets the page start media with no tap. |
| The consent page, then `keepData` (`1182673`) | The YouTube consent page came back at each start of the app. | The new field `keepData` gives the tile a store of its own, with a version 5 UUID from the widget `id`. |
| A swipe stopped the music, then kept loaded (`c0819b3`) | A swipe to the next page stopped the music. | The web tile stays in the tree of all pages and is hidden. This is a variant of keeping all pages in the tree. A cache of views was rejected, because two grids exist (panel and simulator) and a view can be in one superview only. |
| The sign-in window became the Open Web Tile window (`f6c307c`, `d3ad0aa`) | A separate sign-in window did not hold the live session, and the music stopped at the switch. | The window is generic. It moves the live view of the tile, with no copy. The toolbar, Clear Site Data and pop-ups came with it. |
| YouTube sign-in gave `/oops` | After the Google password-nudge page and the Security Checkup page, YouTube showed `/oops`. | No code change. The sign-in worked on a later try, once the Google session was saved in the store of the tile. |
| `NSApp.activate()` refused for Edge touches (`80728bf`, `45b047d`) | In typing mode, the `x` of a `keystroke` button went to the tile, not to Chrome. | Cause: macOS refuses the activation for a touch (see the spec, §3). The panel was key while Chrome stayed active. The fix uses no activation: `FocusReturn`, `makeFirstResponder(nil)`, a check of the key state, and a throw (`DashboardHasKeyboard`) when the dashboard keeps the keyboard. The page script counts only trusted taps. |
| The window did not come to the front (`929326b`) | A tap on **Open in window** did not raise the window. | Same cause. The window is now a non-activating `NSPanel`. It uses `orderFrontRegardless()` and `makeKey()`. No code in the app calls `NSApp.activate()`. |
| The `orderOut` black flash, then the helper panel (`258ba24`) | At the end of typing mode, the Edge screen flashed black. | `orderOut` of the panel caused the flash. A helper panel (`KeyReleasePanel`) takes key status for a moment, so the dashboard panel gives it up with no change on screen. |
| NSPanel Esc closed the window, then `cancelOperation` (`258ba24`) | Esc in the YouTube Music search closed the whole window. | The window and its pop-ups override `cancelOperation`. Esc goes to the page. |
| The placeholder tap first raised the window, then brought the page back (`8e7e0eb`) | A tap on the placeholder raised the window, which was not the owner's goal. | A tap on the placeholder closes the window and puts the same page back in the tile. A pick of **Open Web Tile** raises the window. `WebTilePlacement` has the rule. |
| Keystroke buttons typed into the window (`2c8564b`) | The final review found it: with the window key, a Cmd-V button pasted into the page. | Owner decision: a keystroke button always sends to the front app. `KeystrokeGate` checks for a key window, hands the keyboard back, and checks again. If a window keeps the keyboard, no key posts. |
| The window took the keyboard back (`e94211f`) | A `keystroke` button failed with a red glow while the window was key. | A running app gives key status to the next window that can become key when the helper orders out. During the hand-back, `EditKeysWindow.canBecomeKey` is false (`KeyHandBack`). A test app failed 10 of 10 runs before the fix and passed 10 of 10 after it. |

## Deviations from the first brief

| Area | First brief | As built | Why |
|---|---|---|---|
| Hand-back at the end of typing mode | Activate the noted app | A first responder reset, a key check and a helper panel | macOS refuses the activation. |
| Keystroke button in typing mode | Send the keys at once | Wait for the noted app, for at most 0.5 s. Send no key if the dashboard still has the keyboard. | A key that goes to the dashboard is worse than a key that does not go. |
| Start of typing mode | Start at each focus after a tap | Start only for an editable element in the path of the last trusted tap. | A stale focus flag started typing mode at a tap on a song row. |
| Window activation | `NSApp.activate()` | `.nonactivatingPanel`, `orderFrontRegardless()` and `makeKey()` | Same cause as above. |
| Sign-in debug logs | Page navigation and pop-up logs | Removed. The window open, close and front logs stay. | They were only for the sign-in test. |

## Hardware checks of the owner

| Check | Result |
|---|---|
| A song plays after the ad with `autoplay` | Passed |
| A swipe to another page does not stop the music, and a swipe back does not reload | Passed |
| Google sign-in in the window | Passed on a later try |
| The tile is signed in after the window closes | Passed |
| The tile stays signed in after an app restart | Open (not reported) |
| The consent page does not show again after a restart | Open (not reported) |
| Chrome in front: type in the search field of the tile, then hold a `keystroke` button. The `x` goes to Chrome, and later keys go to Chrome | Passed |
| Esc ends typing mode with no black flash, and the music goes on | Passed |
| A pick of **Open Web Tile** opens the window in front, and typing works in it | Passed |
| Esc in the window closes the search of the page, and the window stays open | Passed |
| The window close puts the page back in the tile with no reload. The music goes on, and keys go to the front app | Passed |
| A tap on the placeholder brings the page back into the tile | Passed |
| The window is key: a `keystroke` button sends its key to Chrome, and a click on the window gives it the keyboard again | Passed |
| Clear Site Data signs out | Open |
