# Handoff: design the page slide (M1) for Ledge

## Task

Design M1 of the page slide with the owner: an animated slide of the old page out and the new page in, at each page change.
Start with the brainstorming steps: read the draft spec, then ask the owner the M1 open decisions in `docs/ledge/specs/page-slide.md` §4.
Do not write code before the owner approves the design and a plan.

## Where to work

- Repo: `/Users/alan/code/personal/ledge` (GitHub `alanjose10/ledge`). Default branch `main`, last commit `55377d6 Merge pull request #13 from alanjose10/alan/mouse-page-swipe`.
- Design docs: branch `alan/design-docs`, worktree `/Users/alan/code/personal/ledge/.worktrees/design-docs`.
- No open PR. PR #13 (branch `alan/mouse-page-swipe`) merged into `main` on 2026-12-14 as `55377d6`.
- Build M1 on a new branch `alan/page-slide` in a new worktree `.worktrees/page-slide`, from `origin/main`.

## Done

- PR #13 (merged): a horizontal mouse drag, a thumb-wheel scroll and a trackpad swipe change the page. A pill shows the page dots and name for 1.5 s.
  - `swift test` on `41e3202`: 260 + 291 + 502 tests pass in the three runs, 0 warnings.
  - The owner's app runs the PR #13 build.
- Draft spec for the page slide: `docs/ledge/specs/page-slide.md`. It holds the owner's milestone decision and the facts from the code.

## Next steps

1. Read `docs/ledge/specs/page-slide.md`, then `Sources/LedgeWidgets/GridView.swift` and `Sources/LedgeCore/RenderedWidget.swift`.
2. Ask the owner the M1 open decisions (§4), one at a time. Recommend one option for each.
3. Write the M1 design into `docs/ledge/specs/page-slide.md` in place. Add a dated line to its decision log.
4. After the owner approves, write the M1 plan in `docs/ledge/plans/page-slide-m1.md`, then build it.
5. After M1 is on the Edge, ask the owner whether to do M2.

## Open questions

- Results of the PR #13 checks on the Edge. If the owner reports a fault, fix it on a new branch before M1.
- The M1 and M2 decisions in `docs/ledge/specs/page-slide.md` §4.

## Verify

- `cd /Users/alan/code/personal/ledge && swift test`: all pass, 0 warnings (`swift test 2>&1 | grep -c 'warning:'` gives 0).
- `ledgectl ping` gives `ok` while the owner's app runs.

## Read first

1. `/Users/alan/code/personal/ledge/AGENTS.md`
2. `docs/ledge/specs/page-slide.md` (this branch)
3. `docs/ledge/specs/mouse-page-swipe.md` and `docs/ledge/plans/mouse-page-swipe-deviations.md` (the swipe rules that PR #13 built)
4. `Sources/LedgeWidgets/GridView.swift`, `Sources/LedgeWidgets/DashboardModel.swift`, `Sources/LedgeWidgets/PageIndicatorView.swift`

## Rules and gotchas

- Ask the owner before each commit and each push. Never push `alan/design-docs` without the owner's word.
- Ask before you replace the app that runs. The owner's app is `/Users/alan/code/personal/ledge/build/Ledge.app`.
  `~/.local/bin/ledgectl`, the Claude Code hook and the usage launchd agent use that path.
- To replace it: build in the feature worktree with `CODESIGN_IDENTITY="Ledge Signing" make app`.
  Back up the old bundle with `ditto`, then `pkill -x Ledge`. Copy the new bundle into the main checkout with `ditto`, then `open` it. Check `ledgectl ping`.
- `codesign` fails with `errSecInternalComponent` when the login keychain is locked. The owner must run `security unlock-keychain ~/Library/Keychains/login.keychain-db` in their own Terminal. The `!` prefix does not work for this.
- The codesign and `gh` commands need the shell sandbox off (keychain and network access).
- `gh` needs the personal token: `GH_TOKEN="$(gh auth token --user alanjose10)" gh pr create --draft --repo alanjose10/ledge`.
- Subagents cannot commit. Let them leave work uncommitted, and commit from the main session after the owner agrees.
- Edit specs in place with a dated decision-log line. Do not append amendment sections. Record departures in a deviations log under `docs/ledge/plans/`.
- Keep each widget in the one `ForEach` of `GridView` during a slide. A new parent container rebuilds a web tile, and the music stops.

## Outside the repo

- The owner's Ledge app runs the PR #13 build (signed 2026-12-14 12:52:19).
  Backups: `/private/tmp/claude-501/s/990215315209/scratchpad/Ledge-backup2.app` (mouse swipe, no pill) and `/private/tmp/claude-501/s/990215315209/scratchpad/Ledge-backup.app` (`main`). A reboot can clear them.
- The launchd agent `io.github.alanjose10.ledge-claude-usage` runs `examples/claude-account-usage.py` each 300 s.

When you start from this file, delete it with `git rm` in your next commit on `alan/design-docs`.
