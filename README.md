# Ledge

[![Test](https://github.com/alanjose10/ledge/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/alanjose10/ledge/actions/workflows/test.yml) [![Latest release](https://img.shields.io/github/v/release/alanjose10/ledge)](https://github.com/alanjose10/ledge/releases/latest) [![License: MIT](https://img.shields.io/github/license/alanjose10/ledge)](LICENSE)

Ledge is a menu bar app for macOS that turns the Corsair Xeneon Edge into a touch dashboard. See your next meeting, check which pull requests need a review or adjust the volume without leaving the active app.

It's made for developers who use Claude Code or Codex. A [session inbox](guides/sessions.md#session-inbox) lists the sessions that need you, and a [usage tile](guides/usage.md#claude-and-codex-side-by-side) can show your Claude and Codex limits. You choose the tiles and arrange them in one JSON file.

![Ledge on the 2560×720 Edge with a session inbox, GitHub reviews, Claude and Codex usage, app shortcuts, compact sliders, a seven-day calendar and YouTube Music](assets/page-main.png)

[Sample layout](assets/readme-layout.json) · [Weather, timers and world clock](assets/page-weather-focus.png) · [More examples](examples/)

## Quick start

You need:

- macOS 15 or later.
- A Corsair Xeneon Edge. Without an Edge, Ledge opens a simulator window that shows the same grid at half size, so you can try it with a mouse.
- An Apple silicon Mac for the Homebrew cask. On an Intel Mac, build from source.

### Install with Homebrew

```sh
brew install --cask alanjose10/ledge/ledge
open -a Ledge
```

Homebrew asks once whether to trust the tap. Answer `y`.

This puts `Ledge.app` in `/Applications` and links `ledgectl` into `/opt/homebrew/bin`, so it's on your `PATH`.

Ledge is self-signed and isn't notarized by Apple, so Gatekeeper would block a downloaded copy. Before the cask moves the app into place, it runs `xattr -dr com.apple.quarantine` on `Ledge.app`. That removes the quarantine flag from the app, so macOS opens it without the "can't be checked for malicious software" prompt and doesn't scan it with Gatekeeper. Only install it if you trust this repository. Every release has the same signing certificate, so Input Monitoring and Accessibility stay granted after `brew upgrade`.

`brew uninstall --cask ledge` quits the app and removes it. `brew uninstall --zap --cask ledge` also deletes `~/.config/ledge` (your layout and state), the app's cache, web data and preferences.

### Build from source

Use Swift 6 and run these commands from the repository root.

```sh
make app
open build/Ledge.app
```

### First run

1. Choose **Display** from the grid menu to select a secondary display. With one display, Ledge opens a half-size simulator.
2. Grant **Input Monitoring** for touch on the Edge. Reopen the menu after you grant access. Touch also needs a USB-C cable that carries data from the Edge to the Mac, because DisplayPort or HDMI alone carries no touch.
3. Tap **Open Layout File** to [add your first tile](#make-it-yours). Save the file to see your changes.
4. Tap a tile to use it. Swipe left or right to change pages. Use **Unlock Edge** to keep the dashboard on just one Space.

If you build from source regularly, [set up a stable signing identity](guides/setup.md#signature-and-permissions). The default ad-hoc signature changes on each build, so macOS drops Input Monitoring and Accessibility access.

## Make it yours

Ledge creates `~/.config/ledge/layout.json` on first launch. You start with one button in the center of an empty page. **Open Layout File** opens that file in your default app for JSON. You can move or remove the button. The same command stays in the menu bar.

Add a tile to the `widgets` array or copy the [two-page example](guides/layout.md#two-page-example). Ledge reloads the layout on save and keeps your file on upgrade. The [layout in the screenshot](assets/readme-layout.json) uses sample data and a signed-out YouTube Music page.

Each page has **32 columns × 9 rows**. A frame gives `[x, y, width, height]` in cells from the top left. See [widget sizes and actions](guides/layout.md#widget-sizes) before you add a tile.

For a first tile, try a [world clock](guides/widgets.md#world-clock) or a [timer](guides/widgets.md#timer). The world clock needs 4×3 cells or more, and shows India, California, Chicago and Hong Kong until you set your own `zones`. The timer needs 2×2 cells or more. Tap it to start the countdown. Ledge asks for notification permission the first time you start a timer.

If your layout comes from an older version of Ledge, see [Upgrade an older layout](guides/layout.md#upgrade-an-older-layout).

To check the connection and the layout, run these commands in a terminal while Ledge is open. With a source build, run `make install` first and use `~/.local/bin/ledgectl` if `~/.local/bin` isn't on your `PATH`.

```sh
ledgectl ping
ledgectl layout problems
```

The first command prints `ok`. The second prints nothing for a valid layout. If a change fails, check the menu bar warning. Ledge keeps the last valid layout if it cannot load the file.

## Guides

| I want to… | Start here |
| --- | --- |
| Set up the Edge | [Permissions](guides/setup.md#signature-and-permissions) · [Touch and gestures](guides/dashboard.md#touch) · [Spaces](guides/dashboard.md#unlock-the-edge) · [Idle mode](guides/dashboard.md#idle-mode) · [Start at login](guides/dashboard.md#start-at-login) |
| Build a page | [Layout example](guides/layout.md#two-page-example) · [Buttons](guides/layout.md#buttons-and-icons) · [Actions](guides/layout.md#actions) |
| Choose widgets | [System graph](guides/widgets.md#system-graph) · [Weather](guides/widgets.md#weather) · [Calendar](guides/widgets.md#calendar) · [World clock](guides/widgets.md#world-clock) · [Timers](guides/widgets.md#timer) · [Sliders](guides/widgets.md#slider) |
| Track development work | [GitHub reviews](guides/widgets.md#github-pull-requests) · [Session inbox](guides/sessions.md#session-inbox) · [Claude and Codex usage](guides/usage.md#claude-and-codex-side-by-side) |
| Connect a data source | [Web tiles](guides/web.md) · [Claude hooks](guides/sessions.md#add-the-hooks) · [Codex approvals](guides/sessions.md#standalone-codex-approvals) · [CLI and custom topics](guides/automation.md) |

## Security

Treat `layout.json` as code. Buttons can run shell commands and send keystrokes. Review shared layouts before use. Keep `state.json` and `ledge.sock` out of version control.

Ledge uses a local Unix socket. Weather and GitHub tiles contact their providers. Web tiles load the sites you choose.

To report a vulnerability, follow the [security policy](SECURITY.md). Please don't open a public issue for it.

<details>
<summary>Socket access, trusted actions, network requests and keyboard input</summary>

- The Homebrew cask removes the `com.apple.quarantine` flag from `Ledge.app` at install time, because the app is self-signed and not notarized. Gatekeeper then never checks the app. The release zip and the cask's SHA-256 come from this repository's GitHub releases.
- Release builds are built and signed on GitHub Actions, in a protected `release` environment that needs the owner's approval. The signing key is stored as a secret of that environment, never in the repository. See [Make a release](guides/setup.md#make-a-release).
- Each release after 0.2.0 has a build attestation: a signed record, kept by GitHub, that the zip was built by this repository's release workflow from the tagged commit. To check a download, run `gh release download v<version> --repo alanjose10/ledge --pattern 'Ledge-*.zip'` and then `gh attestation verify Ledge-<version>.zip --repo alanjose10/ledge`. The attestation shows where the zip came from. It doesn't replace Apple's notarization, and Gatekeeper doesn't read it.
- `LEDGE_HOME` comes from the environment of the process that starts the app. That process is trusted, as the layout file is, and no socket request can change it.
- The app has no network port. `ledgectl` talks to the app through a Unix socket, `ledge.sock`, in the config folder.
- The socket has mode `0600` and the config folder has mode `0700`, so only your user can connect.
- If the config folder is a symlink or isn't a folder, the app doesn't use it. The app then runs with no socket and no `state.json`, and the menu bar item shows the error.
  It also takes no instance lock in that state. It uses no file of the config folder, so a second copy of the app can start, but the two can't damage each other's data.
- The socket accepts at most 64 connections at the same time. The app closes any new connection above that number at once.
- The app closes a connection that sends no complete request for 30 seconds, so idle connections can't keep `ledgectl` out. A connection with a subscription, as `ledgectl state watch` has, sends nothing after its request and has no such limit.
- At most 32 connections can hold a subscription at the same time, so the other 32 places stay free for requests. The next subscribe request gets the error `too_large`.
- One connection can hold at most 16 subscriptions. Another subscribe request on that connection gets the error `too_large`, and the connection stays open. `ledgectl state watch` uses one subscription.
- The socket can only run the `page` action. It refuses every other kind, including `open-layout`, `timer` and `level`, with the error `forbidden`.
  A `level` action from a script could wear out the memory of the Edge.
- `shell` and `keystroke` actions only come from `layout.json`. A process that can write `layout.json` can already run code as your user.
- The `core.`, `claude.`, `weather.` and `timer.` prefixes are reserved for the app, and the socket can't publish to them or delete from them. Only the `claude-hook` operation writes `claude.` topics. The one exception is that the socket can delete a session row, `claude.session.<id>`.
- The app never edits the Claude Code settings. Only eight fields of a hook payload, the terminal and the tmux session name go to the app.
  See [What leaves the hook](guides/sessions.md#what-leaves-the-hook).
- Ledge doesn't check Chrome tabs, doesn't request Automation access to Chrome and doesn't send media keys. No socket request, state value or web page can start an app.
- The socket can't read or write the private topics, which are `core.github`, `core.attention`, `calendar` and every topic under `calendar.`. They aren't in `state.json`.
- The brightness service only writes VCP code `0x10`, and only to the Edge. It checks the EDID of the monitor before the first write.
  It loads three private `IOAVService` functions of IOKit at run time. If a macOS update removes one of them, the Edge brightness isn't available, but the app still runs.
- **Touch Other Apps** uses the private function `CGEventSetWindowLocation` and event field 51 (the window number).
  It only posts events to a single app, never to the system event tap. If the function is missing, the app drops the touch.
- The weather service sends requests to Open-Meteo (`geocoding-api.open-meteo.com` and `api.open-meteo.com`).
  Only the city name (once) and the position of the city leave the Mac, with no account and no key.
- With a GitHub tile, the GitHub CLI sends two fixed pull request searches in one authenticated GraphQL request to github.com. A tap opens the selected PR URL.
- Private mode skips GitHub and weather requests. The app makes no other network calls of its own.
  The sliders, the **Dashboard** switch and **Touch Other Apps** send nothing off the Mac.
- The web widget only gets keyboard input in two places. See [Type in a web tile](guides/web.md#type-in-a-web-tile) and [Open a web tile in a window](guides/web.md#open-a-web-tile-in-a-window).
  - Typing mode, on a tile with `keyboard: true`. Only a real tap on a text field starts it.
  - The **Open Web Tile** window of a tile, and its pop-ups. A `keystroke` button takes the keyboard away from them before it sends its keys.
- On a tile with `keyboard: true`, a script from the app reports the focus of text fields to the app. It runs in its own content world, so the page can't post to the app.
  The app only accepts the two messages `in` and `out`. The web widget has no other bridge to the app, and a page can't open a window or a URL in another app.

</details>

## State

Ledge keeps calendar events, GitHub results and the session inbox in memory. It saves other topics to `state.json`.

<details>
<summary>Topic names, size limits, private data and persistence</summary>

The app keeps a store of topics, each with a JSON value, and widgets show those values.

- A topic name is made of segments of `a-z`, `0-9`, `_` and `-`, joined by dots, for example `build.status`. It has at most 128 characters.
- A value is at most 262,144 bytes as JSON text.
- A value can nest arrays and objects at most 32 levels deep. A request has the same limit, and its outer object counts as one of the levels, so a value from `ledgectl` can have at most 31 levels.
- The store holds at most 1000 topics.
- A value with a TTL (`--ttl <seconds>`) expires after that time. A new publish replaces both the value and the TTL.
- A TTL is at most 315,360,000 s (10 years). If `state.json` has a later expiry, the app changes it to 10 years from the start.
- The topics `core.volume` and `core.edge-brightness` hold the volume level and the Edge brightness level, and scripts can read them. See [Slider](guides/widgets.md#slider).
- The prefixes `core.`, `claude.`, `weather.` and `timer.` are reserved for the app. `ledgectl` can't write or delete a topic under them, and gets the error `reserved_topic` if it tries. Only `ledgectl claude-hook` writes `claude.` topics. The one exception is that `ledgectl state delete` can remove a session row, `claude.session.<id>`.
  `ledgectl state get`, `list` and `watch` can still read `weather.` and `timer.` topics.
- The topics `core.github`, `core.attention`, `calendar` and every topic under `calendar.` are private. The app keeps the events of your calendars in `calendar.today`. A private topic lives only in memory and never goes into `state.json`.
  `ledgectl` can't get, watch, write or delete a private topic, and gets the error `forbidden` if it tries. `state list` and a broad `state watch` pattern skip private topics.
- The app saves the store, minus private topics, to `state.json` in the config folder. The file has mode `0600`. The app writes it at most 1 s after a change, and when it quits. Each save goes to a temporary file first, named `state.json.tmp.` plus six letters or digits, and the app then renames that file to `state.json`.
- At start, the app loads `state.json` and drops expired values and any old `core.now-playing` title. If the file isn't valid, the app renames it to `state.json.bad` and starts with an empty store. A file with more than 34 levels (the list, the entry and 32 levels of value) isn't valid.
- If the app is killed or the Mac loses power in the middle of a save, the temporary file can stay behind. At start, the app deletes every regular file in the config folder with such a name, so don't give a file of your own a name like that. It touches no other file: `state.json.bad` and a copy such as `state.json.backup` stay.

</details>

## Help and feedback

If a tile or the layout doesn't work, run `ledgectl layout problems` and look for a warning in the menu bar item. To report a bug or ask for a feature, [open an issue](https://github.com/alanjose10/ledge/issues/new/choose). The bug form lists what to include.

## Development

To build Ledge and send a change, start with the [contribution guide](CONTRIBUTING.md). Run `make test` for the Swift test suite. See [build commands](guides/setup.md#build-and-run), [isolated instances](guides/setup.md#run-an-isolated-instance), [screenshots](guides/setup.md#draw-the-pages-to-png-files) and the [widget style guide](WIDGET_STYLE.md).

## Manual panel checklist

Use the [hardware checklist](guides/panel-checks.md) to verify touch, keyboard focus, Spaces and permissions on the Edge.

## License

Ledge is available under the [MIT License](LICENSE).
