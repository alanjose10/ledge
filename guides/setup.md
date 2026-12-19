# Installation and development

[← Ledge](../README.md) · [Build and run](#build-and-run) · [Signature and permissions](#signature-and-permissions) · [Run an isolated instance](#run-an-isolated-instance) · [Draw the pages to PNG files](#draw-the-pages-to-png-files)

## Build and run

For new widgets and changes to existing tiles, see the [widget style guide](../WIDGET_STYLE.md).

You need macOS 15 or later and a Swift 6 toolchain.

```sh
make test     # run the unit tests
make app      # build and sign build/Ledge.app
make run      # stop the app, build it, then open it
make stop     # stop the app
make install  # put a link to ledgectl in ~/.local/bin
make clean    # remove the build output
```

`make run` stops a running instance first, because otherwise `open` would only bring the old instance to the front. `make stop` sends `SIGTERM`, and the app then saves its state and removes the socket file, the same as **Quit**.

Only one instance runs per config folder. A second one finds the socket of the first and quits. To run a second instance for a check, see [Run an isolated instance](#run-an-isolated-instance).

The app has no Dock icon. You control it from the menu bar item.

The panel needs a second display, which can be the Edge or any other display. The app never puts the panel on the main display. On a Mac with only one display, the simulator window takes its place and shows the same grid at half size. The simulator is a panel at the normal window level, and a tap in it doesn't activate the app, so the app in front keeps focus just as it does with the real panel.

`make app` signs the app with an ad-hoc signature. To use a different identity, set `CODESIGN_IDENTITY`. See [Signature and permissions](#signature-and-permissions).

## Signature and permissions

A `keystroke` action, the now-playing controls and **Touch Other Apps** need the Accessibility permission. The Calendar tile needs the Calendar permission, and the timer notification needs the Notifications permission. See [Calendar and Notifications](#calendar-and-notifications).

macOS ties the Accessibility permission to the signature of the app. An ad-hoc signature changes with every build, so the app loses the permission after each `make app`. To keep the permission, sign the app with a stable identity.

Create a self-signed code signing certificate once:

1. Open Keychain Access.
2. Choose **Keychain Access > Certificate Assistant > Create a Certificate…**.
3. Type a name, for example `Ledge Signing`.
4. Set **Identity Type** to **Self Signed Root**.
5. Set **Certificate Type** to **Code Signing**.
6. Click **Create**.

Build the app with that identity:

```sh
CODESIGN_IDENTITY="Ledge Signing" make app
```

Then grant the permission:

1. Start the app with `open build/Ledge.app`.
2. Tap a `keystroke` button, or choose **Grant Accessibility Permission…** in the menu bar item.
   **Grant Accessibility Permission…** also shows while **Touch Other Apps** is on.
3. In **System Settings > Privacy & Security > Accessibility**, turn on **Ledge**.
4. If Ledge isn't in the list, click **+** and choose `build/Ledge.app`.

If you build with a different identity, macOS asks for the permission again.

### Input Monitoring

Touch on the Edge needs the Input Monitoring permission. See [Touch](dashboard.md#touch).

- The app asks once, on the first start with the Edge connected.
- To grant it later, choose **Grant Input Monitoring Permission…** in the menu bar item.
  Then turn on **Ledge** in **System Settings > Privacy & Security > Input Monitoring**.
- After you grant it, open the menu bar item, and the app tries again to open the touch device.
- A stable signature keeps the permission across builds. An ad-hoc build loses it, the same as the Accessibility permission.

### Calendar and Notifications

- `core.calendar` needs the Calendar permission with full access to events. The app asks on the first start with a calendar tile in the layout.
  To grant it later, choose **Grant Calendar Access…** in the menu bar item. See [Calendar](widgets.md#calendar).
- The notification at the end of a timer needs the Notifications permission with alerts and sound. The app asks the first time a timer starts.
  There's no menu item for it, so to change it, use **System Settings > Notifications > Ledge**.
  Without the permission, the timer still works and only the tile pulses.
- A stable signature keeps both permissions across builds. An ad-hoc build can lose them.
- In [private mode](#run-an-isolated-instance), the app asks for neither.

## Run an isolated instance

Set `LEDGE_HOME` to an absolute path to run a second instance next to your own, for example for an automated check. The app and `ledgectl` then keep all their files in that folder: `layout.json`, `state.json`, `ledge.sock` and `instance.lock`. If the socket path in that folder is too long for a socket address, the socket goes to `ledge-<hash>.sock` in your user's temporary folder instead. `ledgectl` finds the same path, and two spellings of the same folder give the same path.

These values are errors: an empty value, a relative path, and a path to the default folder, including one with different case, a double slash or a symlink. In those cases `ledgectl` exits with `2` and the app quits at start, and neither of them falls back to the default folder. The app also quits with `2` when the folder is a file or a symlink, or when it can't create the folder.

In this private mode the app:

- creates no panel and no menu bar item, so nothing covers a display;
- shows no simulator window, unless `LEDGE_SIMULATOR=1`;
- never changes the login item, and never reads or writes its saved settings;
- never asks for a permission, keeps the now-playing poll off, and sends no weather request;
- doesn't read the calendar, so a calendar tile shows `No calendar access`, and sends no timer notification (timers still work);
- refuses the `keystroke`, `media`, `shell`, `shortcut`, `open-app` and `open-url` actions with `off in private mode`,
  including inside a `multi`. The socket gets the same error for `media`, and `forbidden` for the other kinds, as always;
- brings no app to the front when you tap a Claude Code session;
- loads no web pages. A web widget shows the text `Web pages are off in private mode.`

The `page` action, the layout store, the state store and the socket server still run. Run `swift build` first; the app binary is `.build/debug/LedgeShell`.

```sh
home=$(mktemp -d)
LEDGE_HOME=$home .build/debug/LedgeShell & pid=$!
sleep 1
LEDGE_HOME=$home .build/debug/ledgectl ping
LEDGE_HOME=$home .build/debug/ledgectl layout problems
kill $pid
```

## Draw the pages to PNG files

To look at a style change without a panel, you can draw each page of a layout into a PNG file. The window never shows on screen. The web widget loads no page, and the tiles show fixed sample state.

```sh
LEDGE_SNAPSHOT_DIR=/tmp/ledge-pages swift test --filter SnapshotTests
```

Create the folder first. The test writes one file per page, named `page-<index>-<name>.png`. Without `LEDGE_SNAPSHOT_LAYOUT`, it draws the default layout; set that variable to the path of a layout file to draw that file instead. Without `LEDGE_SNAPSHOT_DIR`, the test doesn't run.

The [README sample layout](../assets/readme-layout.json) has two pages. Allow one minute per page for the system graph. Run this command from the repository root.

```sh
out=$(mktemp -d)
LEDGE_SNAPSHOT_DIR="$out" LEDGE_SNAPSHOT_LAYOUT=assets/readme-layout.json \
  LEDGE_SNAPSHOT_ATTENTION=full LEDGE_SNAPSHOT_GITHUB=1 LEDGE_SNAPSHOT_WAIT_MS=60000 \
  swift test --filter SnapshotTests.drawPages
open "$out"
```

For the usage tile, set `LEDGE_SNAPSHOT_USAGE` to a JSON file with [sample provider data](usage.md#claude-and-codex-side-by-side). The test uses local app icons and a placeholder for web content. The README image includes a separate signed-out capture of YouTube Music and custom Chrome icons. The sample uses SF Symbols for both Chrome buttons. Both buttons open Chrome with its default profile behavior.
