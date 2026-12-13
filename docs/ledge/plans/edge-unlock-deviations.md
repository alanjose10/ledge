# Unlock Edge — Deviations

Departures of the implementation from `edge-unlock.md` (plan) and the spec.

- 2026-12-11: Task 4. The menu action is `toggleUnlocked()`, not `toggleUnlock()`. The name agrees
  with the property `DisplayManager.unlocked`.
- 2026-12-11: Fix round 1 (review). When the target display changes while unlocked,
  `DisplayManager.refresh()` orders the panel out before the attach. Without this, the attach keeps
  a shown panel on its Space of the old display. The panel then orders in on the current Space of
  the new display **[verify]**. Spec §4.4 does not list this case.
