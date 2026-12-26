# Contributing to Ledge

Thanks for wanting to help. Ledge is a personal project with one maintainer, so small, focused changes are the easiest to review. For anything larger than a bug fix, open an issue first and describe what you want to change.

You don't need a Corsair Xeneon Edge to work on Ledge. On a Mac with one display, a simulator window shows the same grid at half size.

## Run it locally

You need macOS 15 or later and a Swift 6 toolchain (Xcode 16 or later).

```sh
git clone https://github.com/<your-fork>/ledge.git
cd ledge
make test     # run the test suite
make run      # stop any running Ledge, build the app, then open it
```

The app has no Dock icon. Look for it in the menu bar. The other `make` targets are listed in [Build and run](guides/setup.md#build-and-run).

A few things save time on the first day:

- **If you already use Ledge from Homebrew**, `make run` stops that copy and starts your build with the same `~/.config/ledge` folder. To leave your own dashboard alone, start your build as an [isolated instance](guides/setup.md#run-an-isolated-instance) with `LEDGE_HOME` and `LEDGE_SIMULATOR=1`.
- **Permissions don't survive an ad-hoc build.** `make app` signs ad hoc by default, and macOS then drops the Accessibility and Input Monitoring permissions after each build. If your change needs them, create a self-signed identity once and build with `CODESIGN_IDENTITY`. See [Signature and permissions](guides/setup.md#signature-and-permissions).
- **Read logs with the full path**, because zsh has its own `log` builtin:

  ```sh
  /usr/bin/log stream --info --predicate 'subsystem == "io.github.alanjose10.Ledge"'
  ```

- **You can draw pages to PNG files** to check a visual change without a panel. See [Draw the pages to PNG files](guides/setup.md#draw-the-pages-to-png-files).

## How the code is organized

| Target | What belongs there |
| --- | --- |
| `LedgeCore` | Pure logic. No AppKit, SwiftUI, EventKit or network. |
| `LedgeServices` | Services, the socket and the state store. |
| `LedgeWidgets` | The SwiftUI tiles. |
| `LedgeShell` | The AppKit glue and the app executable. |
| `ledgectl` | The command line client. |

Put logic in `LedgeCore` so that tests can reach it, and keep the AppKit glue thin.

## Add a tile

A tile is a type that conforms to `BuiltInWidget`. [World clock](Sources/LedgeWidgets/WorldClockWidget.swift) is a good one to copy, because it is small and has no service.

1. **Write the config in `LedgeCore`.** Make a `Decodable` type for the tile's `config` object. Give every field a default so that `config` can be absent. The layout file is untrusted input, so limit every list and cut every text with `BoundedText.cut`. See [WorldClockConfig](Sources/LedgeCore/WorldClockConfig.swift).
2. **Write the tests first.** Test the config and any other logic through its public interface, including the limits and bad input.
3. **Write the view in `LedgeWidgets`.** Declare `type` (for example `core.world-clock`), `displayName`, `sizeRule` and `body`. Follow the [widget style guide](WIDGET_STYLE.md): use the colors in `WidgetTheme`, and scale every size by `context.metrics.unit`.
4. **Register it** with one line in [BuiltIns.swift](Sources/LedgeWidgets/BuiltIns.swift).
5. **Look at it.** Add the tile to a layout file and draw it with the snapshot test at its smallest size and at a large size.
6. **Document it.** Add a section to [guides/widgets.md](guides/widgets.md) and update the README: config fields, sizes, actions, permissions and anything that leaves the Mac.

If the tile shows data from outside the app, add a service in `LedgeServices` that publishes to a topic, and let the tile read that topic from `context.state`. Keep the network, EventKit and timers behind a protocol so that tests can use a fake. [WeatherService](Sources/LedgeServices/WeatherService.swift) shows the pattern.

If you only want to show your own data and don't need a new look, you may not need Swift at all. A script can publish to a [Status List](guides/automation.md#topic-widgets) with `ledgectl`.

## Rules that a change must keep

These come from the design, and a change that breaks one won't be merged:

- **The dashboard never takes keyboard focus.** The two exceptions are typing mode in a web tile and the **Open Web Tile** window. A tap on a tile must leave the frontmost app in front.
- **Keystroke buttons send their keys to the frontmost app.**
- **The Claude Code hook (`ledgectl claude-hook`) is never slow and never fails** when the app isn't running.
- **Socket requests, topic values, `layout.json` and web data are untrusted.** Give every parse a limit. A bad value must never crash the app.
- **The security model stays intact.** Read the [Security](README.md#security) and [State](README.md#state) sections before you touch the socket, topics or actions.
- **Logs hold no secrets.** Log user content such as event titles and labels only at debug level with `privacy: .private`.
- **Only the data a feature needs leaves the Mac**, and the README says what that data is.

## Tests

GitHub Actions runs `swift test` on every pull request and treats a compiler warning as an error. Run the tests yourself first, because it's faster than waiting for a failed check.

- Run the full `swift test` before you open a pull request, and again after you merge `main` into your branch. It must pass with zero compiler warnings.
- Use Swift Testing (`@Test`, `#expect`, `@Suite`), not XCTest.
- Put one plain comment line above each test that says what it checks. See [TouchGateTests](Tests/LedgeCoreTests/TouchGateTests.swift).
- Pass in time and the outside world. Logic in `LedgeCore` never calls `Date()` itself, and automatic tests use no network and no EventKit.
- Give every wait a limit. Never synchronize with a bare sleep.
- Behavior that only the hardware shows, such as touch, Spaces and permissions, goes into the [panel checklist](guides/panel-checks.md). Say in your pull request if your change needs one of those checks. The maintainer runs them on an Edge.

## Open a pull request

1. Fork the repository and create a branch from `main`.
2. Keep the pull request to one topic. Split unrelated changes.
3. Write short, imperative commit messages in sentence case with no prefix, for example `Add the touch gate for the locked screen`.
4. Open the pull request as a draft against `main`. In the description, say what changed and why, and include the test count and the warning count from your last `swift test` run.
5. Update the README and the guides in the same pull request when you add or change a feature.

Ledge uses the [MIT License](LICENSE). By submitting a pull request, you agree to license your contribution under it.

Code comments are for reasons that aren't obvious from the code. This project writes comments, commit messages and pull request text in short, plain sentences: one topic per sentence, active voice. Match the style you see around your change.

## Use an AI agent

You're welcome to use one. [AGENTS.md](AGENTS.md) holds the rules for agents that change this repository, and most agents read it on their own. Some of its rules, such as the branch names and the design docs branch, apply to the maintainer's setup only. As a contributor, follow this file where the two differ. You're responsible for what you submit, so read the diff and run the tests yourself.

## Report a bug

[Open an issue](https://github.com/alanjose10/ledge/issues/new/choose) and choose the bug report form. It asks for:

- the Ledge version, from the Ledge menu or from `brew list --cask --versions ledge`
- your macOS version, and whether the Mac is Apple silicon or Intel
- how you installed Ledge, with Homebrew or from source
- the display, which is the Edge, the simulator window or another second display
- what you did, what you expected and what you saw
- the output of `ledgectl layout problems`
- the relevant log lines, from the `/usr/bin/log` command in [Run it locally](#run-it-locally)

Remove private content such as event titles, tokens and layout commands before you paste.

For an idea, use the feature request form on the same page. Don't open an issue for a vulnerability. Follow the [security policy](SECURITY.md) instead.
