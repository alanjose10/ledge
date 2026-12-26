# Manual panel checklist

[← Ledge](../README.md) · [Pull requests, sessions and usage](#pull-requests-sessions-and-usage) · [Panel and pages](#panel-and-pages) · [Weather, calendar and timers](#weather-calendar-and-timers) · [Touch and pointer input](#touch-and-pointer-input) · [Web tiles and windows](#web-tiles-and-windows) · [Keyboard input](#keyboard-input) · [Unlock Edge](#unlock-edge) · [Momentum](#momentum) · [Sliders](#sliders) · [VoiceOver](#voiceover) · [Dashboard switch](#dashboard-switch) · [Touch in other apps](#touch-in-other-apps)

Choose a second display in the **Display** menu. Run these checks on the Edge. Automated tests do not cover these panel behaviors.

## Pull requests, sessions and usage

- [ ] Compare both GitHub tabs with the active account. Swipe through the PRs, then tap a row and check the browser URL.
- [ ] Check a real Codex permission prompt, then confirm the row clears after the tool result.
- [ ] Tap All and swipe vertically. Check that the dashboard page stays put. Tap a tmux row and verify the selected pane.
- [ ] Tap an inbox request on the Edge. Check that the correct T3 thread opens and the row disappears after an answer.
- [ ] With Claude hooks active, trigger a permission request in a local Claude Code session. Check the inbox and pet. Tap the pet to activate the terminal.
- [ ] Compare the 12×7 usage tile with the Claude and Codex limits. Check that the tick and reset times advance.

## Panel and pages

- [ ] On a new profile, check for one **Open Layout File** button at the center of the grid. Ledge must not request Chrome access.
- [ ] Tap the button. Check that the default app for JSON opens the same file as the menu command.
- [ ] Set `"widgets": []` and save. Check that the page stays empty after a restart. Open the file from the menu bar.
- [ ] On a custom page, check the system graph, the volume slider and the 2×2 timer. Tap a Music shortcut and check the volume control.
- [ ] The panel shows on all Spaces.
- [ ] The panel doesn't show in Mission Control.
- [ ] The app doesn't show in Cmd-Tab.
- [ ] Open the menu bar item. The line just above **Quit Ledge** shows the version in gray: `Ledge 0.2.0 (source build)` for a `make app` build, or `Ledge` and the tag version for a release. A click on it does nothing, and `ledgectl version` prints the same line.
- [ ] Look at `Ledge.app` in Finder and at **Ledge** in **System Settings > Privacy & Security > Input Monitoring**. Both show the pet on a ledge, not the generic app icon. A timer notification shows the same icon.
- [ ] The panel stays when a full-screen app is on another display.
- [ ] The panel comes back after sleep and wake.
- [ ] The panel comes back after you unplug the display and plug it in again.
- [ ] Unplug the Edge, wait 1 minute and plug it in again. All tiles come back and update.
- [ ] Let the displays sleep and wake them after 1 minute. All tiles come back, and the web page didn't reload.
- [ ] Wake them after 11 minutes of sleep. The web page loads again and is still signed in.
- [ ] While the displays sleep, a timer that ends still shows its notification, and a Claude hook still updates its session.
- [ ] With **Unlock Edge** on, let the displays sleep and wake them. The panel is on the same Space.
- [ ] The panel covers the menu bar on the target display.
- [ ] Each grid cell on the Edge is a square.
- [ ] After a page change and back, the system graph still shows the last minute; its line does not start again.
- [ ] The active app keeps focus after a button tap.
- [ ] A page change shows the page pill for about 1.5 s, and a tap under the pill reaches the tile below it.
- [ ] Every source slides in the right direction: touch, mouse, wheel, trackpad, `ledgectl page`, an action and the menu.
- [ ] The last page slides to the first page, and the first page slides to the last page.
- [ ] Music in a web tile doesn't stop during a slide.
- [ ] Do three fast swipes. The motion is smooth and ends on the right page. With two pages, the second swipe moves in the swipe direction.
- [ ] The page pill stays above the pages and doesn't move during a slide.
- [ ] No tile shows outside the canvas during a slide.
- [ ] A web tile doesn't show outside the canvas during a slide.
- [ ] A tap or a scroll on a web tile of the old page during a slide does nothing.
- [ ] A web tile on the new page isn't blank at the start of a slide.
- [ ] The text of a tile moves together with its background during a slide.
- [ ] With **Reduce motion** on in macOS, the page changes at once.

## Weather, calendar and timers

- [ ] The weather tile shows the right content at 2×2, 4×2 and 4×4, and shows °F with `"units": "fahrenheit"`.
- [ ] After 20 minutes with no network, the weather tile shows `Updated HH:MM`. After a wake, it refreshes at once.
- [ ] A new event in Calendar shows up within a few seconds. An event in progress has the highlight, and the highlight goes away when it ends. An all-day event shows at the top of its date.
- [ ] Check that the date column skips empty days and that an event tomorrow moves to Today at midnight.
- [ ] Check that a 4×4 calendar tile shows seven timed events and the all-day line. Check that the times are easy to read.
- [ ] With `calendars` set to one calendar, the events of other calendars go away.
- [ ] Remove the Calendar access. The tile shows `No calendar access`, and the menu item shows.
- [ ] `ledgectl state get calendar.today` fails, and `state.json` has no calendar data.
- [ ] Check all four world clock names, dates, times and symbols at 4×3. At 6×5, check the period names and UTC offsets too.
- [ ] Return to the clock after a page change and after sleep. Compare each time with the same location in the Clock app. Check that all rows advance together.
- [ ] Hold a 2×2 timer for half a second. The menu stays on the panel and the front app keeps keyboard focus.
- [ ] Select 2 minutes. The tile shows 2:00 until you tap it. Tap to start, pause and resume.
- [ ] Open the menu again. Tap outside it on another tile. The menu closes, the timer continues and the other tile does nothing.
- [ ] Select Reset to restore the duration in the layout. On a larger timer, a hold resets it directly.
- [ ] After a page change or an app restart, the timer shows the right time.
- [ ] When the timer ends, the tile pulses and one notification with a sound shows. Without the permission, only the tile pulses.
- [ ] Start a 2-minute timer, put another app in front, and don't touch the dashboard. The notification comes 2 s or less after the end.

## Touch and pointer input

Grant Input Monitoring permission.

- [ ] A tap on each widget type operates it, and the cursor doesn't move.
- [ ] Disconnect the USB-C data link of the Edge, but keep the video. After 5 s, the menu bar item shows a warning symbol, and the menu shows **Edge touch not connected**. Connect the link again: both go away, and touch works without a restart.
- [ ] Unplug the Edge, both video and USB. No warning shows. Plug it in again, and no warning flashes.
- [ ] A hold on a button with a `holdAction` runs that action, and the release does nothing.
- [ ] A hold on a button without a `holdAction` does nothing.
- [ ] A swipe changes the page in both directions.
- [ ] A swipe that starts on a button changes the page and doesn't fire the button.
- [ ] A swipe that starts on a web widget changes the page.
- [ ] A swipe changes only one page, even when the finger moves a long way.
- [ ] A mouse drag on a button changes the page, and the button doesn't fire.
- [ ] A mouse drag on a web widget changes the page, and no text gets selected.
- [ ] A mouse drag on a slider moves the slider, and the page doesn't change.
- [ ] One move of the thumb wheel of the mouse on the Edge changes one page. A two-finger trackpad swipe changes one page.
- [ ] In the simulator window, a mouse drag, the wheel and a trackpad swipe change the page the same way as on the Edge.
- [ ] A vertical wheel scroll or trackpad scroll still scrolls a web widget.
- [ ] Press a button with a hold action for 0.5 s, then drag. The hold action runs, and the page doesn't change.

## Web tiles and windows

- [ ] A vertical drag scrolls the web widget, and the 120 s return to `url` counts the touch as input.
- [ ] A web tile shows no scroll bars, also with a mouse connected; scrolling still works.
- [ ] On a `sideScroll` tile on `https://www.youtube.com`, a horizontal touch drag scrolls a row sideways in the direction of the finger, a flick keeps going with momentum, and the page doesn't change.
- [ ] On a `sideScroll` tile, a vertical touch drag still scrolls up and down, and a tap still opens a link.
- [ ] On a `sideScroll` tile, a mouse drag goes to the page, and the page doesn't change.
- [ ] On a `sideScroll` tile, the thumb wheel of the MX Master scrolls a row sideways, and the page doesn't change.
- [ ] On a `sideScroll` tile, a two-finger trackpad swipe scrolls a row sideways with momentum, and the page doesn't change.
- [ ] A swipe, a mouse drag, a thumb wheel scroll and a trackpad swipe outside a `sideScroll` tile still change the page, also when they move over the tile.
- [ ] A horizontal touch drag that starts on a `sideScroll` tile and ends outside it doesn't change the page.
- [ ] On a `core.web` tile with `keepData` on `https://music.youtube.com`, answer the consent page and restart the app. The consent page doesn't show again.
- [ ] **Open Web Tile** only shows when the layout has a `core.web` tile with `keepData`, and it lists each such tile.
- [ ] Sign in on two `keepData` tiles, then change the `id` of one of them. **Unused Web Data** shows `1 old tile store`. Click **Remove Unused Web Data**: the submenu then shows `No unused web data`, the other tile is still signed in, and the front app keeps the keyboard.
- [ ] Play music in a `https://music.youtube.com` tile with `autoplay`. Open the tile in a window, and the music continues. Close the window, and the music continues.
- [ ] Open the tile in a window. The tile shows **In a window · tap to bring back**.
- [ ] Tap **In a window · tap to bring back** on the Edge. The window closes, the same page shows in the tile at its zoom, and the music continues. The keys go back to the front app. The log shows "A web tile window closed", and with `--debug` it also shows "A tap on the placeholder".
- [ ] Cover the window with other app windows, then choose **Open Web Tile** for the tile again. The window comes to the front, and you can type in it.
- [ ] Click the window with the mouse. It comes to the front and takes the keys, and the menu bar stays with the other app.
- [ ] In the window, Command-V pastes, and Command-W closes the window.
- [ ] Open a Google sign-in pop-up from the window. You can type in the pop-up.
- [ ] In the window, type in the search field of the page. The search runs.
- [ ] In an "Open Web Tile" window, open the YouTube Music search and press Esc. The search closes, and the window stays open. Do the same in a pop-up.
- [ ] Sign in to Google in the window of a `https://music.youtube.com` tile. Write down the result: Google either accepts the sign-in or shows "This browser or app may not be secure". If a pop-up opens, it closes itself after the sign-in.
- [ ] Close the window. The tile shows the same page, signed in, at the tile zoom, and the page doesn't reload.
- [ ] Type an address without a scheme in the address field, and press Return. The page loads with `https://`.
- [ ] Choose **Clear Site Data**, and confirm. The page reloads, signed out. Restart the app, and it's still signed out.
- [ ] Restart the app. The tile is still signed in.
- [ ] After the window closes, a `keystroke` button sends its keys to the app in front, not to the dashboard.
- [ ] Open the tile in a window, and type in its search field. Then tap a `keystroke` button with Command-V. The keys go to the app in front, and the page gets no paste.
- [ ] After that, type on the keyboard. No key reaches the window. Click the window, and you can type in it again.
- [ ] Do the two checks above with a Google sign-in pop-up as the key window.
- [ ] With the window as the key window, tap a `keystroke` button. The log shows no "Keystroke refused" line.
- [ ] While the window shows, a tap on the panel doesn't make the panel the key window.
- [ ] While the window shows, remove the tile from `layout.json`. The window closes.
- [ ] A `core.web` tile with `autoplay` plays music. Swipe to the next page, and the music continues. Swipe back, and the page shows as before, with no reload.
- [ ] On the next page, a tap where the hidden web tile would be operates the tile that shows, not the web page.

## Keyboard input

Use a `core.web` tile with `https://music.youtube.com` and `keyboard: true`.

- [ ] Tap the search field. The tile shows the blue border and the keyboard symbol. Type a song name and press Return. The search runs, and the border goes away.
- [ ] Tap the search field and press Esc. Typing mode ends, and the app that was in front gets the keys again.
- [ ] Note whether the Return key and the Esc key reach the page before typing mode ends, also when the page keeps the field focused.
- [ ] In typing mode, tap a `keystroke` button. Typing mode ends, and the keys go to the app that was in front, not to the dashboard.
- [ ] Outside typing mode, a `keystroke` button sends its keys to the frontmost app, as before.
- [ ] Load a page that focuses a text field on its own, for example with `autofocus`. No border shows, and the keys stay with the app in front.
- [ ] On a tile with no `keyboard` field, a tap on its search field shows no border, and the keys stay with the app in front.
- [ ] In typing mode, click a window on the main display. Typing mode ends.
- [ ] In typing mode, swipe to the next page. Typing mode ends.
- [ ] In typing mode, lock the screen. After you unlock it, typing mode is off.
- [ ] In typing mode, wait 60 s without pressing a key. Typing mode ends.
- [ ] In typing mode, quit the app that was in front. When typing mode ends, no dashboard window keeps the keyboard.
- [ ] After typing mode ends, type in the front app. No key reaches the tile.
- [ ] Do the check above for each way typing mode ends: Esc, Return, a tap outside, a `keystroke` button and 60 s idle.
- [ ] Stream the log with `--debug`, and look at the lines "Typing mode start" and "Typing mode end". They show `appActive`, `windowKey` and the front app.
  The front app shows as `<private>` when the log hides private data.
- [ ] End typing mode, then tap a song row of the tile. No border shows.
- [ ] In typing mode, tap the search field of a second web tile with `keyboard: true`. When typing mode ends, the first noted app gets the keys again.
- [ ] End typing mode with Esc, and then with a `keystroke` button. The Edge screen doesn't flash black.
- [ ] A touch at each of the four corners lands within a few points of the corner.
- [ ] Touch works again after you unplug the Edge and plug it in again.
- [ ] Touch works again after sleep and wake.
- [ ] With the screen locked, a touch on a button runs nothing.
- [ ] With the screen saver on, a touch runs nothing.
- [ ] With the displays asleep, a touch wakes them and runs nothing.
- [ ] The frontmost app and the key window stay the same after every gesture.
- [ ] With the permission removed, the menu item shows, and touch moves the cursor as before.

## Unlock Edge

Enable **Displays have separate Spaces** and use two Spaces on the Edge.

- [ ] With **Unlock Edge** off, the panel shows on every Space of the Edge.
- [ ] Turn **Unlock Edge** on. The panel stays on the current Space of the Edge.
- [ ] With the pointer on the Edge, Ctrl-→ shows a normal desktop on the Edge, and the main display doesn't change.
- [ ] An app window on that desktop works with the mouse and the keyboard.
- [ ] On that desktop, a touch on the Edge does nothing, and the log shows `drop`.
- [ ] Ctrl-← shows the dashboard again, and a tap on a button works.
- [ ] A keystroke button still sends its keys to the frontmost app.
- [ ] With **Unlock Edge** on and the pointer on the Edge, Mission Control shows the desktops of the Edge and their windows.
  The panel doesn't cover it. Drag an app window to another desktop.
- [ ] With **Unlock Edge** off, the panel doesn't show as a window in Mission Control.
- [ ] With one desktop on the Edge, unlock, open Mission Control on the Edge, and click **+**. A second desktop shows.
- [ ] Put an app on the second desktop, and turn **Unlock Edge** off. The panel covers the app.
  Then switch the Edge to the other desktop, unlock, and switch to the desktop of the app. The app shows.
- [ ] Repeat the step above, but unlock and move the app window in Mission Control instead.
- [ ] Turn **Unlock Edge** off while the Edge shows the normal desktop. The panel shows at once.
- [ ] Start the app with **Unlock Edge** on. The panel shows on the current Space of the Edge.
- [ ] While unlocked, on the normal desktop, sleep and wake, then unplug the Edge and plug it in again. The Edge doesn't jump to the Space of the panel.
- [ ] While unlocked, after an unplug and replug, or a wake that disconnects the Edge, note whether the panel goes onto the Space of the app.
  It can, because the panel orders in on whatever Space the Edge shows at that time. If it does, use the recovery steps above.
- [ ] While unlocked, choose another display in the **Display** menu. The panel shows on the current Space of that display.

## Momentum

- [ ] A flick in a long web page keeps going after the lift and slows down, and the web view follows the momentum events.
  Check a local page and the YouTube Music tile.
- [ ] A slow drag that stops before the lift doesn't keep going.
- [ ] A touch during a fling stops it at once, and doesn't open the link under the finger. The log shows `momentum stop`.
- [ ] In a long local page, flick to the bottom and to the top. Let the fling end on its own, and also stop it with a touch.
  Each time, the page springs back to the last row or the first row, and no dark gap stays.
- [ ] In the YouTube Music tile, a finger drag and a flick scroll the page, and the page springs back at each end.
- [ ] A swipe to the next page during a fling stops the fling, and the page changes.
- [ ] Lock the screen during a fling. After you unlock it, the page doesn't move.
- [ ] Start a fling, then put the displays to sleep with `pmset displaysleepnow`. After the wake, the page doesn't move.
- [ ] Change the page with `ledgectl` during a fling. The fling ends, and a touch that is still down gives no tap on the new page.
- [ ] A fling runs smoothly at the refresh rate of the Edge, and keeps going while a menu of the menu bar item is open.
- [ ] A fling doesn't make a dashboard window key or main, and a `keystroke` button still sends its keys to the front app.
- [ ] The log shows `fling` at the info level, without the speed. The speed only shows with `--debug`.

## Sliders

- [ ] Drag the volume slider. The volume follows the finger, the macOS volume shows the same value, and the value at the lift stays.
- [ ] Tap the volume pill away from the speaker. Tap the handle where it crosses the speaker. Neither the level nor the mute state changes.
- [ ] Set the volume to 5 %. Drag up from the bottom of the vertical pill, and right from the left of the horizontal pill.
  The fill follows the finger, and the volume changes. A tap on the speaker icon still mutes.
- [ ] Hold a finger still on a slider for 1 s, then lift. The value doesn't change. Do this on a vertical pill and on a horizontal pill.
- [ ] Hold the speaker icon for 1 s, then lift. Neither the mute nor the value changes.
- [ ] Hold a finger still on a slider, and change the page with `ledgectl`. The value of the slider doesn't change.
- [ ] Tap the speaker icon, and the volume mutes. Tap again to unmute. The icon shows `speaker.slash` while muted.
- [ ] Press a volume key. The slider shows the new value within 1 s.
- [ ] Change the output to headphones. The slider shows the volume of the headphones.
- [ ] Choose an output with no volume control, for example a display over HDMI. The tile shows `No volume control`.
- [ ] Check a device with no main volume, only channels 1 and 2. The slider sets both channels.
- [ ] Drag the Edge brightness slider from 100 % to 10 % and back. The Edge follows with no visible lag, and the value at the lift stays.
  The pill doesn't jump back to the old value after the lift.
- [ ] Change the brightness with the buttons of the Edge, then change the page and come back. The slider shows the new value.
- [ ] After sleep and wake, and after you unplug and replug the Edge, the brightness slider shows the right value.
- [ ] Change the resolution of another display. The brightness slider keeps its value and never shows `Edge does not answer`, and the log shows no new "The Edge display service is found." line.
- [ ] Unplug the Edge and plug it in again as fast as you can. The log shows "The Edge display service is found." again, and a drag on the brightness slider still changes the Edge.
- [ ] Put the displays to sleep with `pmset displaysleepnow`, wake them, and drag the brightness slider. The Edge follows.
- [ ] With the Edge disconnected, the brightness slider shows `Edge does not answer`.
- [ ] The log shows "The Edge display service is found." at start with the Edge connected.
- [ ] The brightness of other monitors doesn't change during any brightness check.
- [ ] A horizontal drag that starts on a slider doesn't change the page, for both a vertical and a horizontal slider.
- [ ] A drag that starts beside a slider and then crosses it changes the page and leaves the slider alone.
- [ ] On each 1×3 pill, check that the percentage stays clear of the handle. Tap the speaker to mute and unmute.
- [ ] On a vertical pill, a drag up raises the value. On a horizontal pill, a drag right raises it.
- [ ] A button with a `level` action sets the value. Check both `set` and `toggle-mute`.
- [ ] With the mouse, a drag on a slider works, and a click on the pill does nothing.
- [ ] Drag from 0% to 100% on both axes. Check that the handle grows and stays visible at each end. Check the icon and percentage on both the fill and the track. The percentage must stay clear of the handle.
- [ ] VoiceOver reads the `label` and percentage. It also announces when the volume is muted.
- [ ] No dashboard window becomes key or main during a slider drag, and a `keystroke` button still sends its keys to the front app.

## VoiceOver

Turn VoiceOver on with ⌘F5, and move the VoiceOver cursor onto the dashboard. One way is to let the VoiceOver cursor follow the mouse pointer. VO-Space runs the default action, and VO-⌘-Space opens the actions menu.

- [ ] VoiceOver reads a button with a `label` as that label and "button", as one element. With a badge, it reads the badge as the value.
- [ ] VoiceOver reads a button with no `label` by its action: "Open" and the app name for `open-app`, "Open" and the host for a web address, and the full key names for a `keystroke`, such as "Press Shift-Command-4". It reads a `shell` button as "Run shell command" and never reads the command.
- [ ] The default action on a button runs its `action`, the same as a tap. A `keystroke` button sends its keys to the front app.
- [ ] A button with a `holdAction` shows it in the actions menu, named by what it does, and the choice runs it. A button without a `holdAction` shows no extra action.
- [ ] VoiceOver reads a timer as its label, its state and the time left, such as "Focus, Ready, 25 minutes" and "Focus, Running, 4 minutes 30 seconds left", and as a button. Check a 2×2 timer and a larger one. Each is one element.
- [ ] The time that VoiceOver reads matches the time on the tile. While the timer runs, VoiceOver doesn't speak every second by itself.
- [ ] The default action on a timer starts, pauses, resumes and resets it, the same as a tap. The hint says what the next tap does.
- [ ] The actions menu of a 2×2 timer has **Choose duration or reset**, which opens the timer menu. In that menu, VoiceOver reads each duration, the selected one, **Reset** and "Close timer menu", and it can't reach the tiles behind the menu.
- [ ] The actions menu of a larger timer has **Reset**, which resets the timer at once.
- [ ] No dashboard window becomes key or main during these checks. The Tab key never moves the focus onto a tile, and typed keys still go to the front app.

## Dashboard switch

- [ ] The menu item sits above **Reload Layout**. The switch shows its color as soon as the menu opens. The title lines up with the other titles, and a click on the title toggles the switch. VoiceOver reads "Dashboard" with its state and can toggle it. The switch shows that the dashboard is on, and the state survives a quit and a start.
- [ ] Turn the dashboard off. The Edge shows a normal desktop, no dashboard window becomes key or main, and the front app stays active.
- [ ] With the dashboard off, a touch does nothing, and the log shows `drop`. A touch never clicks on the main display.
- [ ] Turn the dashboard off in typing mode of a web tile. Typing mode ends, and the keys go back to the front app.
- [ ] Open a web tile in a window, then turn the dashboard off. The window closes. After **On**, the page shows in its tile.
- [ ] Play music in a web tile, then turn the dashboard off. The music keeps playing. If it stops, note it. The fallback is to keep the panel in, with alpha 0.
- [ ] Start a 1-minute timer, then turn the dashboard off. The notification shows at the end.
- [ ] With the dashboard off, publish a topic with `ledgectl`. After **On**, the tile shows the value.
- [ ] Start the app with the dashboard off. The panel never shows, not even for one frame, and the switch is off.
- [ ] With the dashboard off, unplug the Edge and plug it in again, change the **Display** choice, and toggle **Unlock Edge**. The panel stays out.
- [ ] Turn the dashboard on. The panel shows on the Edge. With **Unlock Edge** on, it shows on the Space that the Edge shows now.
- [ ] Turn the dashboard on with no Edge connected. Nothing shows, and the panel shows when the Edge comes back.
- [ ] Turn the dashboard off during a fling, and during a slider drag. The page doesn't move after **On**. Note what the slider drag does until the lift.
- [ ] The log shows `dashboard on=<true|false>` in the category `display` at every change and at the start.

## Touch in other apps

Enable **Unlock Edge**. Put an app on another Space of the Edge.

- [ ] With **Experimental: Touch Other Apps** off, a touch there does nothing, and the log shows `drop`.
- [ ] Turn it on. A tap on a button of the app operates it, and the app comes to the front. The cursor doesn't move.
- [ ] Watch the cursor during 20 taps and 10 scrolls. It doesn't move, not even for one frame.
- [ ] Start the app from the Finder or with **Start at Login**, not only with `make run`. The activation works. If it doesn't, check that the Accessibility fallback brings the app to the front.
- [ ] A tap in a text field of TextEdit, Safari and Chrome puts the caret there. When you type, the keys go to that app.
- [ ] A vertical drag scrolls the app under the finger, with momentum. The fling coasts and ends.
- [ ] In a long web page in Safari on the other Space, flick to the bottom and to the top. Each time, the page springs back, and no gap stays.
- [ ] A still touch during a fling in the other app stops it, with no click.
- [ ] A horizontal swipe and a hold do nothing.
- [ ] A touch on an open menu, on a pop-up and on the desktop does nothing.
- [ ] Open an **Open Web Tile** window over an app on another Space. A tap on the window does nothing, and the app behind it gets no touch.
- [ ] After a tap in the other app, no dashboard window is key, and a `keystroke` button on the dashboard sends its keys to that app.
- [ ] Do a fling in the other app, then switch the Edge to the panel and touch. The fling ends, and the dashboard gets no tap from that touch.
- [ ] A tap on the dashboard Space operates the dashboard, and no event reaches the other app.
- [ ] Lock the screen, also during a fling in the other app. The fling ends, and a touch does nothing.
- [ ] Restart the app. The switch is still on.
- [ ] Remove the Accessibility permission. A touch on the other Space does nothing, the app doesn't crash, and **Grant Accessibility Permission…** shows.
- [ ] With the dashboard off and the item on, a tap and a scroll on an app on the Edge operate it, and the cursor doesn't move.
