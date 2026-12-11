# Edge Dashboard: YouTube Music in a Web Tile — Design (as built)

Status: Built 2026-12-11 on the branch `alan/web-safari`. Hardware results: `../plans/web-tile-media-deviations.md`.
This document is the as-built design of the media options of the `core.web` tile (§10.6 of `design.md`).
Items that the lead decided without the owner have the mark **[call]**.

## 1. Intent

The owner wanted a full music player on the Xeneon Edge. The player is YouTube Music in a `core.web` tile.
It replaces the custom media tile (`core.now-playing`) for the owner. The player has search, queue, playlists and its own controls.

## 2. Goals, non-goals, anti-goals

### Goals

- A web tile plays YouTube Music from an ad to a song, and from one song to the next, with no tap.
- The tile keeps its sign-in after a restart.
- The owner can sign in, and can type a search, from the Edge.
- A swipe to another page does not stop the music.

### Non-goals

- The Now Playing tile and the media keys for the web player. The web player has its own controls.
- A web tile that the socket or a script controls. No bridge from the page to the app exists.
- Sign-in on the Edge itself. The sign-in uses a normal window.
- A shared sign-in between tiles, or with a Safari profile.

### Anti-goals

The design fails when one of these occurs:

- A page, a socket request or a state value starts typing mode, or reads a key.
- The dashboard keeps the keyboard after typing mode ends.
- A `keystroke` button sends its keys to the dashboard.
- The Edge screen flashes black at the end of typing mode.
- The page reloads, or the music stops, at a page change or at a move to a window.

## 3. Constraints

- A touch from the Edge never goes through the window server. `HIDTouchInput` seizes the device, and `TouchInjector` posts events to the app. macOS therefore never activates the app for a touch.
- macOS 14 and later refuses `NSApp.activate()` when the app has no user input from the window server (cooperative activation). The app cannot rely on activation.
- A non-activating panel can be the key window while its app is not active.
- A `WKWebView` can be in one superview only.
- WebKit treats a page that is not in a window as a background page.
- Google and YouTube check the browser identity, and they check for cookies and a consent answer.
- Page content, its messages and its focus events are untrusted input.

## 4. Options of the tile

| Field | Default | Effect |
|---|---|---|
| (always) | | The tile sends a Safari user agent, so pages that check the browser load. |
| `autoplay` | `false` | `true` lets the page start media with no tap. |
| `keepData` | `false` | `true` gives the tile a store of its own that stays after a restart. |
| `keyboard` | `false` | `true` lets a tap on a text field start typing mode. |

Choices:

- **Safari user agent.** The tile and the Open Web Tile window use the same text. The page then offers the same player and the same sign-in as in Safari.
- **`autoplay`.** It sets the media types that need a user action to none. Without it, the page waits for a tap after each ad and each song.
- **`keepData`.** The tile uses a `WKWebsiteDataStore` with a fixed identifier: a version 5 UUID from a fixed namespace and the widget `id`. The store is in `~/Library/WebKit/<bundle id>/WebsiteDataStore/<UUID>/`. No two tiles share a store. A new `id` gives a new, empty store. The app does not remove a store when a tile goes away **[call]**.
- **`keyboard`.** It is off by default. A tile without it gets no keyboard path at all: the app installs no script and no message handler.

## 5. Web tile lifetime

A web tile stays loaded when its page does not show. Its media continues, and its page does not load again when the page shows again.

### Approaches

| Approach | Result |
|---|---|
| **A. Keep the view of each web tile in the tree of all pages, and hide it (picked).** The grid shows the tile of the current page and hides the others. The hidden tile gets no touch. | One view for each tile, so no state to move. The page keeps playing. |
| B. A cache of web views outside the tree. | Rejected. Two grids exist (the panel and the simulator), and a view can be in one superview only. A cache needs a rule for who owns the view. |
| C. Keep the old behavior: build the view at each page change. | Rejected. The music stops at each swipe. |

