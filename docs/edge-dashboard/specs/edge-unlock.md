# Edge Dashboard: Unlock Edge — Design

Status: draft for approval.
Owner decisions: `.superpowers/unlock/decisions.md` in the `alan/edge-unlock` worktree (2026-12-11).

Items that depend on the system have the mark **[verify]**.
Items that the author decided without input from the owner have the mark **[call]**.

## 1. Intent

The owner wants to lend the Edge to a normal app for a short time, for example a Google Meet
window in a video call. After that, the owner goes back to the dashboard. Today the panel is on
each Space of the Edge, so a Space switch on the Edge still shows the dashboard.

A menu bar item, **Unlock Edge**, puts the panel on one Space of the Edge only. The other Spaces
of the Edge are then normal desktops.

## 2. Goals, non-goals, anti-goals

### Goals

- A check item **Unlock Edge** in the menu bar item. The app saves it in `UserDefaults`. It is off
  by default.
- Off (locked): the behaviour of today. The panel is on each Space of the Edge.
- On (unlocked): the panel is on one Space of the Edge. The owner uses the normal macOS Space
  switch on the Edge (Ctrl-→, Ctrl-←, or a trackpad swipe) to get to a normal desktop.
- A change to off puts the panel on each Space again at once.
- While the Edge shows a Space without the panel, a touch on the Edge does nothing.

### Non-goals

- Touch for other apps. A touch on another Space is dropped. To send it as a real click is a later
  improvement.
- A Space switch from the app. The owner uses the macOS Space switch.
- Code that limits the switch to the Edge. macOS does this when "Displays have separate Spaces" is
  on, which is the default. The README tells the owner to keep it on.
- A lock that stops a Space switch. Apps cannot remove or block the Spaces of a display, so "locked"
  means only that the panel is on each Space.

### Anti-goals

- The dashboard takes focus, in either state (design.md §2). A "send ⌘B" button then sends the keys
  to the dashboard.
- A touch on a Space without the panel runs a dashboard action that nobody sees.
- A display change while unlocked pulls the Edge back to the dashboard Space in a video call.

## 3. Rejected approach: a full-screen window

When unlocked, the dashboard could be a native full-screen window, with its own Space. The owner
rejected this:

- A native full-screen window needs the app to be active. The app then takes the focus, and a
  keystroke button sends its keys to the dashboard.
- A full-screen Space can show the menu bar and the Dock on the Edge.
- The app then needs two window paths, one for each state, which doubles the window code.

## 4. Design

### 4.1 The menu item

`StatusItemController` adds **Unlock Edge** after the **Display** submenu. A check mark shows the
state. A click turns the state over. The item is always available, also with no target display: the
state then applies when the panel next shows.

The title stays **Unlock Edge**. The item has a tooltip: "Unlock: the dashboard stays on the Edge
desktop shown now, and the other Edge desktops are free for apps. Lock: the dashboard covers every
Edge desktop."

`DisplayManager` owns the state, as it owns the display selection. Its property `unlocked` reads and
writes the key `unlockEdge` in `UserDefaults`. A write applies the new state to the panel at once.
`DisplayManager.start()` applies the saved state before the first attach.

Private mode makes no panel and no menu bar item, so it never reads or writes the key.

### 4.2 The panel on one Space

`DashboardPanel` keeps two collection behaviours:

| State | `collectionBehavior` |
|---|---|
| Locked | `[.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]` (as today) |
| Unlocked | `[.transient, .ignoresCycle, .fullScreenAuxiliary]` **[call]** |

- The unlocked set removes `.canJoinAllSpaces`. A window without it belongs to one Space
  (verified 2026-12-11).
- The unlocked set also removes `.stationary`. A stationary window stays in place above the Mission
  Control view, so the panel covered Mission Control on the Edge (owner check on the Edge). Without
  it, Mission Control works on the Edge. It shows the Spaces bar and the windows of the Edge. The
  owner can add a desktop, or drag a covered app to another desktop or display (verified 2026-12-11).
- `.transient` hides the panel in Mission Control. It is the default for a window above the normal
  level, so the flag only makes the intent clear. The fallback is `.managed`, which gives a Mission
  Control tile.
- The level, the style mask, `canBecomeKey` and `canBecomeMain` do not change. Mission Control hides
  a transient window at each level, so the level stays `.mainMenu + 1` (verified 2026-12-11). If Mission
  Control still shows under the panel, lower the level only while unlocked. The panel never takes
  focus in either state.
- Locked, the panel still covers Mission Control on the Edge. The owner unlocks to use Mission
  Control there.
- Unlock needs at least two desktops on the Edge. To add one, the owner quits the dashboard or
  unlocks it, then clicks **+** in Mission Control on the Edge.
- Locking covers each app on the Edge. To get to an app again, the owner switches the Edge to the
  desktop for the panel, unlocks, and switches to the desktop of the app. Or the owner unlocks and
  moves the window in Mission Control.

### 4.3 Which Space

- Change to unlocked, with the panel shown: the panel orders out and orders in again. A window that
  orders in without `.canJoinAllSpaces` goes on the current Space of its display. Thus the panel goes
  on the Space that the Edge shows now (verified 2026-12-11).
- Start with the state unlocked: the first attach orders the panel in, so it goes on the current Space
  of the Edge (verified 2026-12-11).
- Change to locked: the panel gets `.canJoinAllSpaces` and orders to the front. It then shows on each
  Space at once.

### 4.4 Display changes while unlocked

The app does not keep a Space ID. macOS has no public API for one.

- `DashboardPanel.attach(to:)` always sets the frame. While unlocked, it orders the panel to the
  front only when the panel is not ordered in **[call]**. An order to the front of a window on a
  hidden Space can switch the Edge to that Space **[verify]**. A wake or a display change in a video
  call must not do that.
