# Display and touch controls

[← Ledge](../README.md) · [The menu bar item](#the-menu-bar-item) · [Dashboard On/Off](#dashboard-onoff) · [Idle mode](#idle-mode) · [Touch](#touch) · [Unlock the Edge](#unlock-the-edge) · [Start at login](#start-at-login)

## The menu bar item

The menu bar item shows a grid symbol. It shows a warning symbol instead when the layout file has an error, or when the Edge has no touch device. The menu has these items:

- The layout error, if there is one.
- **Socket not available**, if the socket didn't start. `ledgectl` then can't connect.
- **Edge touch not connected: connect the USB-C cable again**, if the panel is on the Edge but the Edge has had no touch device for 5 s. See [Touch](#touch).
- **Grant Input Monitoring Permission…** opens the Input Monitoring settings. It only shows when the app doesn't have the permission,
  and never in private mode. See [Touch](#touch).
- **Grant Calendar Access…** asks for the Calendar permission if you haven't decided yet. If you denied it, the item opens the Calendars settings.
  It only shows when the app doesn't have full access and the layout has a `core.calendar` widget.
- **Grant Accessibility Permission…** opens the Accessibility settings. The item stays hidden if Ledge has permission. Otherwise it appears for a `keystroke` action or when **Touch Other Apps** is on.
- **Dashboard** shows or hides the dashboard. A switch on the right of the row shows that it's on. See [Dashboard On/Off](#dashboard-onoff). The item sits above **Reload Layout**, with a separator below it.
- **Reload Layout** loads the layout file again.
- **Open Layout File** opens `layout.json` in its default app. This command stays available after you remove the button from the dashboard.
- **Reveal Config Folder** shows the file in the Finder.
- **Page** chooses the page.
- **Open Web Tile** moves the page of a `core.web` tile with `keepData` into a window. It only shows when the layout has such a tile. See [Open a web tile in a window](web.md#open-a-web-tile-in-a-window).
- **Unused Web Data** shows how many WebKit stores of old web tiles are on disk, and removes them. See [Remove unused web data](web.md#remove-unused-web-data).
- **Display** chooses the display for the panel. **Automatic** chooses a display named `XENEON EDGE`, or else a 2560×720 display. The main display isn't available.
- **Unlock Edge** keeps the panel on only one Space of the Edge. See [Unlock the Edge](#unlock-the-edge).
- **Experimental: Touch Other Apps** sends taps and scrolls on the Edge to the app under your finger. It's off by default. See [Touch in other apps](#touch-in-other-apps).
- **Show Simulator** shows or hides the simulator window.
- **Start at Login** starts the app when you log in. See [Start at login](#start-at-login).
- The version line, for example **Ledge 0.2.0**, sits just above **Quit Ledge**. You can't choose it; it's there so that you can name the version in a bug report. A build from source adds a mark, as in **Ledge 0.2.0 (source build)**, and a binary that isn't in an app bundle shows **Ledge (unknown version)**. `ledgectl version` prints the same line.
- **Quit Ledge** stops the app.

## Dashboard On/Off

Use this to turn the dashboard off for a while, so that the Edge shows a normal desktop. Flip the **Dashboard** switch in the menu bar item; the switch shows that the dashboard is on. A click on the title also flips the switch, and the menu stays open after the click. The app saves the setting, which is on by default. In [private mode](setup.md#run-an-isolated-instance), the item doesn't apply.

When you turn the dashboard off, the app does these steps in this order:

1. It ends typing mode in a web tile.
2. It closes every **Open Web Tile** window, and each page goes back to its tile.
3. It hides the panel.

While the dashboard is off:

- The web tiles stay loaded, and music in a web tile keeps playing.
- The socket, the state, the services, the timers and the timer notifications run as before.
- A display change doesn't show the panel.
- The app keeps the touch device, so a touch never moves the cursor on the main display.
- A touch does nothing. With **Touch Other Apps** on, it goes to the app under your finger. See [Touch in other apps](#touch-in-other-apps).
- Any momentum in progress stops.

When you turn the dashboard on, the panel shows on the Edge. With **Unlock Edge** on, it shows on the Space that the Edge shows now. If no Edge is connected, the panel shows when the Edge comes back. The setting survives a restart. The log category `display` shows `dashboard on=<true|false>`.

## Idle mode

Ledge goes idle when nobody can see the dashboard. That happens when the displays sleep, for example on a Mac mini that runs as a server, or when no Edge is connected and the simulator window is closed. A sleeping Edge still counts as connected, so sleep alone is enough. There's no setting.

| State | When | What happens |
| --- | --- | --- |
| Paused | As soon as Ledge goes idle | The tiles stop drawing. The session inbox, GitHub, weather and calendar stop updating. Web pages stay loaded, so media in them keeps playing. |
| Unloaded | After 10 minutes idle | The web pages close too, which frees their memory. Playback stops. |

Everything comes back when a display wakes or you connect the Edge. The updates run at once, the system graph starts empty, and an unloaded web tile loads its `url` again. If macOS doesn't report the wake, Ledge notices within about 30 seconds.

These keep running while Ledge is idle:

- the socket and `ledgectl`
- the Claude hooks
- timers and their notifications
- the volume and brightness controls
- touch handling, but the Edge can disconnect its touch device while it sleeps. A tap then can't wake the displays, so use the keyboard or mouse.

Scripts that read `weather.` topics get the last values from before the idle time.

An open **Open Web Tile** window keeps all web pages loaded, so a login in progress isn't lost. While the pages are unloaded, you can't pick a tile in the **Open Web Tile** menu.

**Dashboard Off** doesn't make Ledge idle.

## Touch

The Edge sends touch input to the app, and the app handles it on the panel. Five gestures work:

- A tap is a short touch. It runs the widget under your finger, like a mouse click.
- A hold means keeping your finger still for 0.5 s.
  - A button with a `holdAction` runs that action at 0.5 s and pulses. The release then does nothing.
  - A button without a `holdAction` does nothing after 0.5 s, and nothing at the release either.
  - A [2×2 timer](widgets.md#timer) opens its duration menu. A larger timer resets. The release has no effect.
  - Any other widget acts at the release, as it does for a tap.
- A swipe is a horizontal drag anywhere on the page, and it changes the page. This also works on a web widget,
  except on a web widget with `sideScroll` set to `true`, where a horizontal drag scrolls the page sideways.
  See [Scroll sideways in a web tile](web.md#scroll-sideways-in-a-web-tile).
  Moving your finger to the left shows the next page, and moving it to the right shows the previous page.
  A swipe is at least 120 points long, and it never fires a button or a link.
- A scroll is a vertical drag, and it scrolls the content under your finger. Today only the web widget scrolls.
  - A fast flick keeps going after your finger leaves the screen, and slows down. This is momentum.
  - Scrolling past the top or the bottom stretches the page, which then springs back, as with a trackpad.
  - On a page that scrolls an inner part, as YouTube Music does, that part scrolls.
  - A slow drag that stops before you lift your finger doesn't keep going.
  - A new touch stops momentum at once. That touch doesn't open a link and doesn't count as a tap.
  - A swipe to another page stops the momentum, and the page changes.
  - A page change, a lock or a screen sleep also stops momentum.
- A slider drag starts on a [slider](widgets.md#slider) and moves its value. It never changes the page.
  A drag that starts beside a slider and then crosses it changes the page and leaves the slider alone.

A touch doesn't move the cursor, doesn't change the frontmost app, and doesn't activate the app. The one exception is a tap that starts typing mode in a web tile; see [Type in a web tile](web.md#type-in-a-web-tile). The experimental **Touch Other Apps** item can also send a touch to another app; see [Touch in other apps](#touch-in-other-apps).

The app drops every touch in these states:

- The screen is locked, the screen saver is showing, or another user session is active.
- The displays are asleep. The first touch only wakes them.
- **Unlock Edge** is on, and the Edge shows a Space without the panel.
- The **Dashboard** switch is off.

With **Touch Other Apps** on, a touch in the last two states goes to the app under your finger instead. See [Touch in other apps](#touch-in-other-apps). The app still drops touches in the first two states.

The app opens the touch device at start and holds on to it, so that macOS doesn't map touch to the main display. That needs the Input Monitoring permission. Without it, macOS maps touch on the Edge to the main display, and a touch moves the cursor there. See [Signature and permissions](setup.md#signature-and-permissions).

The touch device of the Edge is a USB device, so a video-only link, such as DisplayPort or HDMI alone, gives no touch. The `touch` log category shows the state of the device:

- `device match` means the app found the touch device.
- `no touch device` means macOS sees no touch device for the Edge, at start or after it was removed.
  Connect a USB-C cable that carries data from the Edge to the Mac, and the app finds the device without a restart.

When the panel is on the Edge and the touch device has been missing for 5 s, the [menu bar item](#the-menu-bar-item) shows a warning. The 5 s give the USB device time to come up after the display when you plug the Edge in. The warning goes away once the app finds the device. There's no warning before the app has the Input Monitoring permission, or when the Edge isn't connected.

In [private mode](setup.md#run-an-isolated-instance) (`LEDGE_HOME`), the app never opens the touch device.

### Mouse and trackpad

A horizontal mouse drag changes the page, just like a swipe. The direction, the minimum length and the rules for buttons, web widgets and sliders are the same as for a swipe. Pressing for 0.5 s or more before you drag doesn't change the page.

A horizontal scroll with a thumb wheel or a trackpad changes one page per gesture. A scroll that moves the content to the left shows the next page. A vertical scroll still scrolls a web widget.

On a web widget with `sideScroll` set to `true`, a mouse drag goes to the page, as in a browser, and a horizontal scroll scrolls the page sideways. Neither changes the page. See [Scroll sideways in a web tile](web.md#scroll-sideways-in-a-web-tile).

### Page indicator

When the page changes, a small pill shows at the bottom center of the dashboard. It has one dot per page, with the dot of the current page filled, and the name of the page. A layout with more than 10 pages shows text such as `3 / 12` instead of dots. The pill shows for 1.5 s and then fades out, and another page change starts the 1.5 s again.

Every source of a page change shows the pill: touch, mouse, scroll, `ledgectl page`, the `page` action and the menu. The pill doesn't show for a layout with only one page, or when the app starts. It takes no touch and no focus, so a tap under the pill goes to the tile below it.

### Page slide

Page changes slide: the old page moves out as the new page comes in. The slide takes 0.3 s and uses a spring with no bounce, and the two pages stay edge to edge. Every source of a page change slides: touch, mouse, scroll, `ledgectl page`, the `page` action and the menu.

The next page comes in from the right, also when you go from the last page to the first. The previous page comes in from the left, also when you go from the first page to the last. For a change by page name or index, the page order sets the direction. The page pill stays above the pages and doesn't move.

During a slide, the new page takes taps and swipes right away, and the old page takes no input. A second page change during a slide goes in the direction of the new change. A layout reload doesn't slide, and with **Reduce motion** on in macOS, no page change slides. The slide adds no config field, and nothing new leaves the Mac.

## Unlock the Edge

Use this to show a normal app on the Edge for a short while, for example a video call. The app saves the setting, which is off by default.

1. Make sure that **System Settings > Desktop & Dock > Displays have separate Spaces** is on. It's on by default.
   Without it, switching Spaces changes all displays.
   Unlock needs at least two desktops on the Edge. To add one, quit the dashboard or unlock it.
   Then move the pointer to the Edge, open Mission Control, and click **+**.
2. Choose **Unlock Edge** in the menu bar item. The panel stays on the Space that the Edge shows now.
3. Move the pointer to the Edge, and press Ctrl-→ or swipe on the trackpad. The Edge shows a normal desktop.
4. Open the app on that desktop.
5. To go back, move the pointer to the Edge and press Ctrl-←.
6. To put the panel back on all Spaces, choose **Unlock Edge** again.

While the Edge is unlocked, Mission Control works on it and shows the desktops of the Edge and their windows, so you can drag a window to another desktop or display there. While it's locked, the panel covers Mission Control on the Edge.

Locking covers every app on the Edge. To get back to an app, do one of these:

- Switch the Edge to the desktop that you use for the panel, not the desktop of the app.
  The panel covers both, so use Ctrl-← or Ctrl-→ with the pointer on the Edge.
  Then choose **Unlock Edge**, and switch to the desktop of the app.
- Choose **Unlock Edge**, open Mission Control, and move the window of the app.

On a Space without the panel, a touch on the Edge does nothing. The app still holds the touch device, so a touch doesn't move the cursor. The dashboard never takes focus, even when it's unlocked.

If the panel ends up on the wrong Space after a display change, switch the Edge to the Space you want for the panel. Then choose **Unlock Edge** twice, and the panel moves to the Space that the Edge shows now.

### Touch in other apps

This feature is experimental. Choose **Experimental: Touch Other Apps** in the menu bar item, and a check mark shows that it's on. The app saves the setting, which is off by default.

- It only acts while **Unlock Edge** is on and the Edge shows a Space without the panel, or while the dashboard is off.
- It needs the Accessibility permission. Without it, the app drops every touch, and the item **Grant Accessibility Permission…** shows.
  See [Signature and permissions](setup.md#signature-and-permissions).
- A tap clicks in the window under your finger, and a vertical drag scrolls that window, with momentum.
- A drag that isn't a scroll, a hold, a horizontal swipe, menus and hover don't work.
- Each tap brings the app of that window to the front. The dashboard itself never becomes active.
- The cursor doesn't move.
- The app drops a touch on the desktop, on a menu, on a pop-up, on the menu bar and on a window of the dashboard.
- Use `/usr/bin/log` with the category `touch` to see each dropped touch.

## Start at login

Choose **Start at Login** in the menu bar item, and a check mark shows that it's on. Choose it again to turn it off. The app reads the setting every time you open the menu.

- macOS registers the path of the app, so put the app somewhere stable first, such as `/Applications`.
  If you turn it on for `build/Ledge.app`, macOS starts that build, and `make app` replaces it.
- If macOS needs your approval, the item shows **Start at Login (Approve in System Settings)**.
  Open **System Settings > General > Login Items** and turn on **Ledge**.
- If macOS refuses the change, the item isn't available until the app starts again, and the cause goes to the log.
