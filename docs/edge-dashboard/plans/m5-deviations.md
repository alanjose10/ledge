# Milestone 5: Day at a Glance — Deviations and Hardware Results

Plan: `m5-day-at-a-glance.md`. Spec: `../specs/m5-day-at-a-glance.md`. Code on the branch `alan/m5-day-at-a-glance`, commits `6a47d7e` to `53ce8c1`, and the README in `7f7e447`.

## Deviations from the spec and the plan

| Area | Spec or plan | As built | Why |
|---|---|---|---|
| Rain chance (Task 7b, `58c6cb3`) | Today's largest rain chance (daily field) | The largest hourly chance from now to the next local midnight | Owner decision, 2026-12-11. The tile showed 88 % while the sky was clear. The forecast request now asks for `precipitation_probability` by hour. |
| Calendar menu item (Task 8, `79459b5`) | The menu item opens the Calendars pane | The item asks for access if it is not decided, and opens System Settings only after a denial | A prompt that was not shown cannot be answered in Settings. The settings URL stays a `[verify]` item. |
| Calendar prompt (Task 8, `dfffdd8`) | The app asks once at the first start | The service asks when it starts and access is not decided. The label "No calendar access" can show while the first prompt is open. | One prompt path for the service and the menu. The flash is short and happens once for each install. |
| Calendar service and layout (Task 8, `dfffdd8`) | Silent | The service keeps running when a later layout drops the calendar tile | The topic is private and in memory, so it has no effect without a tile. Cost: one idle EventKit observer. |
| Calendar service API (Task 8, `dfffdd8`) | Synchronous `refresh` (plan) | `refresh()` is `async`, with `stop()` and `didWake()` | Tests await the publish. |
| Change bursts (Task 8, `79459b5`) | Publish at each `EKEventStoreChanged` | The service coalesces bursts: one refresh runs, and at most one more waits. Nothing waits a fixed time. | A sync can send many notifications at once. |
| Layout helper (Task 8, ruling R13) | `containsWidget` | `CalendarToday.isWanted(by:)` on `widgets(ofType:)` | One helper lists the widgets of a type for weather, timer and calendar. |
| `calendars` config (Task 7, ruling R4) | Not stated for all-day items | The list filters timed events and all-day items | Spec 5.4: each tile applies its own config. |
| Empty `calendars` list (Task 7) | Not stated | A config error: the tile is an error tile | An empty list would show nothing and hide the cause. |
| Timer tile, 1×1 (Task 10, `782a370`) | The time that is left only | The time in a progress ring | The ring reads well in the snapshot and costs no space. Removal is one line. The owner sees it at the timer check. |
| Press tracking (Task 10, ruling R10) | Not stated | One shared type in `EdgeWidgets` serves the button and the timer tile | One hold rule, no copy of the code. The button behaviour and its snapshot did not change. |
| Timer `Display.progress` (ruling R9) | Not stated | Elapsed over duration, clamped to 0...1 | One exact rule for the tests. |
| Unknown timer id (Task 11, `53ce8c1`) | A fixed cause | The cause is `no timer`, at run time, with no crash | Spec 5.7 asks for a fixed cause. |
| Notify after a reload (Task 11, `53ce8c1`) | An end more than 10 s late sends nothing | A later apply (a reload) sends a notification for an end that is 10 s late or less. Only the first apply after a start is silent. | A missed alarm is worse than a late one. |
| Clock change (Task 11, `53ce8c1`) | Not stated | An `NSSystemClockDidChange` observer calls `check()`. It is separate from the wake observer. | A clock change moves the end time against the wall clock. R12 stays as it is. |
| Backward clock (Task 9, `45e0065`) | Not stated | A paused timer stays readable when the clock moves back: the time that is left is clamped to the duration. A bad duration gives idle. | Review finding: the left time could exceed the duration. |
| Timer tick (Task 10, `275a26a`) | Not stated | The ticks fall on whole seconds before `endsAt`. The finished caption uses the primary color. | The duration is a whole number of minutes. The first version had low contrast. |
| Finished state (Task 11) | Not stated | The service publishes `finished` within about 1 s of `endsAt`. The tile shows running 0:00 until then. | A wall-clock timer in the service, with a 1 s limit. |
| App Nap (Task 11, `53ce8c1`) | Hold an activity only if App Nap delays the timer | The service holds the activity while any timer runs | The 1 s end needs it more than a check can prove. Cost: a held activity during a timer. The `[verify]` stays open. |
| Host topics (Task 1, `6a47d7e`) | `StateStore` private topics | A `publicRevision` counter in `StateStore`, so a change to a private topic causes no `state.json` write | R14. |
| Weather retry (Task 5, `9fb4bd4`) | Retry after a failure | The wake clears the failures, so a wake after an outage gets a retry. A city that was not found is geocoded once. The resource timeout is 15 s. | Review findings of Task 5. |
| Out-of-range numbers (Task 3, `0594cad`) | Not stated | A value that is not finite, or outside the range of `Int`, counts as absent | A trap on `Int(...)`. |
| Weather layout (Task 4, `74013e2`) | Not stated | `Package.swift` excludes the snapshot fixture folder | No build warnings. |
| Calendar snapshot (Task 7, `c474d0c`) | Not stated | The sample times use `Date()`, so the sample can run past midnight | Known limit of the snapshot. It is not a product defect. |