A is a variant of "keep all pages in the tree" for the web tile only. Other tiles keep the lifecycle of §8.2 of `design.md`.

Rules:

- A layout change to the `config` or the `id` of a tile gives the tile a new page.
- The 120 s return to `url` and `refreshSeconds` continue while the tile is hidden.
- A hidden tile gets no touch. A tap at its place operates the tile that shows.
- WebKit can slow the timers of a hidden page. The owner accepts this.

## 6. Typing mode

The dashboard never takes the keyboard (§2 and §6.1 of `design.md`). Typing mode is the one exception. It exists for a tile with `keyboard: true`, so that the owner can search in YouTube Music.

### Approaches

| Approach | Result |
|---|---|
| **A. The panel becomes the key window for a short time, with no app activation (picked).** | Works with the touch path of §3. The app in front stays the active app. |
| B. Activate the app, and give the activation back at the end. | Rejected. macOS refuses the activation for a touch (§3). Typing then went to the panel while the front app stayed active. |
| C. A text field of the app on top of the page, and a copy of the text to the page. | Rejected. It needs a bridge from the app to the page, and the page cannot use its own suggestions. |

### Start rule

- The page script tells the app about a real tap on a text field. It counts a `pointerdown` only when `event.isTrusted` is true.
- The script reports "in" only for an editable element in the path of the last real tap. A label or an icon that moves the focus later does not count.
- The app records the time of the tap itself, from the native event. The focus must come 1 s or less after the tap on the same tile. A page cannot forge the time.
- One tap starts typing mode one time only.
- The app accepts only the messages "in" and "out". The message has no time and no text.
- At the start, the app notes the app in front. It makes the panel the key window.

### End triggers

Typing mode ends when the field loses the focus, at Esc or Return, at a tap or click outside the tile, at a page change, at a new page in the tile, at a screen lock, a screen saver or sleep, at a layout change that removes the tile or sets `keyboard` to `false`, and after 60 s with no key. Esc and Return reach the page first, so a search runs.

### Hand-back

The end must give the keyboard to the noted app, with no visible flash. `NSApp.activate()` cannot do this (§3), and `orderOut` made the Edge flash black.

- **A helper panel (picked).** At the end, a small `KeyReleasePanel` becomes the key window for a moment. The dashboard panel then gives up key status. The noted app stays active, and no window changes its order on screen.
- **`makeFirstResponder(nil)` and `orderOut` (rejected).** `orderOut` of the panel flashed the Edge black.
- **Activate the noted app only (rejected).** The noted app was already active, so the call did nothing. The panel stayed key.

The end also:

- clears the first responder before it clears `allowsTyping`, so a stray key reaches no page;
- logs `appActive`, `windowKey` and the front app (`.public`, fixed values) at the start and at the end.

### Keystroke buttons

- A tap on a `keystroke` button in typing mode first ends typing mode.
- `FocusReturn` (in `EdgeCore`) holds the noted app for 2 s after the end. A button in that time waits for the noted app, for at most 0.5 s. One button uses up the return.
- An activation of any other app clears the return.
- If a dashboard window still has the keyboard after the wait, the button sends no key. The action fails with the cause `dashboard has the keyboard` (`DashboardHasKeyboard`). A key that goes to the dashboard is worse than a key that does not go.

## 7. The Open Web Tile window

The panel takes no keyboard out of typing mode. For a sign-in, and for long typing, the owner opens the tile in a normal window from the menu bar item **Open Web Tile**. The item shows only for `core.web` tiles with `keepData`.

### Approaches

| Approach | Result |
|---|---|
| A. A separate sign-in window with its own page. | Built first, then rejected (see the deviations log). A second page does not hold the live session of the tile, and the music stops at the switch. |
| **B. Move the live view of the tile into the window (picked).** One owner object holds the live view of each tile. The tile and the window both reach it. | The page is the same page. Media continues. Nothing reloads. |
| C. Copy the page into a second view. | Rejected. Two pages play, and the state differs. |

### Rules

