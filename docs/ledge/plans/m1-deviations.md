# Milestone 1 — Deviations Log

Each entry is a point where the code departs from the plan or from the spec as it was at the start of milestone 1. The spec is updated in place where the entry says so.

| # | Area | Plan or spec said | Code does | Reason | Spec updated |
|---|---|---|---|---|---|
| 1 | Display choice (§6.2) | A display that the user selected wins, also when it is the main display. | `DisplayPicker.pick` never returns the main display. The `Display` menu shows it as a disabled item. | The panel sits above the menu bar. On the main display it covers the menu bar item and the user has no way out. A selected Edge can become the main display in clamshell mode. | Yes |
| 2 | `EdgeCore` imports (§5.1) | Foundation only. | Foundation and CoreGraphics. | `CGSize` is not `Equatable` through Foundation alone on the macOS 27 SDK. | Yes |
| 3 | File watch (plan Task 6) | File event mask `.write, .extend, .delete, .rename`. | The mask also has `.attrib`. | A save in place that truncates the file to 0 bytes gave no event without it. Side effect: an attribute write from outside the app causes one extra reload. | Yes |
| 4 | `WidgetProblem` (plan Task 3) | `Sendable, Hashable`. | Also `Error`. | `Result<AnyView, WidgetProblem>` needs it. | No (plan detail) |
| 5 | Decode error text (plan Tasks 3, 7) | Each of the two call sites formats a `DecodingError`. | One shared `DecodingError.summary` in `EdgeCore`. | Two copies would drift apart. | No (plan detail) |
| 6 | Page after reload (§7.4) | The page with the same name stays selected. | Same, and with two pages of the same name the index stays if that name is still at that index. | A reload on the second of two pages with one name jumped to the first. | No (refinement) |
| 7 | Simulator window (plan Task 9) | A plain hosting view. | The first-mouse hosting view, and the window comes to the front with an app activation when it shows. | A button must react to the first click, and an accessory app opens windows behind others. | No (plan detail) |
| 8 | `Reload Layout` (§6.5) | Always available. | Disabled when the layout store could not start. | The item did nothing in that state. | No |
| 9 | Test count (plan Task 10) | 62 tests. | 74 tests. | Implementers added tests for rulings and review findings. | No |
| 11 | Failed action log (§9.2) | The log gets the cause. | The log gets a cause with no field value: an error domain and code, a type name, or `app not found`. | An error description can hold a path, a URL or a bundle identifier, and §12 keeps those out of the log. | No |
| 12 | `make run` (plan Task 10) | `app`, then `open`. | `stop`, then `app`, then `open`. A `stop` target exists. The app shows the simulator on reopen when no target display exists. | `open` on a running app showed the old code, and a closed simulator did not come back. | No |
| 10 | Commits (plan steps) | Each implementer commits its task. | The controller ran the tests and made each commit from Task 5 on. | The permission check of the implementer agents denied `git commit`. | No |

## Manual checks that are still open

The build Mac has one display, and no person was at the screen during the build.

- The look of the grid, the clock and the buttons in the simulator window.
- A button tap that opens an app, and the failure flash.
- The menu bar item: its image, the warning image on a layout error, each menu item, the disabled main display item, the `Show Simulator` toggle.
- Hot reload as seen on screen. The log confirms a reload in about 210 ms.
- Error tiles for an unknown widget type and for a size that is not supported.
- A second page, the `page` button and the `Page` submenu.
- All panel checks on a second display: full cover with the menu bar strip, all Spaces, Mission Control, Cmd-Tab, the Dock, focus after a button tap, a full-screen app on a different display, unplug and replug, sleep and wake.
