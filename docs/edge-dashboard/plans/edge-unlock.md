# Unlock Edge — Implementation Plan

**Goal:** A menu bar check item **Unlock Edge** puts the panel on one Space of the Edge. A touch
on a Space without the panel does nothing.

**Spec:** `docs/edge-dashboard/specs/edge-unlock.md` on `alan/design-docs`.

**Code location:** the worktree `.worktrees/edge-unlock`, branch `alan/edge-unlock`, from `main`.

## Constraints

- All constraints of milestones 1 to 4 stay: Swift 6, `.macOS(.v15)`, Swift Testing, zero build
  warnings, no third-party packages.
- The panel never becomes key or main, in both states.
- TDD for `EdgeCore`: write the test, run it, record the failure, then write the code.
- The AppKit glue has no automatic tests. The hardware check covers it.
- The implementer does not commit and does not run `make app`.

## Task 1: The drop rule (EdgeCore)

**Files:** `Sources/EdgeCore/TouchGate.swift`, `Tests/EdgeCoreTests/TouchGateTests.swift`.

1. Add the tests of spec §5 to `TouchGateTests`. Run `swift test --filter TouchGateTests`. Record
   the compile failure.
2. Add the two fields to `SessionConditions`, with no rule:
   ```swift
   public var edgeUnlocked = false
   public var panelSpaceVisible = true
   ```
   Add both to the memberwise `init`, with these defaults. Run the tests again. Record the failed
   expectations.
3. In `TouchGate.current`, after the sleep check, return `.drop` when `edgeUnlocked` is `true` and
   `panelSpaceVisible` is `false`. Run all tests.

## Task 2: The panel (EdgeShell)

**File:** `Sources/EdgeShell/DashboardPanel.swift`.

- `static let allSpaces: NSWindow.CollectionBehavior` and `static let oneSpace`, as spec §4.2.
- `var joinsAllSpaces: Bool { get }`, from `collectionBehavior`.
- `func setJoinsAllSpaces(_ all: Bool)`: sets the behaviour. If the panel is ordered in, a change to
  one Space orders it out and in again, and a change to all Spaces orders it to the front.
- `var isShownOnScreen: Bool { get }`, from `occlusionState.contains(.visible)`.
- `attach(to:)`: sets the frame always. Orders to the front when `joinsAllSpaces` is `true` or
  the panel is not visible.

## Task 3: The state (EdgeShell)

**File:** `Sources/EdgeShell/DisplayManager.swift`.

- `static let unlockedKey = "unlockEdge"`.
- `var unlocked: Bool { get set }`: reads and writes the key. The setter calls
  `panel.setJoinsAllSpaces(!newValue)` and logs `unlocked=…` in the `display` category.
- `start()` applies the saved state before the first `refresh()`.

## Task 4: The menu item (EdgeShell)

**File:** `Sources/EdgeShell/StatusItemController.swift`.

- After the **Display** submenu, a check item **Unlock Edge**. Its state comes from
  `displayManager.unlocked`. The action `toggleUnlock()` turns it over.

## Task 5: The touch inputs (EdgeShell)

**File:** `Sources/EdgeShell/TouchInjector.swift`.

- In `handle(_:)`, set `edgeUnlocked = !panel.joinsAllSpaces` and
  `panelSpaceVisible = panel.isShownOnScreen` on the conditions, next to `panelOnEdge`.
- At a new touch while unlocked, log `space visible=… active=…` with `isOnActiveSpace` as the second
  value.

## Task 6: The README

**File:** `README.md`.

- The intro: the panel is on all Spaces unless **Unlock Edge** is on.
- A section "Unlock the Edge": the steps, and "Displays have separate Spaces" must be on.
- The menu list: the new item.
- The touch drop list: a Space without the panel.
- The manual checklist: the checks of spec §6.

## Done when

`swift build` gives no warnings, `swift test` passes, and the lead has the report with the
**[verify]** items for the hardware check.