- **Move, not copy.** While the page is in the window, the tile shows the placeholder **In a window · tap to bring back**. The simulator has its own pages and never moves its page.
- **Toolbar.** Back, Forward, Reload, an address field and **Clear Site Data**. The address field accepts only `https` and `http`, and adds `https://` to an address with no scheme.
- **Clear Site Data.** It asks for confirmation. It removes all cookies and site data of the tile store, and loads `url` again.
- **Pop-ups.** Only in the window, a page can open a pop-up in a second window. It shares the store and the configuration, so `window.opener` works. It closes when the page calls `window.close()`. The tile itself opens no pop-ups.
- **No activation.** The window is an `NSPanel` with `.nonactivatingPanel`. The app shows it with `orderFrontRegardless()` and `makeKey()`. No code in the app calls `NSApp.activate()` (§3).
- **Esc.** An `NSPanel` closes at Esc by default. The window overrides `cancelOperation`, so Esc goes to the page (the search closes) and the window stays open.
- **Placeholder tap.** A tap on the placeholder closes the window and puts the same page back in the tile. A second pick of **Open Web Tile** brings the window to the front.
- **Close.** The page goes back into the tile and stays where it was. The keys go back to the app that was in front. A layout change that removes the tile or changes its `config` or `id` closes the window.
- **Timers.** The 120 s return and `refreshSeconds` stop while the page is in the window.
- **Limits.** The window refuses downloads, file uploads, camera, microphone and other URL schemes. A crash of the web content reloads the page in the window.
- **Typing mode** does not start while the page is in the window.

`WebTilePlacement` (in `EdgeCore`) is the pure model: it tells where the page is (tile or window) and what each action does (open, tap, close, drop).

## 8. Privacy and security

- The `keepData` store holds the cookies of the tile. The sign-in stays in that store only.
- Typing mode sends no field value to the app. The log shows only fixed values.
- The page has no bridge other than "in" and "out", and only when `keyboard` is `true`.
- What leaves the Mac: the requests of the page to its own sites. The README lists this.
- The address field is the only place where the app reads text for a URL. It accepts only `https` and `http`.

## 9. Tests

- `EdgeCore` holds the pure logic with tests: `TypingGate`, `FocusReturn`, `WebTilePlacement`, the rendered-widget rules for the kept tiles.
- The AppKit glue (`TypingWindowHost`, the window host) and the page script have no automatic test. The README checklist covers them on the Edge.

## 10. Decision log

- 2026-12-11: The owner wanted a full music player on the Edge, in place of the custom media tile. The Now Playing tile and the media keys stay out of scope for the web player.
- 2026-12-11: The tile sends a Safari user agent, so Google and YouTube accept the page.
- 2026-12-11: `autoplay` and `keepData` are opt-in fields. Their defaults keep the old behavior.
- 2026-12-11: The `keepData` store identifier is a version 5 UUID from a fixed namespace and the widget `id` **[call]**. The app keeps a store when its tile goes away **[call]**.
- 2026-12-11: A web tile stays loaded across page changes. The view stays in the tree and is hidden. A cache was rejected, because two grids exist.
- 2026-12-11: Typing mode is the one exception to the keyboard-focus anti-goal. It needs `keyboard: true` and a real tap on a text field.
- 2026-12-11: The app does not call `NSApp.activate()` anywhere. macOS refuses it for a touch from the Edge.
- 2026-12-11: The end of typing mode uses a helper panel. `orderOut` made the Edge flash black.
- 2026-12-11: The sign-in window became the generic Open Web Tile window. It moves the live page. It does not copy it.
- 2026-12-11: A `keystroke` button that finds the dashboard with the keyboard sends no key and fails with `dashboard has the keyboard`.
- 2026-12-11: The window overrides `cancelOperation`, so Esc goes to the page.
- 2026-12-11: A tap on the placeholder brings the page back into the tile. It does not raise the window.
- 2026-12-11: The feature is built. The iterations and the hardware results are in `../plans/web-tile-media-deviations.md`.