- After an unplug, the panel orders out. At the replug, it orders in on the current Space of the Edge
  **[verify]**.
- After a sleep and a wake, macOS keeps the Space of the panel **[verify]**.
- If the panel goes on a wrong Space, the owner turns **Unlock Edge** off and on again. The panel
  then goes on the current Space of the Edge.

### 4.5 Touch

The seize of the touch device stays in both states, so a touch never reaches the main display.

`SessionConditions` in `EdgeCore` gets two inputs:

- `edgeUnlocked`: the panel is on one Space only. Default `false`.
- `panelSpaceVisible`: the panel shows on the Edge now. Default `true`.

`TouchGate` drops a touch when `edgeUnlocked` is `true` and `panelSpaceVisible` is `false`. The
rules of m4-touch.md §5.6 stay, and the sleep rule comes first: a touch on a dark Edge wakes it,
also on another Space. The first sample of a touch decides for the whole touch, as before. A Space
switch in a touch thus cannot leave a touch half delivered.

While locked, the gate ignores `panelSpaceVisible`. The locked state thus keeps the touch behaviour
of today.

`TouchInjector` fills both inputs for each sample:

- `edgeUnlocked` comes from the collection behaviour of the panel.
- `panelSpaceVisible` comes from `panel.occlusionState.contains(.visible)` **[call]**. The window
  server sets the occlusion state for each window, on each display. A full-screen panel at level
  `.mainMenu + 1` is visible only when the Edge shows its Space (verified 2026-12-11).
- The rejected source is `NSWindow.isOnActiveSpace`. With separate Spaces for each display, it is
  not clear whether "active Space" means the Space of the Edge or the Space of the display with the
  focus. The hardware check confirmed `occlusionState`, so the app does not use this source. The
  injector logs `space visible` only when the value changes.

The app reads the state at each touch, so it needs no observer for
`NSWorkspace.activeSpaceDidChangeNotification`.

### 4.6 Logs

- Category `display`: the state at start and at each change, as `unlocked=true` or `unlocked=false`.
- Category `touch`: at each new touch while unlocked, `space visible=… active=…`. The first value is
  the occlusion state, the second value is `isOnActiveSpace`.

## 5. Tests

- `TouchGate`, in `EdgeCore`:
  - Unlocked, with the panel Space hidden: drop.
  - Unlocked, with the panel Space visible: deliver.
  - Locked, with the panel Space hidden: deliver. The locked state ignores the Space input.
  - Unlocked, hidden and asleep: wake and drop.
  - A Space switch in a touch does not change the decision for that touch.
- The collection behaviour, the Space placement, the occlusion state and the menu item are AppKit.
  They get manual checks only, as for milestone 4.

## 6. Manual checks

On the Edge, with "Displays have separate Spaces" on and at least two Spaces on the Edge:

- With **Unlock Edge** off, the panel shows on each Space of the Edge, as before.
- Turn **Unlock Edge** on. The panel stays on the current Space of the Edge.
- Move the pointer to the Edge and press Ctrl-→. The Edge shows a normal desktop. The main display
  does not change.
- Open an app window on that desktop. It works with the mouse and the keyboard.
- On that desktop, a touch on the Edge does nothing. The log shows `drop`.
- Press Ctrl-←. The dashboard shows, and a tap on a button works.
- A keystroke button still sends its keys to the frontmost app.
- Unlocked, with the pointer on the Edge, Mission Control shows the Spaces bar and the windows of
  the Edge. The panel does not cover it. Drag an app window to another desktop.
- Locked, the panel does not show as a window in Mission Control.
- With one desktop on the Edge, unlock, and click **+** in Mission Control on the Edge. A second
  desktop shows.
- Put an app on the second desktop, then lock. The panel covers the app. Switch the Edge to the
  other desktop, unlock, and switch to the desktop of the app. The app shows. Repeat, but move the
  window in Mission Control.
- Turn **Unlock Edge** off while the Edge shows the normal desktop. The panel shows at once.
- Quit and start the app with **Unlock Edge** on. The panel shows on the current Space of the Edge.
- While unlocked, on the normal desktop: sleep and wake, then unplug and replug the Edge. Note
  which Space shows and where the panel is. The Edge must not jump to the dashboard Space.
- Compare the two values of the `space visible=… active=…` log line on each Space.

## 7. Changes to `design.md`

- §6.1: the row "Same on all Spaces" names the locked state, and a new row names the unlocked state.
- §6.5: the item **Unlock Edge** after **Display**.
- §11.1: the drop rule for a Space without the panel.
- §14.1: touch for other apps on another Space, as a later improvement.

## 8. Decision log

- 2026-12-11: The owner decided the feature: a check item **Unlock Edge**, off by default, saved in
  `UserDefaults`. Unlocked, the panel is on one Space of the Edge. The owner uses the macOS Space
  switch. A touch on another Space is dropped. The owner rejected a native full-screen window.
- 2026-12-11: Builder calls. The unlocked collection behaviour removes only `.canJoinAllSpaces`. The
  visibility for the touch rule comes from the occlusion state. While unlocked, a display change does
  not order a shown panel to the front. These are calls of the builder, for the owner to check.
- 2026-12-11: Owner check on the Edge. The panel covered Mission Control on the Edge, and a lock
  covered an app with no way to reach it. The unlocked set drops `.stationary` and adds
  `.transient`, so Mission Control works on the Edge while unlocked. The level stays. The locked
  state does not change. The menu item gets a tooltip, and the README tells how to add a desktop and
  how to reach a covered app.
- 2026-12-11: The hardware check passed. The signal for the touch rule is `occlusionState`.
