# Handoff for Milestone 7

Written on 2026-12-12, at the end of milestone 6. The owner has not chosen the content of milestone 7. A new session starts from this file, `docs/ledge/specs/design.md` and the code. Ask the owner which item of §14.1 comes next. Then write the spec and the plan, as for milestones 4 to 6.

## State of the repo

- `main` is at `040c9f8`, "Merge pull request #11". PR #11 holds all of milestone 6.
- `swift test` runs 259 + 291 + 458 = 1008 tests, with 0 warnings.
- `alan/design-docs` is pushed. The M6 spec has the status "built". The Edge results are in `docs/ledge/plans/m6-deviations.md`.
- No feature worktree exists. Only `.worktrees/design-docs` is open.
- From milestone 5 on, each milestone has a branch `alan/<topic>`, a worktree under `.worktrees/`, and a draft PR to `main`. The owner merges. Only small fixes go directly to `main`, and only when the owner agrees.

## What milestone 6 added

Read each public declaration in the source before you use it. This table is a map, not a contract.

| Area | What exists now |
|---|---|
| Momentum | `VelocityWindow` and `MomentumCurve` (`Momentum.swift`); `TouchOutput.momentum` and the stop mark in `TouchInterpreter`; `TouchFlow` and `FrameTicker` |
| Scroll events | `ScrollEventValues`: phases, `ScrollRounder`, `timestamp(uptime:)` and `windowlessLocation(windowPoint:primaryHeight:)`; `GestureTarget`; `PanelTouchSink` |
| Slider | `core.slider` (`SliderWidget`, `SliderGesture`, `SliderLift`, `ActionChain`); `SliderConfig` and `SliderMath`; `Action.level`, layout only |
| Volume | `VolumeService` with `CoreAudioOutput`; topic `core.volume` |
| Edge brightness | `EdgeBrightnessService` with `IOAVConnector` (private `IOAVService` through `dlsym`); `DDCPacket`, `AVServiceMatch`, `LevelThrottle`; topic `core.edge-brightness`; VCP `0x10` only |
| Dashboard switch | `DashboardPanelPlan`; the first menu row "Dashboard" (`MenuSwitchRow`, `PillSwitch`); the state stays after a restart |
| Touch Other Apps | `TouchGate` rules `otherApp` and `dashboardOn`; `WindowPick`; `OtherAppSink`; `OtherAppSystem` (`postToPid`, Accessibility); menu item "Experimental: Touch Other Apps", off by default |

## The owner's set-up, outside the repo

- The app runs from `build/Ledge.app` of the main checkout, built from `040c9f8` with `CODESIGN_IDENTITY="Ledge Signing" make app`. `~/.local/bin/ledgectl` links into it.
- `~/.config/ledge/layout.json` has two pages:
  - `Main`: system graph, pet, sessions, usage, calendar, YouTube Music web tile and six buttons.
  - `Weather & focus`: weather and timer tiles, a vertical volume slider at column 5 and a vertical Edge brightness slider at column 6, both 1×2.
- The touch scroll test tile and its page are deleted. To test scroll or momentum again, add a `core.web` tile with a long local `file://` page.
- The app that runs belongs to the owner. Ask before you stop it or replace it.

## Open items

From milestone 6:

- The full work day with the sliders and momentum (M6 spec §18).
- These checks of the README "Manual panel checklist": headphones, sleep and wake, unplug and replug, VoiceOver, and Accessibility removal.
- Sideways scroll in web tiles. The owner parked it on 2026-12-12. A sideways swipe still changes the page. The options were a setting for each tile, a question to the page at touch-down, or scroll in all web tiles.
- Touch Other Apps sends scroll events with the timestamp 0. On the panel, this stopped the WebKit spring-back after a fling. The owner saw no fault in Safari, so it is not changed.
- Small items that the final review left: `displayChanged()` runs at each screen change, also when the Edge does not change. A tap in the 150 ms after a brightness drag can show the old value for a moment.

From earlier milestones:

- M5: a full work day, one night through midnight, weather offline and after a wake, the calendar highlight bar, the case with no calendar permission, and the `calendars` filter.
- Unlock: sleep and wake, unplug and replug, and a display change while the Edge is unlocked.

Parked:

- Edge screen off with VCP `0xD6`: it needs a spike first (design §14.1).
- A restart of the owner's tmux server. One server started in a worktree that no longer exists. Do not touch it without the owner's word.

## Rules to remember

- Ask before each commit and each push. Push `alan/design-docs` only with the owner's word.
- The implementers cannot commit. The lead runs the full `swift test` and commits with explicit paths.
- Read logs with `/usr/bin/log`, because zsh has a `log` builtin.
- Before you remove a worktree, check that no tmux server, pane or shell has its working folder in it.
