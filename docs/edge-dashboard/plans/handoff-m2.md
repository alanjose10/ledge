# Handoff for Milestone 2: State and Actions

Written on 2026-12-10, at the end of milestone 1. A new session can implement milestone 2 from this file, the spec (`../specs/design.md`) and the code.

## What exists

Milestone 1 is on the branch `alan/m1-sticky-grid`. It is one Swift package, `EdgeDashboard`, with no third-party packages. `swift test` runs the full suite. `make app` builds `build/EdgeDashboard.app` with an ad-hoc signature. `make run` stops a running instance, builds, and opens the app.

| Target | Content |
|---|---|
| `EdgeCore` | `JSONValue`; the layout model (`LayoutFile`, `WidgetSpec`, `GridFrame`, `GridSize`, `SizeRule`); `LayoutLoader` with `LayoutFileError` and `WidgetProblem`; `Action`, `PageTarget`, `ActionOrigin`, `ActionError`, `ActionDispatching`, `PageSwitching`; `GridMetrics`; `DisplayPicker`; `DefaultLayout`; `DecodingError.summary` |
| `EdgeServices` | `ActionRunner` with the origin rule; `SystemWorkspace`; `LayoutStore` (config folder, default file, hot reload, last good layout); `EdgeLog` |
| `EdgeWidgets` | `WidgetRegistry`, `WidgetContext`, `WidgetDescriptor`, `BuiltInWidget`; `DashboardModel`; `GridView` with `ErrorTile`; `ClockWidget`; `ButtonWidget`; `registerBuiltIns` |
| `EdgeShell` | `AppDelegate` (wiring), `DashboardPanel`, `SimulatorWindow`, `DisplayManager`, `StatusItemController` |

Read each public declaration in the source before you use it. This table is a map, not a contract.

## Facts that the code does not make obvious

- **The panel never goes on the main display.** `DisplayPicker.pick` removes the main display before each rule, also for a saved selection. Keep this rule; the reason is in `m1-deviations.md`, entry 1.
- **Register all widgets before the first layout load.** `WidgetRegistry` is not observable, and `AppDelegate` copies its size rules one time for the `LayoutStore`.
- **Implementer agents could not commit.** Their permission check denied `git commit`. The controller session ran the tests and made each commit.
- **A tap in the simulator activates the app.** The simulator is an ordinary window. A `keystroke` action from a simulator button thus goes to the dashboard app, not to the app that was in front. A `keystroke` test must use the panel on a second display, or the action must give the focus back first. Decide this in the milestone 2 plan.
- **`Action` decodes a kind that has no executor to `.unsupported(kind:)`.** Milestone 2 replaces this for `keystroke`, `shortcut`, `shell`, `media` and `multi` with real cases. Keep `.unsupported` for unknown kinds.
- **The origin rule exists already.** `ActionRunner.run(_:origin:)` accepts only `page` from `.socket`. Add `media` to the allowed set when `media` exists.
- **The file watch reacts to attribute changes.** An attribute write from outside the app causes one extra reload. This does no harm.
- **`LayoutStore` does not set mode `0700` on a config folder that exists.** Correct this before the socket file goes into that folder (§9.4).

## What milestone 2 adds (spec §14, row 2)

1. `StateStore` in `EdgeCore` (§9.1), with an injected clock and persistence to `state.json`.
2. `WidgetContext` gets a `state` property (§8.1). Each built-in widget initializer call site in `WidgetRegistry.makeView` changes.
3. `SocketServer` in `EdgeServices` and the protocol types in `EdgeCore` (§9.4). The one-instance check at start goes here.
4. A new executable target `edgectl` (§9.5). `make app` puts it in `Contents/MacOS/`, and `make install` puts a symlink in `~/.local/bin`.
5. The other action kinds and their executors (§9.2): `keystroke`, `shortcut`, `shell`, `media` (no backend until milestone 3; decide if it waits), `multi`.
6. The generic topic widgets (§10.3) and the `stateTopic` of `core.button` (§10.2).

## Before the first task of milestone 2

- **A stable code signature identity is necessary** (§5.2). `keystroke` needs the Accessibility permission, and macOS binds it to the signature. This Mac has no code signing identity. The owner must make one (an Apple Development certificate or a self-signed code-signing certificate) and give its name in `CODESIGN_IDENTITY`. Add the steps to the README.
- **The manual checks of milestone 1 are open.** See `m1-deviations.md`. The panel checks need a second display. Do them before milestone 2 builds on the panel behaviour, because `keystroke` depends on the panel that does not take focus.

## Small items left from the reviews

None blocks milestone 2. Do them when the file is open for a different reason.

- `LayoutStore` has no `deinit`, and a snapshot can arrive after `stop()`.
- `GridMetrics.rect(for:)` can give a negative size for a cell smaller than the gap. `GridView` clamps it.
- `WidgetRegistry.makeView` decodes the config on each SwiftUI body evaluation.
- The clock and the button each hold the same tile color literal.
- An empty `label` string on a button shows empty text, not the action kind.
- The `Display` submenu shows no check mark when the saved display is absent.
- A long decode error goes into the menu title without a length limit.
- The simulator window has no main menu, so Cmd-W and Cmd-Q do nothing in it.
- `Info.plist` has no `NSAppleEventsUsageDescription`. Milestone 3 needs it.
