# Idle Mode — Deviations

- 2026-12-23, Task 2: The grid test is in the new file `IdleGridTests.swift`. The planned `idleKeepsPageAndLayout` test is
  gone, because no idle code could make it fail.
- 2026-12-23, Task 4: The quit does not await the `weatherApply` chain. A slow request could use up the 2 s quit limit
  and lose the last state save. A queued start checks `isTerminating` instead.
- 2026-12-23, Task 4: The idle text is in `guides/dashboard.md`, with a link in the README.
- 2026-12-23, Task 4: The poll runs in each state, and it corrects the touch gate (final review).
- Open: the decision which feeds run is in `AppDelegate`, with no automatic test.
