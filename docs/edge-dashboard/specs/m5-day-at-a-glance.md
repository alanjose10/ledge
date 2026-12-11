# Edge Dashboard, Milestone 5: Day at a Glance — Design

Status: Merged 2026-12-11 (PR #8). Owner hardware checks passed; the full day and midnight checks are open. Approved by the owner, 2026-12-11. This document is the design of milestone 5 in §14 of
`design.md`. Its source is the talk with the owner on 2026-12-11. Items that the lead
decided without the owner have the mark **[call]**. Items that need a check on the real
system have the mark **[verify]**.

## 1. Intent

The owner looks at the Xeneon Edge and sees the day: the weather, the events that are
left today, and a countdown for a focus block. After milestone 5, three new built-in
tiles show this data with no script and no account.

The owner wants it simple: no call links, no location permission, no setup other than
`layout.json`.

## 2. Goals, non-goals, anti-goals

### Goals

- A weather tile shows the weather of one city from Open-Meteo. The content grows with
  the tile size.
- A calendar tile shows the events from now to midnight from macOS Calendar.
- A timer tile counts down a fixed time. A tap starts, pauses and continues it. A hold
  resets it.
- A timer continues over a page change and a restart. At its end the tile pulses and macOS
  shows one notification with a sound.
- Each tile follows a StateStore topic. A script can read the weather and timer values,
  but not the calendar values.

### Non-goals

- Call links, and a tap action on the calendar or the weather tile.
- CoreLocation. The desk does not move, so the config gives the city.
- A stopwatch, repeated focus and break cycles, and timers set from a script.
- A `shortcut` action. It exists already (§9.2 of `design.md`).

### Anti-goals

The design fails, also if it works in other respects, when one of these occurs:

- A timer stops or resets at a page change or at a restart of the app.
- A request to Open-Meteo carries more than the city name (geocoding, once) or the
  position of the city (forecast).
- A log above the debug level holds an event title, a calendar name or the city.
- A local process without the Calendar permission reads the calendar through the app.
  The private-topic rule of 5.3 prevents this.
- Private mode sends a network request, reads the calendar or shows a permission prompt.

## 3. Constraints

- Open-Meteo has a forecast API and a geocoding API, free, with no account and no key.
- EventKit on macOS 14 and later has full access to events as a separate grant. The app
  needs `NSCalendarsFullAccessUsageDescription` in `Info.plist`.
- UserNotifications needs its own permission. The app is an agent (`LSUIElement`) and is
  never active. **[verify]** macOS shows the prompt and the banner for it.
- macOS can put an agent app that is never active into App Nap. Timers can then fire late.
  The timer service must end a timer and send its notification on time. It schedules a
  wall-clock timer for the end time. If App Nap delays it, the service holds a
  `ProcessInfo` activity while a timer runs **[verify]**.
- A widget view exists only while its page shows (§8.2 of `design.md`). Data that must
  continue lives in a service.
- `StateStore` writes `state.json` at most 1 s after a change, and loads it at start.
- Topic segments are `[a-z0-9_-]+`, at most 128 characters in total (§9.1).
- No third-party packages. No automatic test uses EventKit, notifications or the network.

## 4. Approaches

The talk compared three approaches.

**A. One service for each source, which publishes to topics (picked by the owner).** A
service in `EdgeServices` gets the data and publishes it to StateStore topics. Each tile
follows its topic with `TopicObserver`, as `core.now-playing` and `core.usage` do. This
is the pattern that exists, and scripts can read the values.

**B. Each tile gets its own data.** Tiles exist only on the current page. A timer then
stops, and the weather loads again, at each page change. B does not meet the goals.

**C. Typed services in `WidgetContext`.** Each tile calls a typed service directly. This
is a second pattern next to the topics, and scripts cannot read the values.

The owner picked A on 2026-12-11.

## 5. Architecture

```
Open-Meteo ──HTTPS──▶ WeatherService  ──▶ weather.<city key>   ──▶ core.weather
EventKit ───────────▶ CalendarService ──▶ calendar.today       ──▶ core.calendar
core.timer ─timer action─▶ ActionRunner ─▶ TimerService ─▶ timer.<widget id> ─▶ core.timer
                                                       └─▶ UserNotifications
validated layout ──▶ WeatherService (cities), TimerService (timers)
```

All three services are in `EdgeServices`. The parsers, the filters and the state machine
are pure and in `EdgeCore`. The tile type names are `core.weather`, `core.calendar` and
`core.timer` **[call]**: the host makes their data, as for `core.now-playing`.

Topics **[call]**: `weather.<city key>`, `calendar.today`, `timer.<widget id>`.

The socket refuses `publish` and `delete` under `weather.` and `timer.`, as it does under
`claude.` **[call]**. A script value must not replace the value of a host service, and
the timer topic is the saved state of the timer. Scripts can still `get`, `list` and
`subscribe` there. The `calendar.` prefix is private (5.3).

### 5.1 `WeatherService`

- **Cities.** The service learns the cities from the validated layout **[call]**. It
  takes the `city` and `country` of each `core.weather` widget on all pages, and skips a widget with a
  problem. A pure function in `EdgeCore` makes the list, so a test can cover it.
- **City key.** Join the city and the `country`, if set, with a space. Lowercase the text.
  Change each group of characters outside `a-z0-9` into one `-`. Remove a `-` at the start
  and at the end **[call]**. `"New York"` gives `weather.new-york`, and `"London"` with
  `"CA"` gives `weather.london-ca`. Two configs with the same key share one topic. An empty key is a
  config error.
- **Position.** The Open-Meteo geocoding API turns the city into latitude and longitude
  once. The service asks for several results with the city name only. With `country`, it
  takes the first result whose country name or ISO code matches. Without `country`, it
  takes the first result **[call]**. It keeps the position in the topic value, so
  `state.json` keeps it over a restart **[call]**. No new file is necessary.
- **Forecast.** One forecast request for each city. It asks for the current temperature,
  weather code and day flag; the hourly temperature, code and day flag; today's
  high and low; and the hourly rain chance **[verify]** the exact field names.
- **Units.** The service always asks for °C. The tile changes to °F **[call]**, so two
  tiles in different units can share one city topic.
- **Refresh.** Each 15 minutes, and at once after the Mac wakes. The app tells the
  service at `NSWorkspace.didWakeNotification`. A new city in the layout gets a request at
  once. A city that is no longer in the layout loses its topic **[call]**.
- **Failure.** A failed request keeps the last value and its `updatedAt`. A city that the
  geocoding API does not find gives a value with `"problem": "not-found"` **[call]**.
- **Network.** Only the city name (geocoding, once) and the position (forecast) go to
  Open-Meteo.

Value of `weather.<city key>` (temperatures in °C, dates in seconds since 1970):

```json
{ "city": "London", "latitude": 51.51, "longitude": -0.13, "updatedAt": 1797000000,
  "now": { "temperature": 11.4, "code": 3, "isDay": true },
  "today": { "high": 13.0, "low": 7.2, "rainChance": 40 },
  "hours": [ { "at": 1797003600, "temperature": 11.0, "code": 61, "isDay": true } ] }
```

For a city that the geocoding API does not find:
`{ "city": "Atlantis", "problem": "not-found" }`.

### 5.2 `core.weather`

Sizes: any **[call]**. Config: `city` (necessary), `country` (a country name or an ISO
code, for a city name that several countries have) **[call]**, `units` (`celsius` or
`fahrenheit`; default `celsius`).

```json
{ "id": "weather", "type": "core.weather", "frame": [0, 2, 2, 2],
  "config": { "city": "London", "country": "GB", "units": "fahrenheit" } }
```

| Frame | Content |
|---|---|
| 1 column | Icon and the temperature now |
| 2 or more columns, 1 row | Also the condition word, and today's high and low |
| 2 or more columns, 2 or more rows | Also the city, the rain chance, and the next 6 hours (hour, icon, temperature) |

- A pure map in `EdgeCore` turns a WMO weather code and the day flag into an SF Symbol and
  a condition word.
- The rain chance is the largest hourly chance from now to the next local midnight, so it is the chance for the rest of today. This is the decision of the owner.
  The next 6 hours start at the
  next full hour.
- When `updatedAt` is older than 20 minutes, the tile shows "Updated HH:MM" in dim text
  **[call]**: one refresh of 15 minutes plus a margin.
- When `updatedAt` is older than 3 hours, or the topic has no value, the tile shows "No
  weather data".
- A value with `"problem": "not-found"` shows "City not found" **[call]**.
- A tap does nothing.

### 5.3 `CalendarService`

- Reads all calendars of macOS Calendar with EventKit.
- Publishes `calendar.today` at once on `EKEventStoreChanged`, and each minute.
- A pure filter in `EdgeCore` selects the events: each event that ends after now and starts
  before the next midnight. An event in progress stays until it ends. All-day events go
  into a separate list.
- The filter hides an event that the owner declined (the participant status of the
  current user is declined), and a cancelled event **[call]**.
- The topic holds the events of all calendars, with the title and the color of the
  calendar. Each tile applies its own `calendars` config **[call]**, because one topic
  serves all tiles.
- Without full access, the service publishes `{ "permission": "denied" }`, as
  `core.now-playing` does for its permission.
- **Private topic.** Calendar data is private. `StateStore` gets a private-topic rule for
  `calendar.today` and its prefix. A private topic is in memory only and never goes into
  `state.json`. The socket refuses `get`, `subscribe`, `publish` and `delete` for it.
  `list` and a wider `subscribe` pattern skip it.

Value of `calendar.today` (dates in seconds since 1970, events sorted by start):

```json
{ "allDay": [ { "title": "Holiday", "calendar": "Home", "color": "#FF9F0A" } ],
  "events": [ { "title": "Standup", "calendar": "Work", "color": "#0A84FF",
                "start": 1796983200, "end": 1796984100 } ] }
```

### 5.4 `core.calendar`

Sizes: at least 2×2. Config: `calendars` (a list of calendar titles; default: all
calendars). A title matches each calendar with that title. An empty list is a config error, so the tile is an error tile.

```json
{ "id": "today", "type": "core.calendar", "frame": [12, 0, 4, 4],
  "config": { "calendars": ["Work", "Home"] } }
```

- All-day events are one small line at the top, as "Holiday · Sam's birthday", not rows.
- Each row has a thin bar in the color of the calendar, the start and end time, and the
  title.
- The row of an event in progress also has a highlight bar from `WidgetTheme`, because
  §10.9 of `design.md` forbids the system accent color.
- The tile shows as many rows as fit, then "+N more". With no events it shows "Nothing
  left today".
- With `"permission": "denied"`, or with no topic value, it shows "No calendar access".
- A tap does nothing.

### 5.5 `TimerService` and `TimerState`

- **Timers.** The service learns each `core.timer` widget and its `minutes` from the
  validated layout **[call]**, as the weather service learns the cities. It needs the
  duration for the first start.
- **State machine.** `TimerState` in `EdgeCore` is pure and takes an injected clock.
  States: idle, running, paused, finished.

| State | `toggle` | `reset` | End time reached |
|---|---|---|---|
| idle | running | idle | — |
| running | paused | idle | finished |
| paused | running | idle | — |
| finished | idle | idle | — |

- **Wall clock.** A timer in the running state stores its end time, not a count. After a
  sleep, a wake or a restart, the service compares the end time with the clock.
- **Persistence.** The topic value is the saved state. `state.json` keeps it over a
  restart. Idle means no topic.
- **Restart and sleep.** An end time that passes while the app does not run, or while the
  Mac sleeps, gives a finished timer. The tile pulses. The first apply after a start sends no
  notification **[call]**, because it comes late. A later apply (a reload) sends one for an end that is 10 s late or less, because a missed alarm is worse than a late one.
- **Layout change.** A timer keeps its state while a `core.timer` with its id is in the
  layout, also when that widget has a layout problem (overlap, out of the grid, bad
  config). Only a valid change of `minutes` resets it. A timer whose id leaves the layout
  loses its topic **[call]**.
- **End.** At the end time the service sets finished and sends one notification with a
  sound. The notification has the label of the timer.

Value of `timer.<widget id>`:

```json
{ "state": "running", "duration": 1500, "endsAt": 1797001500 }
{ "state": "paused", "duration": 1500, "left": 840 }
{ "state": "finished", "duration": 1500, "endedAt": 1797001500 }
```

### 5.6 `core.timer`

Sizes: any **[call]**. Config: `label` (default `"Timer"`), `minutes` (default 25, 1 to
1440) **[call]**. Several timers are several tiles. The widget `id` must be a valid topic
segment, else the tile is an error tile **[call]**.

```json
{ "id": "focus", "type": "core.timer", "frame": [2, 2, 2, 1],
  "config": { "label": "Focus", "minutes": 25 } }
```

- 1×1 shows the time that is left, in a progress ring. 2×1 or larger also shows the label and a progress
  bar.
- With no topic value, the tile shows idle with the full `minutes`.
- A tap sends `toggle`. A tap on a finished timer thus resets it.
- A hold of 0.5 s sends `reset` at any time, by the hold rule of milestone 4. The release
  after the hold sends nothing.
- A finished timer pulses in a fixed state color of `WidgetTheme` **[call]**: the config
  has no color field. It pulses until a tap or a hold resets it **[call]**, because the
  owner can be away from the desk at the end.

### 5.7 The `timer` action kind and the origin rule

New action kind **[call]**:

```json
{ "kind": "timer", "id": "focus", "op": "toggle" }
```

- `op` is `toggle` or `reset`. `id` is the widget id of a `core.timer`.
- The tile sends it through `WidgetContext.actions`, so its origin is `.layout`.
  `ActionRunner` gives it to `TimerService` through a protocol, so tests use a fake.
- The socket cannot run it: the origin rule of §9.3 of `design.md` stays.
- A `core.button` can also send it, because its origin is `.layout`. An `id` with no timer
  fails at run time with the fixed cause `no timer`. It does not crash **[call]**.

### 5.8 Permissions and the menu bar item

- **Calendar.** At the first start with a `core.calendar` in the layout and access not
  decided, the app asks for full access to events once **[call]**. While access is not
  full and the layout has a calendar tile, the menu has "Grant Calendar Access…". It
  opens the Calendars pane of Privacy & Security **[verify]** the settings URL. The menu item asks for the access if the owner did not decide yet. It opens the pane only after a denial.
- **Notifications.** The app asks for the notification permission (alert and sound) at
  the first start of a timer **[call]**, so the prompt has a clear cause. Without the
  permission only the tile pulses. No menu item exists for it **[call]**: the timer still
  works.

### 5.9 Private mode

In private mode (`EDGE_DASHBOARD_HOME`) **[call]**:

- The weather service sends no request. The calendar service does not start. The tiles
  show "No weather data" and "No calendar access".
- The app sends no notification and shows no prompt. Timers and the `timer` action work.
- `LaunchMode` gets a flag for each of the three. The snapshot tests use sample topics.

### 5.10 Logs

New log categories `weather`, `calendar` and `timer` **[call]**. Logs contain request
results, permission states, counts and timer state changes. They never contain event
titles, calendar names or the city above the debug level.

## 6. Tests

- Open-Meteo parsers: recorded forecast and geocoding replies, no result, absent fields.
- The WMO map, by day and by night, and an unknown code. The city key rule and the city
  list from a validated layout.
- The calendar filter: now to midnight, an event in progress, an event that ended, an
  event that crosses midnight, all-day events, a declined and a cancelled event, and the
  `calendars` config.
- The private-topic rule: no write to `state.json`; the socket refuses each op on it;
  `list` and a wide `subscribe` skip it.
- The geocoding pick: with and without `country`, and with no match.
- The overflow count of the calendar tile for each row count.
- `TimerState` with an injected clock: each line of the table in 5.5, an end in a sleep,
  a restart after the end time, a change of `minutes`, and a widget with a layout problem.
- The bounds of the value parser of each tile: absent fields, wrong types, long lists and
  long text.
- `Action` decode of `timer`; the socket gets `forbidden` for it. The socket gets
  `reserved_topic` for `publish` and `delete` under `weather.` and `timer.`, as under `claude.`.
- `SnapshotTests.sampleState` gets sample `weather.<city key>`, `calendar.today` and
  `timer.<widget id>` values.
- EventKit, notifications and network requests get manual checks only.

## 7. Manual checks on the Edge

Add these to the manual checklist in the README:

- The weather tile shows the correct content at 1×1, 2×1 and 2×2, and °F with
  `"units": "fahrenheit"`.
- With no network for 20 minutes, the tile shows "Updated HH:MM". After a wake it
  refreshes at once.
- A new event in Calendar shows in a few seconds. An event in progress has the highlight
  bar and goes away at its end. An all-day event shows in the top line.
- With `calendars` set to one calendar, the events of other calendars go away.
- Remove Calendar access. The tile shows "No calendar access", and the menu item shows.
- `edgectl state get calendar.today` fails, and `state.json` has no calendar data.
- Tap a timer to start, pause and continue it. Hold it to reset it.
- After a page change or a restart of the app, the time of a timer is correct.
- At the end, the tile pulses and one notification with a sound shows. Without the
  permission, only the tile pulses.
- Start a 2-minute timer. Put a different app in front and do not touch the dashboard.
  The notification comes in 2 seconds or less after the end.

## 8. Done when

All the manual checks pass on the Edge, and the three tiles run for a full work day on
the Edge.

## 9. Changes to `design.md`

- §2: remove "Calendar, timer" from the non-goals of version 1.
- §5, §5.1: the three services. §5.2: `NSCalendarsFullAccessUsageDescription`.
- §6.5: "Grant Calendar Access…". §9.1: the refused prefixes and the private-topic rule.
- §9.2: the `timer` row.
- §10: sections for the three tiles. §12: the three log categories. §13: the new tests.
- §14: milestone 5 as built.
- §14.1: remove the Weather and Timer items. The call links stay there as a later
  improvement (done on 2026-12-11).

## 10. Left to the builder

- Internal type names and the file layout in each target.
- The names of the `LaunchMode` flags.
- The look of each tile and of the timer pulse. The time formats.
- The caps of each value parser (list lengths, text lengths).
- The Open-Meteo request fields, after a check of the API pages.
- The retry after a failed request, also when the network is not ready after a wake.
- The text of the notification. The fallback symbol and word for an unknown WMO code.
- How the timer tile finds the hold time, if the rules of 5.6 hold. The press logic of
  `core.button` is an option.

## 11. Decision log

- 2026-12-11: Scope is three built-in tiles: weather, calendar, timer. Shortcuts is out,
  because the `shortcut` action exists already.
- 2026-12-11: The owner picked approach A, one service for each source that publishes to
  topics, over B (each tile gets its own data) and C (typed services in the context).
- 2026-12-11: The owner set the content of each tile, as in 5.2, 5.4 and 5.6: the
  calendar has no links, the weather has no CoreLocation, and the timer runs on the wall
  clock in the service.
- 2026-12-11: Builder check, owner decisions: calendar data is private (in memory only, no
  socket access, not in `state.json`); call links stay in §14.1 of `design.md` as a later
  improvement.
- 2026-12-11: Calls of the lead, for the owner to check: the topic names; the weather
  service learns the cities from the layout; the `timer` action kind with origin
  `.layout` only; private mode; the log rule; the test list. After the builder check: the
  `country` field, the timer rule for layout changes, the end in a sleep, and no declined
  or cancelled events.
- 2026-12-11: The owner approved this design.
- 2026-12-11: Plan check, calls of the lead. `publish` and `delete` under `weather.` and
  `timer.` give `reserved_topic`, as under `claude.`, so scripts see one code for each host
  prefix. Private topics give `forbidden` with `private topic`. The socket `timer` action
  stays `forbidden`. A timer end found more than 10 s late sends no notification. A widget
  descriptor gets a `checkID` check, so the error tile and `edgectl layout problems` agree
  on a bad timer id.
- 2026-12-11: The rain chance of the weather tile is the largest chance for the rest of today, not for the whole day (owner). The forecast request asks for the hourly rain chance, and the service takes the maximum from now to the next local midnight (5.1, 5.2).
- 2026-12-11: The menu item "Grant Calendar Access…" asks for the access if it is not decided, and opens System Settings only after a denial (5.8). The first prompt comes from the service at its start.
- 2026-12-11: The 1×1 timer tile shows a progress ring with the time. This is a call of the lead, because it reads well and costs no space. The owner sees it at the timer check (5.6).
- 2026-12-11: An empty `calendars` list is a config error (5.4). The `timer` action with an unknown id fails at run time with the cause `no timer` (5.7).
- 2026-12-11: A later apply of the timer roster (a reload) sends the notification for an end that is 10 s late or less. Only the first apply after a start stays silent (5.5). A missed alarm is worse than a late one.
- 2026-12-11: The timer service keeps the App Nap activity while a timer runs (3). The `[verify]` stays open for the owner check.
- 2026-12-11: Milestone 5 is built. The deviations are in `../plans/m5-deviations.md`.
- 2026-12-11: App Nap ruling. The 2-minute background check passed with the activity held. The activity stays.