## Deferred minor items

None of these changes a result. A final fix wave can take them.

- Task 1: an unused default `includePrivate` on `sortedEntries`. No test that `hostTopicsReadOnly` keeps `list` and `subscribe` open under `weather.` and `timer.`. No test that a private removal or expiry skips an `includePrivate:false` subscriber.
- Task 2: `WeatherCity.topic` and `WeatherConfig.city` force-unwrap `Topic`, so a hand-built bad key crashes. No tests at the accept boundaries (city 100, key 120), for the sort, or for a padded country. The WMO test covers 4 of 11 rows, and symbol and word are two switches. `list` computes the key again; a `key` property on `WeatherConfig` keeps one rule.
- Task 3: the latitude can print in exponent form. The `+` is not encoded in the query. No test for `null` in `current`. The city name has no bound in `OpenMeteo.value`.
- Task 4: a future `updatedAt` never goes stale. The `isDay` parse is written twice. The tile makes a `DateFormatter` for each call.
- Task 6: no test for the all-day sort, a missing color, or a multi-day all-day item.
- Task 7: a `DateFormatter` for each row. `prefix(100)` comes before the calendar filter. No non-Home all-day sample in the snapshot.
- Task 7b: no 0...100 clamp in the parser (the tile clamps). No spring-forward test for the hours. A stale field in the inline fixture of `WeatherServiceTests`.
- Task 8: the time zone change and all-day events are not verified. No test of the midnight refresh in the service.
- Task 11: test that bad saved topics are deleted; test two timers (earliest alarm, nap guard held); a `commit(changed:labels:)` helper; a shared test epoch; a `wallTime` test.

## Hardware checks

The owner ran these checks on the Edge (spec §7). Results of 2026-12-11. Merged as PR #8 (`0d3cfe4`).

| Check | Result |
|---|---|
| Weather tile at 1×1, 2×1 and 2×2, and °F with `"units": "fahrenheit"` | Partly passed, 2026-12-11. The owner saw the three tiles (large, 2×1 °F, 1×1): "looks nice". Open: the explicit °F and 2×2 check. |
| No network for 20 minutes shows "Updated HH:MM"; a wake refreshes at once | Open. Run it at the full-day check. |
| A new event in Calendar shows in a few seconds; an event in progress has the highlight bar and goes away at its end; an all-day event shows in the top line | Passed, 2026-12-11 (prompt and events). Open: the highlight bar, the end of an event and the all-day line. |
| `calendars` set to one calendar hides the events of the others | Open. No result. |
| Calendar access removed: "No calendar access" shows, and the menu item shows | Open. No result. |
| `edgectl state get calendar.today` fails, and `state.json` has no calendar data | Open. No result. |
| Timer: a tap starts, pauses and continues; a hold resets | Passed, 2026-12-11 (tap, pause, hold reset). |
| Timer time is correct after a page change and after a restart of the app | Passed for a restart, 2026-12-11: one running timer came back with the same `endsAt`. Open: the page change. |
| Timer end: the tile pulses and one notification with a sound shows; without the permission only the tile pulses | Passed, 2026-12-11: the end notification and its permission. Open: the case without permission. |
| A 2-minute timer with another app in front: the notification comes in 2 s or less after the end | Passed, 2026-12-11: the timer ended on time in the background (App Nap). |
| The 1×1 timer ring (owner look) | Open. No result. |
| Settings URL for the Calendars pane `[verify]`; grant of access while the app runs `[verify]` | Open. No result. |
| A full work day with the three tiles (the done rule of milestone 5) | Open. Not run (spec §8). |

Open after the merge: the full work day, one night through midnight, and the weather offline and wake check.
