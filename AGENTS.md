# AGENTS.md

These rules apply to each AI agent that changes this repo.

## Project

- Ledge is a Swift 6 menu bar app for macOS 15. It shows a touch dashboard on a Corsair Xeneon Edge.
- `ledgectl` is the CLI of the app.
- This is a personal project. Never write the names or identifiers of the owner's employer or work projects into the repo.
- The targets (see `Package.swift`):
  - `LedgeCore`: pure logic. It has no AppKit, SwiftUI, EventKit or network.
  - `LedgeServices`: the services, the socket and the state.
  - `LedgeWidgets`: the SwiftUI tiles.
  - `LedgeShell`: the AppKit glue, and the app executable.
  - `ledgectl`: the CLI.
- Put logic in `LedgeCore`, so that tests can reach it. Keep the AppKit glue thin.
- Use Swift 6 strict concurrency. Zero compiler warnings is a rule.
- Never break the anti-goals of the design:
  - The dashboard never takes keyboard focus, except in two places:
    typing mode in a web tile with `keyboard: true`, which starts only from a tap on a text field,
    and an "Open Web Tile" window (`EditKeysWindow`) with its pop-ups.
    `canBecomeMain` stays `false` in `DashboardPanel` and `SimulatorWindow`. `canBecomeKey` is `true` only in typing mode (`TypingGate`, `WebTyping`, `TypingWindowHost`).
  - Keystroke buttons send their keys to the frontmost app, also while an "Open Web Tile" window is open.
    Before each key, no window of the dashboard can be key (`KeystrokeGate`, `TypingWindowHost.returnFocusForKeystroke`).
  - A Claude Code hook (`ledgectl claude-hook`) never becomes slow or fails when the app does not run.

## Build and run

- `make test` runs `swift test`.
- Build the app with `CODESIGN_IDENTITY="Ledge Signing" make app`.
  An ad-hoc signature changes at each build. macOS then drops the Input Monitoring and Accessibility permissions.
- `make install` puts a link to the `ledgectl` of `build/Ledge.app` in `~/.local/bin`. Run `make app` first.
- Read logs with `/usr/bin/log`, because zsh has a `log` builtin. Add `--info`:
  `/usr/bin/log stream --info --predicate 'subsystem == "io.github.alanjose10.Ledge"'`
- The log categories are in `Sources/LedgeServices/LedgeLog.swift`.
- The dashboard that runs now belongs to the owner. Do not stop it or replace it without the owner's agreement.
  `make run` and `make stop` stop it.
- Build in a worktree. Ask the owner before you replace the app that runs.

## Tests

The workflow `.github/workflows/test.yml` runs `swift test` on each PR and on each push to `main`. A compiler warning stops that build.
The release workflow runs the same tests before it imports the signing key.
CI does not replace the local runs. It does not draw the snapshots, and it cannot do the hardware checks.

- Run the full `swift test` at these times:
  - before each commit that you propose,
  - before each PR,
  - after each merge of `main` into a branch.
- All three runs must pass with 0 warnings. Put the test count and the warning count in the PR body.
- Use Swift Testing (`@Test`, `#expect`, `@Suite`). Do not use XCTest.
- Use TDD. Write the test first. Make sure that it fails for the right reason. Then write the code.
- Put one plain comment line above each test that says what it checks. See `Tests/LedgeCoreTests/TouchGateTests.swift`.
- Write useful tests:
  - Test behavior through the public interface, with real values from the spec.
  - Do not test mocks. Do not write tests that only repeat the code.
  - Cover the edges: boundaries, untrusted input and time.
  - Each test must be able to fail. Show this with a red run, or with a mutation for a behavior that exists.
- Inject time and the outside world:
  - Pass `now` and a clock. `LedgeCore` logic never calls `Date()` itself. See `StateStore(now:)`.
  - Keep EventKit, notifications, the network and timers behind protocols. Use fakes in tests, as `Tests/LedgeServicesTests/ActionRunnerTests.swift` does.
  - Automatic tests use no network and no EventKit.
  - Give each wait a limit. Never use a bare sleep to synchronize.
- Socket requests, topic values, `layout.json` and web data are untrusted input. Test them as untrusted input:
  - Give each parse a limit. Cut text with `BoundedText.cut`.
  - A bad value never crashes the app.
- Snapshot tests: `SnapshotTests` runs only when `LEDGE_SNAPSHOT_DIR` is set.
  `LEDGE_SNAPSHOT_DIR=$(mktemp -d) swift test --filter SnapshotTests`
  - Set `LEDGE_SNAPSHOT_LAYOUT=<layout file>` to draw that file. Without it, the test draws the default layout.
  - Open each PNG and examine it.
  - The header of `Tests/LedgeWidgetsTests/SnapshotTests.swift` lists the other variables.
- Behavior that only the hardware shows goes into the "Manual panel checklist" in the README.
  Examples: touch, Spaces, permissions and App Nap. The owner does these checks on the Edge before a PR becomes ready.

## Security and privacy

- The socket model. The README sections "Security" and "State" keep the current lists. Read them, and refer to them. Do not copy the lists.
  - The socket cannot write to a reserved topic namespace.
  - Private topics stay in memory only. They are never in `state.json`, and the socket refuses them.
  - The socket gives `forbidden` for an action kind that only `layout.json` can use.
- Logs:
  - Never log a secret.
  - Log user content (event titles, calendar names, labels) only at debug level, with `privacy: .private`.
  - Use `privacy: .public` only for fixed or non-sensitive values.
- Network: only the data that a feature needs leaves the Mac. Write in the README what leaves the Mac.

## Git and PRs

- Do feature work on a branch `alan/<topic>`, in a worktree under `.worktrees/`. Open a draft PR to `main`.
- Commit a small change directly to `main` only when the owner agrees.
- Ask the owner before each commit and each push. Never force-push `main`.
- Each PR is a draft. The owner marks it ready and merges it.
- Do not put AI co-author lines in commits or PRs.
- Commit messages are short and imperative, in sentence case, with no prefix. Match `git log --oneline`.
  Example: `Add the touch gate for the locked screen`.
- The active `gh` account on this machine is a different account. Use the personal token and the repo:
  `GH_TOKEN="$(gh auth token --user alanjose10)" gh pr create --draft --repo alanjose10/ledge`
- All worktrees and sessions share one git stash. Do not use a bare `git stash`.

## Docs and text

- Write code comments, commit messages, PR text and design docs in ASD-STE100 Simplified Technical English:
  - Use approved words. Write one topic in each sentence.
  - Use at most 20 words in an instruction and 25 words in a description.
  - Use the active voice. Use imperative verbs for instructions.
  - Do not use -ing verb forms.
- STE does not apply to the README. Write the README in plain, natural English.
  A change to the README keeps every fact: config fields, limits, permissions, security rules and checklist items.
- Write code comments only for a reason that is not obvious.
- Update the README with each feature: config fields, sizes, actions, permissions, what leaves the Mac and checklist items.
- Design docs (specs, plans, deviations logs, handoffs) live only on the branch `alan/design-docs`, in the worktree `.worktrees/design-docs`.
  - Specs, plans and deviations logs go under `docs/ledge/`. Handoffs go under `handoffs/ledge/`.
  - Code PRs never carry design docs.

## Look

- Use the colors in `WidgetTheme`. Never use the system accent color.
- Scale each size by `metrics.unit`.
