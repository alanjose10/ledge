# Handoff: choose and fix the next GitHub issue

Written on 2026-12-15. You continue the work on Ledge, issue by issue. Each open fault and idea is a GitHub issue on `alanjose10/ledge`.

## Task

Ask the owner which open issue comes next. Recommend one first. The last recommendation was a batch of the small bugs (see Next steps). Then do the issue as this session did the last four: worktree, implementer subagent, verify, ask, commit, draft PR.

## Where to work

- Repo: `/Users/alan/code/personal/ledge`. `main` is at `17763d5`, "Refuse bad weather times and positions, and accept a UTF-8 mark in the layout (#41)".
- No open PRs. No feature worktree. Only `.worktrees/design-docs` is open.
- On `origin`, only the branches `main` and `alan/design-docs` exist.
- `alan/design-docs` is 3 commits ahead of `origin` and not pushed: `1a3db81` (square grid spec), `9dbaf90` (sideways scroll spec), `218193a` (unused web data spec). Push only with the owner's word.

## Done

This session merged five PRs and changed GitHub issues:

| PR | What | Closes |
|---|---|---|
| #17 | The grid is exactly 32×9 with square 80 px cells (`GridSize.required`) | — |
| #38 | Per-tile `sideScroll` for web tiles; scroll bars hidden in all web tiles | #29 |
| #39 | The system graph stays loaded on other pages (`keepsLoaded = true`) | — |
| #40 | Menu bar submenu "Unused Web Data" removes WebKit stores that no tile uses | #36 |
| #41 | Future weather time gives "no data"; coordinates with 4 fixed decimals; position range check; UTF-8 byte order mark accepted in `layout.json` | #23, #24, #26 |

- Filed issues #15, #16 and #18–#37.
- #15 is renamed "Snapshot tests draw a status list with items as empty". The owner saw a status list draw correctly on the Edge, so the fault is only in the snapshot path. An issue comment records this.

## Next steps

1. Run `GH_TOKEN="$(gh auth token --user alanjose10)" gh issue list --repo alanjose10/ledge --state open`, and read the candidate issues.
2. Recommend one issue or one small batch to the owner. Candidates:
   - Bugs: #18 (Touch Other Apps scroll timestamp 0), #19 (Edge brightness reconnects at each screen change), #20 (brightness slider old value after a drag), #21 (shell timeout kills only the direct child), #22 (VoiceOver button trait), #25 (calendar cuts to 100 events before the filter), #27 (now playing picks the wrong YouTube tab), #28 (socket and state robustness).
   - Layout: #16 (usage tile cuts its text at 8 columns with three windows).
   - Lower: #15 (snapshot only), #30–#35 and #37 (features, docs, cleanup), #33 (design backlog tracker).
3. After the owner chooses, make a worktree: `git worktree add .worktrees/<topic> -b alan/<topic> origin/main`.
4. Dispatch one implementer subagent with a precise brief: the issue, the decisions, TDD with a red run, no commit, no push, no stash.
5. Verify its evidence: read the diff, run the full `swift test`, and count warnings after `swift package clean`.
6. Ask the owner in one question: commit, push, draft PR, and app swap.
7. After the owner merges: check the worktree is not in use, pull `main`, remove the worktree, and delete the branch locally and on `origin`.

## Open questions

- Which issue comes next.
- Whether to push `alan/design-docs` now.

## Verify

- `cd /Users/alan/code/personal/ledge && swift test`: expect 274 + 307 + 558 = 1139 tests, all pass.
- `swift package clean && swift build --build-tests 2>&1 | grep -c "warning:"`: expect `0`.
- `~/.local/bin/ledgectl ping`: expect `ok`. `~/.local/bin/ledgectl layout problems`: expect exit 0.

## Read first

1. `AGENTS.md` in the repo: rules for build, tests, security, git and prose.
2. `README.md`: config fields, sizes and the "Manual panel checklist".
3. `docs/ledge/specs/design.md` on `alan/design-docs`, for the design and the §14.1 backlog.
4. The issue that the owner chooses, and the code that it names. Issue line numbers can refer to `alan/square-grid`, so search for the code.

## Rules and gotchas

- Ask before each commit and each push. PRs are drafts; the owner marks them ready and merges.
- No AI co-author lines. Commit messages: short, imperative, sentence case, no prefix.
- `gh` needs the personal token: `GH_TOKEN="$(gh auth token --user alanjose10)" gh ... --repo alanjose10/ledge`.
- The main session is the lead: it delegates to subagents and verifies. Subagents do not commit.
- Prose in ASD-STE100, except the README, which is plain English.
- The owner merges with squash or with a merge commit. After a squash, `git branch -d` warns. Check with `git diff --stat <branch-tip> <merge-commit>` that the trees are the same.
- Before you remove a worktree, check tmux panes and `lsof +D <worktree>`. A `git fsmonitor--daemon` can hold it; stop it with `git -C <worktree> fsmonitor--daemon stop`.
- The weather topics (`weather.`) and the `core.`, `claude.` and `timer.` prefixes are reserved. Only the app writes them.
- Snapshot tests: `LEDGE_SNAPSHOT_DIR=$(mktemp -d) LEDGE_SNAPSHOT_LAYOUT=<file> swift test --filter SnapshotTests/drawPages`. Open each PNG. A status list with items draws empty there (#15).

## Outside the repo

- The running app is `/Users/alan/code/personal/ledge/build/Ledge.app`, built from the `alan/input-fixes` branch (same tree as `17763d5`) with `CODESIGN_IDENTITY="Ledge Signing" make app`. `~/.local/bin/ledgectl` links into it. The app belongs to the owner: ask before you stop or replace it.
- To swap a build: back it up with `ditto`, `pkill -x Ledge`, wait until it exits, replace with `ditto`, `open`, then check `ledgectl ping` and `ledgectl layout problems`, and `codesign -dvv` shows `Authority=Ledge Signing`.
- `~/.config/ledge/layout.json` is 32×9 with two pages:
  - `Main`: system graph, pet, sessions, usage, calendar, YouTube Music web tile (`keepData`, `keyboard`, `sideScroll`), six buttons.
  - `Weather & focus`: weather tiles, timers, volume and Edge brightness sliders, and a new `core.status-list` tile `services` at `[14, 0, 8, 5]` on the topic `services.status`.
- Layout backups in `~/.config/ledge/`: `layout-16x4-backup.json`, `layout-before-sidescroll.json`, `layout-before-status-list.json`.
- WebKit stores: `~/Library/WebKit/io.github.alanjose10.Ledge/WebsiteDataStore/`. Only the YouTube Music store `8129c837-965c-5a1d-91d7-85a30dbb405d` is there.
- Read logs with `/usr/bin/log`, because zsh has a `log` builtin.

When you start from this file, delete it with `git rm` in your next commit on `alan/design-docs`.
