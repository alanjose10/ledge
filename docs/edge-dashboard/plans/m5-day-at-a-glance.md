# Milestone 5: Day at a Glance — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Three built-in tiles on the Xeneon Edge show the weather of one city, the events that are left today, and a focus timer.

**Architecture:** Each source has one service in `EdgeServices` that publishes to a StateStore topic, and each tile follows its topic with `TopicObserver`. `EdgeCore` gets the pure parts: the configs, the city key and the city list, the Open-Meteo parsers, the WMO map, the calendar filter, `TimerState`, the timer roster, the `timer` action and the private-topic rule. `EdgeWidgets` gets the three tiles. `EdgeShell` makes the services, sends them the layout and the wake, and adds the Calendar menu item.

**Tech Stack:** Swift 6 language mode, SwiftUI, AppKit, EventKit, UserNotifications, `URLSession`, Dispatch wall-clock timers, Swift Testing. No third-party packages.

**Spec:** `docs/edge-dashboard/specs/m5-day-at-a-glance.md` on `alan/design-docs` (approved; it controls this plan), and `docs/edge-dashboard/specs/design.md`.

**Code location:** the repository root, directly on `main` (the owner's rule until version 1). No feature branch and no pull request.

## Global Constraints

- All constraints of milestones 1 to 4 stay: tools version 6.0, `.macOS(.v15)`, no third-party packages, each public struct has a public memberwise `init`, no fixed pixel sizes in a widget, zero build warnings.
- The configs of `core.weather` and `core.timer` live in `EdgeCore`, because the services read them and `EdgeServices` does not import `EdgeWidgets`.
- Topics: `weather.<city key>`, `calendar.today`, `timer.<widget id>`. Segments are `[a-z0-9_-]+`, at most 128 characters in total.
- Only the city name (geocoding) and the position (forecast) go to Open-Meteo. The service always asks for °C.
- Calendar data is private: in memory only, never in `state.json`, never through the socket.
- Private mode (`EDGE_DASHBOARD_HOME`) sends no network request, does not read the calendar, sends no notification and shows no prompt. Timers and the `timer` action work.
- Logs: new categories `weather`, `calendar` and `timer`. No event title, calendar name or city above the debug level.
- No automatic test uses EventKit, notifications or the network.
- Build and test commands: `swift build`, `swift test`, `swift test --filter <Suite>`. Run `make app` only in a task with a hardware check, and only after the owner quits the app and agrees.
- Commit with `git add <explicit paths>`, then `git commit -m "<message>"`. The message is an imperative sentence with no prefix and no co-author line.
- Code comments only for a reason that is not obvious. Put one plain line above each test that says what it checks.
- `m5-deviations.md` means `.worktrees/design-docs/docs/edge-dashboard/plans/m5-deviations.md`. Each task that departs from this plan or the spec writes a dated line there. Task 12 commits it on `alan/design-docs`.

## Review Focus

1. **Midnight passes while the app runs, also on a day with a clock change.** Expected: after midnight the tile shows the new day, and the next midnight comes from `Calendar`, not from 86 400 s. Task 6 tests `nextMidnight` on 2026-03-29 in `Europe/London` and a `now` after midnight.
2. **A city name with accents or in a script other than Latin.** Expected: `"Zürich"` gives `weather.z-rich` and works. `"東京"` gives an empty key and a config error with a clear message, not a crash. The geocoding URL carries the original name, percent-encoded. Tasks 2 and 3 test both.
3. **An Open-Meteo reply with `null` in an array** (an hour with no temperature, a day with no rain chance). Expected: the parser skips that hour or leaves that field out, and the rest shows. Task 3 tests it.
4. **A layout file that does not load at start.** Expected: no timer stops and no weather topic goes away, because the services get no list. Tasks 7 and 11 test `apply(nil)`.
5. **Calendar access granted in System Settings while the app runs.** Expected: the tile shows events in 1 minute or less with no restart, and the menu item goes away. Task 8 makes a new `EKEventStore` at the change, and its manual check covers it.

---

### Task 1: Private topics and the host-only prefixes

**Files:**
- Modify: `Sources/EdgeCore/StateStore.swift`, `Sources/EdgeServices/StateService.swift` (`revisionAndSnapshot`), `Sources/EdgeServices/RequestHandler.swift` (`handle`, `subscribe`, `writableTopic`)
- Test: `Tests/EdgeCoreTests/StateStoreTests.swift`, `Tests/EdgeServicesTests/StateServiceTests.swift`, `Tests/EdgeServicesTests/RequestHandlerTests.swift`

**Interfaces:**
- Produces:
  - `StateStore.isPrivate(_ topic: Topic) -> Bool` (static): true for `calendar` and each topic under `calendar.`.
  - `StateStore.isPrivate(_ pattern: TopicPattern) -> Bool` (static): true for an exact private topic, and for a prefix that starts with `calendar.`.
  - `snapshot(includePrivate: Bool = true)`, `list(prefix: String?, includePrivate: Bool = true)`, `subscribe(_ pattern: TopicPattern, includePrivate: Bool = true)`. With `false`, private entries and changes are left out.
  - `init(now:initial:)` drops private entries from `initial`.
- Socket rules: `get`, `publish`, `delete` and `subscribe` of a private topic or pattern give `forbidden` with the message `private topic`. `list` and `subscribe("*")` use `includePrivate: false`. `publish` and `delete` under `weather.` and `timer.` give `reserved_topic` (`ErrorCode.reservedTopic`) with the messages `weather topics are read-only` and `timer topics are read-only`, as under `claude.` (spec §6). `get`, `list` and `subscribe` stay open there.

- [ ] **Step 1: Write the tests that fail:**
  - `StateStoreTests.privateTopicsLeaveSnapshot`: publish `calendar.today` and `a`. `snapshot(includePrivate: false)` holds only `a`. `list(prefix: nil, includePrivate: false)` holds only `a`.
  - `StateStoreTests.privateSubscriptionSkips`: `subscribe(.all, includePrivate: false)`, then publish `calendar.today` and `a`. The first event is `a`.
  - `StateStoreTests.privateInitialDropped`: `initial` with `calendar.today` gives `get == nil`.
  - `StateStoreTests.privatePatternRule`: `calendar.today`, `calendar.*` and `calendar.x.*` are private. `*`, `cal.*` and `weather.*` are not.
  - `StateServiceTests.privateTopicNotSaved`: publish `calendar.today` and `a`, call `stop()`, then read `state.json`. It holds `a` and no text `calendar`.
  - `RequestHandlerTests.privateTopicRefused`: `get`, `publish` and `delete` of `calendar.today` give `forbidden`. `subscribe(pattern:)` of `calendar.today` and `calendar.*` gives `forbidden`.
  - `RequestHandlerTests.privateTopicHidden`: after a store publish of `calendar.today`, `list(nil)` and the first event of `subscribe(pattern: "*")` hold no calendar entry.
  - `RequestHandlerTests.hostTopicsReadOnly`: `publish` and `delete` of `weather.london` and `timer.focus` give `reserved_topic`. A store publish of `weather.london`, then `get`, gives the entry.
- [ ] **Step 2: Run** `swift test --filter "StateStoreTests|StateServiceTests|RequestHandlerTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the rule, the parameters, the `false` in `revisionAndSnapshot`, and the handler checks.
- [ ] **Step 4: Run** the same filter, then `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: Commit** `Keep calendar topics private and weather and timer topics host-only`.

### Task 2: Weather config, city list and WMO map

**Files:**
- Create: `Sources/EdgeCore/WeatherConfig.swift`, `Sources/EdgeCore/WeatherCode.swift`
- Test: `Tests/EdgeCoreTests/WeatherConfigTests.swift`, `Tests/EdgeCoreTests/WeatherCodeTests.swift`

**Interfaces:**
- Produces:
  - `public struct WeatherConfig: Decodable, Sendable, Equatable { public var city: String; public var country: String?; public var units: Units; public enum Units: String, Decodable, Sendable { case celsius, fahrenheit } }`. Decode errors: no `city`, a `city` that is empty after a trim or longer than 100 characters, an empty key, or a key longer than 120 characters. A blank `country` is the same as no `country`. `units` defaults to `.celsius`.
  - `public static func cityKey(city: String, country: String?) -> String` on `WeatherConfig`. The rule is §5.1 of the spec.
  - `public var topic: Topic` on `WeatherConfig`: `weather.<key>`.
  - `public struct WeatherCity: Sendable, Hashable { public var key: String; public var topic: Topic; public var city: String; public var country: String? }`
  - `public enum WeatherCities { public static func list(_ layout: ValidatedLayout?) -> [WeatherCity]? }`. Nil layout gives nil. It takes each `core.weather` widget on all pages, skips a widget with a `problem` or a config that does not decode, keeps the first widget of each key, and sorts by key.
  - `public enum WeatherCode { public static func symbol(code: Int, isDay: Bool) -> String; public static func word(code: Int) -> String }`

WMO table (symbol by day / by night, word). An unknown code gives `thermometer.medium` and `"Unknown"`.

| Codes | Symbol | Word |
|---|---|---|
| 0 | `sun.max.fill` / `moon.stars.fill` | Clear |
| 1, 2 | `cloud.sun.fill` / `cloud.moon.fill` | Partly cloudy |
| 3 | `cloud.fill` | Overcast |
| 45, 48 | `cloud.fog.fill` | Fog |
| 51, 53, 55 | `cloud.drizzle.fill` | Drizzle |
| 56, 57, 66, 67 | `cloud.sleet.fill` | Freezing rain |
| 61, 63 | `cloud.rain.fill` | Rain |
| 65 | `cloud.heavyrain.fill` | Heavy rain |
| 71, 73, 75, 77, 85, 86 | `cloud.snow.fill` | Snow |
| 80, 81, 82 | `cloud.sun.rain.fill` / `cloud.moon.rain.fill` | Showers |
| 95, 96, 99 | `cloud.bolt.rain.fill` | Thunderstorm |

- [ ] **Step 1: Write the tests that fail:**
  - `cityKeyRule`: `"New York"` gives `new-york`. `"London"` with `"CA"` gives `london-ca`. `"  St. John's "` gives `st-john-s`. `"Zürich"` gives `z-rich`. `"東京"` gives `""`.
  - `configDecode`: the spec example decodes with `.fahrenheit` and topic `weather.london-gb`. No `units` gives `.celsius`. `"country": " "` gives `country == nil`.
  - `configErrors`: no `city`, `"city": ""`, `"city": "東京"`, a 101-character city, a key of 121 characters, and `"units": "kelvin"` each fail to decode.
  - `cityListFromLayout`: a layout with `London`/`GB` on page 0, `london`/`gb` on page 1, `Paris` with a placed problem `.overlaps("x")`, and `Oslo` with `"units": 3`. Expected: one city, key `london-gb`, city `London`. `list(nil)` gives nil.
  - `wmoMap`: code 0 by day and by night, code 2 by night, code 65, and code 42 (unknown) give the symbols and words of the table.
- [ ] **Step 2: Run** `swift test --filter "WeatherConfigTests|WeatherCodeTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the config, the key, the list and the map.
- [ ] **Step 4: Run** the same filter. Expected: all pass.
- [ ] **Step 5: Commit** `Add the weather config, the city list and the WMO map`.

### Task 3: Open-Meteo requests and parsers

**Files:**
- Create: `Sources/EdgeCore/OpenMeteo.swift`
- Create: `Tests/EdgeCoreTests/Fixtures/open-meteo/forecast.json`, `geocoding-london.json`, `geocoding-none.json`
- Test: `Tests/EdgeCoreTests/OpenMeteoTests.swift`

**Interfaces:**
- Consumes: `WeatherCity` (Task 2).
- Produces:
  - `public struct GeoResult: Sendable, Equatable { public var latitude: Double; public var longitude: Double; public var country: String?; public var countryCode: String? }`
  - `public struct WeatherHour: Sendable, Equatable { public var at: Date; public var temperature: Double; public var code: Int; public var isDay: Bool }`
  - `public struct Forecast: Sendable, Equatable { public var temperature: Double; public var code: Int; public var isDay: Bool; public var high: Double?; public var low: Double?; public var rainChance: Int?; public var hours: [WeatherHour] }`
  - `public enum OpenMeteo` with:
    - `static func geocodingURL(city: String) -> URL`: `https://geocoding-api.open-meteo.com/v1/search` with exactly `name`, `count=10`, `language=en`, `format=json`.
    - `static func forecastURL(latitude: Double, longitude: Double) -> URL`: `https://api.open-meteo.com/v1/forecast` with exactly `latitude`, `longitude`, `current=temperature_2m,weather_code,is_day`, `hourly=temperature_2m,weather_code,is_day`, `daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max`, `timezone=auto`, `forecast_days=2`, `timeformat=unixtime`.
    - `static func parseGeocoding(_ data: Data) -> [GeoResult]?`: nil for a reply that is not JSON. A reply with no `results` key gives `[]`.
    - `static func pick(_ results: [GeoResult], country: String?) -> GeoResult?`: with `country`, the first result whose `country` or `countryCode` matches with no regard to case. Without it, the first result.
    - `static func parseForecast(_ data: Data, now: Date) -> Forecast?`: nil when `current` or one of its three fields is absent. `high`, `low` and `rainChance` come from index 0 of `daily`, and each is nil when absent or `null`. `hours` holds the hours at or after the next full hour after `now`, at most 24, and skips an hour with a `null` field.
    - `static func value(city: String, latitude: Double, longitude: Double, forecast: Forecast, updatedAt: Date) -> JSONValue`: the shape of §5.1 of the spec. `today` leaves out a nil field.
    - `static func notFoundValue(city: String) -> JSONValue`: `{"city": …, "problem": "not-found"}`.

- [ ] **Step 1: Check the field names.** Read `https://open-meteo.com/en/docs` and `https://open-meteo.com/en/docs/geocoding-api`. If a name above is wrong, use the correct name and record it in `m5-deviations.md`.
- [ ] **Step 2: Record the fixtures.** Run `curl` once with the URL of `geocodingURL(city: "London")`, once with `"Atlantis"`, and once with `forecastURL(latitude: 51.51, longitude: -0.13)`. Cut the hourly arrays to 30 entries. Set the third hourly `temperature_2m` and the daily `precipitation_probability_max` to `null` by hand.
- [ ] **Step 3: Write the tests that fail:**
  - `urlsCarryOnlyNameOrPosition`: the query item names of each URL are exactly the lists above. `geocodingURL(city: "São Paulo")` has the `name` value `São Paulo` after decode.
  - `parsesGeocoding`: `geocoding-london.json` gives at least 2 results, with `countryCode == "GB"` first. `geocoding-none.json` gives `[]`. `Data("x".utf8)` gives nil.
  - `pickRule`: no country gives the first result. `"CA"` and `"canada"` give the Canadian result. `"ZZ"` gives nil.
  - `parsesForecast`: with `now` 90 minutes before the first hourly time, the forecast has the current fields of the file, `rainChance == nil`, the third hour left out, and no hour before the next full hour.
  - `forecastAbsentFields`: a reply with no `current`, and a reply with `current` but no `weather_code`, give nil. A reply with no `daily` gives a forecast with nil `high`, `low` and `rainChance`.
  - `valueShape`: `value(…)` has the keys `city`, `latitude`, `longitude`, `updatedAt`, `now`, `today`, `hours`, with dates in seconds since 1970.
- [ ] **Step 4: Run** `swift test --filter OpenMeteoTests`. Expected: build failure.
- [ ] **Step 5: Implement** `OpenMeteo` in `Sources/EdgeCore/OpenMeteo.swift`.
- [ ] **Step 6: Run** the same filter. Expected: all pass.
- [ ] **Step 7: Commit** `Add the Open-Meteo requests and parsers`.

### Task 4: Weather tile

**Files:**
- Create: `Sources/EdgeWidgets/WeatherWidget.swift`
- Modify: `Sources/EdgeWidgets/BuiltIns.swift` (register), `Tests/EdgeWidgetsTests/SnapshotTests.swift` (`sampleState`: `weather.london-gb`)
- Test: `Tests/EdgeWidgetsTests/WeatherWidgetTests.swift`

**Interfaces:**
- Consumes: `WeatherConfig`, `WeatherCode`, `WeatherHour` (Tasks 2 and 3).
- Produces: `public enum WeatherWidget: BuiltInWidget` with `type = "core.weather"`, `sizeRule = .any`, `Config = WeatherConfig`, and:
  - `struct Report: Equatable { var city: String; var updatedAt: Date; var temperature: Double; var code: Int; var isDay: Bool; var high: Double?; var low: Double?; var rainChance: Int?; var hours: [WeatherHour] }`
  - `enum Content: Equatable { case report(Report), notFound, noData }`
  - `static func content(from value: JSONValue?, now: Date) -> Content`: no value, a value that does not parse, or an `updatedAt` older than 3 hours gives `.noData`. `"problem": "not-found"` gives `.notFound`. Bounds: a temperature outside -100…100 or not finite fails, a code outside 0…99 fails, `rainChance` is clamped to 0…100, `city` is cut to 64 characters, and at most 48 hours are read. A bad hour is skipped.
  - `static func isStale(updatedAt: Date, now: Date) -> Bool`: true above 1200 s.
  - `static func degrees(_ celsius: Double, units: WeatherConfig.Units) -> Int`: rounded, °F is `c × 9 / 5 + 32`.
  - `static func nextHours(_ hours: [WeatherHour], now: Date) -> [WeatherHour]`: the first 6 with `at > now`.
  - `enum Detail { case compact, medium, full }` and `static func detail(for size: GridSize) -> Detail`: 1 column gives `.compact`, 1 row gives `.medium`, else `.full`.

View: the content of each `Detail` is the table of §5.2. Stale shows "Updated HH:MM" in `WidgetTheme.tertiary`. The texts are "No weather data" and "City not found". A `TimelineView(.everyMinute)` updates the age. A tap does nothing.

- [ ] **Step 1: Write the tests that fail:**
  - `parsesSpecValue`: the value of §5.1 of the spec, with `now` equal to `updatedAt`, gives a report with all fields.
  - `ageRules`: an age of 1199 s is not stale, 1201 s is stale, and 10 801 s gives `.noData`.
  - `notFoundAndNoValue`: the not-found value gives `.notFound`. Nil and `.string("x")` give `.noData`.
  - `valueBounds`: a temperature of 500, a code of 120, `rainChance` 140 (clamped to 100), a 200-character city (cut to 64), and 100 hours (48 read).
  - `fahrenheit`: 11.4 °C gives 11 and 53. -40 gives -40 in both.
  - `nextSixHours`: 10 hours from 1 hour before `now` give the 6 that start after `now`.
  - `detailBySize`: 1×1 and 1×3 give `.compact`. 2×1 and 4×1 give `.medium`. 2×2 gives `.full`.
- [ ] **Step 2: Run** `swift test --filter WeatherWidgetTests`. Expected: build failure.
- [ ] **Step 3: Implement** the tile, register it, and add the sample topic.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings. Then run `EDGE_SNAPSHOT_DIR=$(mktemp -d) EDGE_SNAPSHOT_LAYOUT=<a layout with the tile at 1×1, 2×1 and 2×2> swift test --filter SnapshotTests`, and examine the three sizes.
- [ ] **Step 5: Commit** `Add the weather tile`.

### Task 5: Weather service and its start in the app

**Files:**
- Create: `Sources/EdgeServices/WeatherService.swift`
- Modify: `Sources/EdgeServices/EdgeLog.swift` (`weather`), `Sources/EdgeCore/LaunchMode.swift` (`fetchesWeather`), `Sources/EdgeShell/AppDelegate.swift`
- Test: `Tests/EdgeServicesTests/WeatherServiceTests.swift`, `Tests/EdgeCoreTests/LaunchModeTests.swift`

**Interfaces:**
- Consumes: `WeatherCity`, `WeatherCities.list` (Task 2), `OpenMeteo` (Task 3).
- Produces:
  - `public protocol WeatherFetching: Sendable { func data(from url: URL) async throws -> Data }`
  - `public struct URLSessionWeatherFetcher: WeatherFetching` with `public init()`. An ephemeral session with no cookies and no cache, a 15 s timeout, and an error for a status other than 200.
  - `public actor WeatherService` with `public init(store: StateStore, fetcher: any WeatherFetching = URLSessionWeatherFetcher(), interval: Duration = .seconds(900), retryDelay: Duration = .seconds(60), now: @escaping @Sendable () -> Date = { Date() })`, `public func start()`, `public func stop() async`, `public func apply(cities: [WeatherCity]?) async`, `public func didWake() async`.
  - `LaunchMode.fetchesWeather: Bool { !isPrivate }`, `EdgeLog.weather`.

Behaviour:
- `apply(nil)` does nothing. `apply(list)` deletes each `weather.*` topic whose key is not in the list, also topics from an earlier run. It then refreshes each new city, and returns after these refreshes.
- A refresh reads the topic. A finite `latitude` and `longitude` there skip the geocoding. Else it geocodes with `OpenMeteo.pick`, and no match publishes `notFoundValue`. A failed request or a parse failure writes nothing, so the last value and its `updatedAt` stay. A refresh of a city skips while another refresh of that city runs.
- A failure retries that city after `retryDelay`, at most 3 times in a row. A success resets the count.
- `start()` runs a loop: refresh all cities, then sleep `interval`. `didWake()` refreshes all cities at once.
- Logs: result codes and counts at the info level, the city at the debug level only.
- AppDelegate, when `mode.fetchesWeather`: make the service with `store`, call `start()`, and send `WeatherCities.list(snapshot.layout)` in the layout callback. Observe `NSWorkspace.didWakeNotification` on `NSWorkspace.shared.notificationCenter` and call `didWake()`. Call `stop()` in the quit path before `stateService.stop()`.

- [ ] **Step 1: Write the tests that fail.** Use a fake fetcher that answers from the Task 3 fixtures by host, records each URL, and can fail. Copy the fixtures into the test as string constants, because `EdgeServicesTests` has no resources.
  - `newCityGetsValue`: `apply([london])` gives a `weather.london-gb` value with `latitude`, and the fetcher saw one geocoding URL and one forecast URL.
  - `positionReused`: a second refresh (`didWake()`) gives no second geocoding URL.
  - `requestsCarryOnlyNameOrPosition`: each recorded URL has only the query items of Task 3. The geocoding `name` is the city, and the forecast has the position of the value.
  - `notFoundValue`: a geocoding reply with no results gives `"problem": "not-found"`.
  - `failureKeepsValue`: a value, then a fetcher that fails, then `didWake()`. The entry is the same, with the same `updatedAt`.
  - `removedCityLosesTopic`: `apply([london])`, then `apply([])`, gives no topic. A `weather.oslo` topic in the store before the first `apply([london])` goes away.
  - `nilListKeepsTopics`: `apply([london])`, then `apply(nil)`, keeps the topic and sends no request.
  - `LaunchModeTests`: private mode gives `fetchesWeather == false`, and the normal mode gives `true`.
- [ ] **Step 2: Run** `swift test --filter "WeatherServiceTests|LaunchModeTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the service, the fetcher, the flag, the log category and the AppDelegate changes.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: Check private mode.** Run `EDGE_DASHBOARD_HOME=$(mktemp -d)/home .build/debug/EdgeShell` in the background with a layout that has a `core.weather` tile, and stop it by its process id after 10 s. Expected: `/usr/bin/log show --last 1m --predicate 'subsystem == "io.github.alanjose10.EdgeDashboard" AND category == "weather"'` shows no entry.
- [ ] **Step 6: Manual check on the Edge.** Ask the owner to quit the app that runs now, and to agree to the build. Then run `CODESIGN_IDENTITY="Edge Dashboard Signing" make app` and open `build/EdgeDashboard.app`. With the owner, run the two weather checks of §7 of the spec: the content at 1×1, 2×1 and 2×2 with °F, and "Updated HH:MM" with no network, then a refresh after a wake. Write each result in `m5-deviations.md`.
- [ ] **Step 7: Commit** `Add the weather service`.

### Task 6: Calendar filter

**Files:**
- Create: `Sources/EdgeCore/CalendarToday.swift`
- Test: `Tests/EdgeCoreTests/CalendarTodayTests.swift`

**Interfaces:**
- Produces:
  - `public struct CalendarItem: Sendable, Equatable { public var title: String; public var calendar: String; public var colorHex: String?; public var start: Date; public var end: Date; public var isAllDay: Bool; public var declined: Bool; public var cancelled: Bool }`
  - `public struct CalendarSelection: Sendable, Equatable { public var allDay: [CalendarItem]; public var events: [CalendarItem] }`
  - `public enum CalendarToday` with `public static let topic = Topic("calendar.today")!`, `public static let deniedValue: JSONValue` (`{"permission": "denied"}`), `public static func nextMidnight(after now: Date, calendar: Calendar) -> Date`, `public static func select(_ items: [CalendarItem], now: Date, calendar: Calendar) -> CalendarSelection`, `public static func value(_ selection: CalendarSelection) -> JSONValue`.

Rules: `select` drops declined and cancelled items, and keeps an item when `end > now` and `start < nextMidnight`. It splits by `isAllDay`. Events sort by start, then by title. `value` gives the shape of §5.3 of the spec, with at most 100 events and 20 all-day items, titles cut to 200 characters and calendar names cut to 100. An all-day item has no `start` and `end`.

- [ ] **Step 1: Write the tests that fail.** Use a `Calendar` with the time zone `Europe/London`.
  - `selectsNowToMidnight`: with `now` at 10:00, an event 09:00–09:30 is out, 09:30–10:30 (in progress) is in, 23:30–00:30 (crosses midnight) is in, and tomorrow 08:00 is out.
  - `allDaySeparate`: an all-day item of today goes to `allDay`. An all-day item of tomorrow is out.
  - `declinedAndCancelledOut`.
  - `sortedByStart`: three events in a random order come back by start.
  - `nextMidnightOnClockChange`: on 2026-03-29 at 12:00, `nextMidnight` is 2026-03-30 00:00 local, 23 hours after the start of the day.
  - `newDayAfterMidnight`: with `now` at 00:01, an event of the new day at 09:00 is in, and an all-day item of the day before is out.
  - `valueShapeAndCaps`: 150 events give 100 in `value`. A 300-character title gives 200 characters. Dates are in seconds since 1970.
- [ ] **Step 2: Run** `swift test --filter CalendarTodayTests`. Expected: build failure.
- [ ] **Step 3: Implement** `CalendarToday` in `Sources/EdgeCore/CalendarToday.swift`.
- [ ] **Step 4: Run** the same filter. Expected: all pass.
- [ ] **Step 5: Commit** `Add the calendar filter`.

### Task 7: Calendar tile

**Files:**
- Create: `Sources/EdgeWidgets/CalendarWidget.swift`
- Modify: `Sources/EdgeWidgets/BuiltIns.swift` (register), `Sources/EdgeWidgets/WidgetTheme.swift` (`highlight`), `Tests/EdgeWidgetsTests/SnapshotTests.swift` (`sampleState`: `calendar.today`)
- Test: `Tests/EdgeWidgetsTests/CalendarWidgetTests.swift`

**Interfaces:**
- Consumes: `CalendarToday.topic` (Task 6).
- Produces: `public enum CalendarWidget: BuiltInWidget` with `type = "core.calendar"`, `sizeRule = .atLeast(GridSize(columns: 2, rows: 2))`, and:
  - `struct Config: Decodable, Sendable, Equatable { var calendars: [String]? }`. An empty list is a decode error.
  - `struct Event: Equatable { var title: String; var calendar: String; var colorHex: String?; var start: Date; var end: Date }` and `struct AllDay: Equatable { var title: String; var calendar: String; var colorHex: String? }`
  - `enum Content: Equatable { case noAccess, day(allDay: [AllDay], events: [Event]) }`
  - `static func content(from value: JSONValue?, calendars: [String]?, now: Date) -> Content`: nil or `"permission": "denied"` gives `.noAccess`. It keeps events with `end > now` and with a calendar in `calendars`, if set. Bounds: at most 100 events and 20 all-day items read, titles cut to 120 characters, calendar names cut to 64, and an event with `end <= start` or a date that is not finite is skipped.
  - `static func allDayLine(_ items: [AllDay]) -> String?`: the titles joined by `" · "`, nil for none.
  - `static func overflow(total: Int, fitting: Int) -> (shown: Int, more: Int)`: `total <= fitting` gives `(total, 0)`. Else one row holds "+N more", so `shown = max(fitting - 1, 0)` and `more = total - shown`.
  - `static func isInProgress(_ event: Event, now: Date) -> Bool`
  - `WidgetTheme.highlight`: a fixed color (§10.9 of `design.md` forbids the accent color of the system).

View: the all-day line at the top, then rows with a thin bar in the calendar color, "HH:MM–HH:MM" and the title. The row of an event in progress also has a `highlight` bar. The texts are "Nothing left today" and "No calendar access". A `TimelineView(.everyMinute)` drops an event at its end. A tap does nothing.

- [ ] **Step 1: Write the tests that fail:**
  - `parsesSpecValue`: the value of §5.3 of the spec gives one all-day item and one event.
  - `noAccess`: nil and the denied value give `.noAccess`.
  - `calendarsConfig`: `["Work"]` keeps only the `Work` event. Two calendars with the title `Work` both match.
  - `endedEventDropped`: an event with `end == now` is out.
  - `valueBounds`: 150 events (100 read), a 500-character title (cut to 120), an event with `end < start` (skipped), and `"start": "x"` (skipped).
  - `allDayLineJoins`: `Holiday` and `Sam's birthday` give `"Holiday · Sam's birthday"`.
  - `overflowCounts`: with `fitting` 3, totals 0, 1, 3, 4 and 10 give `(0,0)`, `(1,0)`, `(3,0)`, `(2,2)` and `(2,8)`. `fitting` 0 with total 2 gives `(0,2)`.
  - `configDecode`: no `calendars` gives nil. `[]` fails.
- [ ] **Step 2: Run** `swift test --filter CalendarWidgetTests`. Expected: build failure.
- [ ] **Step 3: Implement** the tile, the color, the registration and the sample topic.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings. Then draw the snapshots, and examine a 4×4 calendar tile.
- [ ] **Step 5: Commit** `Add the calendar tile`.

### Task 8: Calendar service, permission and menu item

**Files:**
- Create: `Sources/EdgeServices/CalendarService.swift`, `Sources/EdgeServices/CalendarPermission.swift`
- Modify: `Sources/EdgeServices/EdgeLog.swift` (`calendar`), `Sources/EdgeCore/LaunchMode.swift` (`readsCalendar`), `Sources/EdgeCore/LayoutValidator.swift` (`containsWidget`), `Resources/Info.plist`, `Sources/EdgeShell/AppDelegate.swift`, `Sources/EdgeShell/StatusItemController.swift`
- Test: `Tests/EdgeCoreTests/LayoutValidatorTests.swift`, `Tests/EdgeCoreTests/LaunchModeTests.swift`

**Interfaces:**
- Consumes: `CalendarItem`, `CalendarToday` (Task 6), `CalendarWidget.type` (Task 7).
- Produces:
  - `public enum CalendarPermission { public enum Status: Sendable { case fullAccess, denied, notDetermined }; public static var status: Status; public static func request() async -> Bool; public static let settingsURL: URL }`. `status` maps `EKEventStore.authorizationStatus(for: .event)`: `.fullAccess` gives `.fullAccess`, `.notDetermined` gives `.notDetermined`, and each other value gives `.denied`. `request()` calls `requestFullAccessToEvents()`. `settingsURL` is `x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars` **[verify]**.
  - `@MainActor public final class CalendarService` with `public init(store: StateStore)`, `public func start()` and `public func refresh()`.
  - `ValidatedLayout.containsWidget(ofType type: String) -> Bool`
  - `LaunchMode.readsCalendar: Bool { !isPrivate }`, `EdgeLog.calendar`.

Behaviour:
- `start()` runs once. It calls `request()` when the status is `.notDetermined`, then refreshes. It observes `.EKEventStoreChanged` and refreshes at once, and it refreshes each 60 s.
- `refresh()` without full access publishes `CalendarToday.deniedValue`. With full access it fetches the events from the start of the day to `nextMidnight` from all calendars. It maps each `EKEvent` to `CalendarItem`, and publishes `value(select(…))`. `declined` is true when the attendee with `isCurrentUser` has `participantStatus == .declined`. `cancelled` is `status == .canceled`. The color is `calendar.cgColor` as `#RRGGBB`.
- At a change of the status to full access, make a new `EKEventStore`, because the old store returns no events after a grant.
- Logs: the status and the event count. Never a title or a calendar name.
- `Info.plist`: `NSCalendarsFullAccessUsageDescription` = "Edge Dashboard shows the events that are left today on the Edge."
- AppDelegate, when `mode.readsCalendar`: make the service. In the layout callback, call `start()` when the layout has a `core.calendar`.
- Menu: when `CalendarPermission.status != .fullAccess` and `model.layout?.containsWidget(ofType: CalendarWidget.type) == true`, add "Grant Calendar Access…" after the Input Monitoring item, with its own separator. It opens `settingsURL`.

- [ ] **Step 1: Write the tests that fail:**
  - `LayoutValidatorTests.containsWidgetOfType`: a layout with `core.calendar` on page 1 gives true for that type and false for `core.timer`.
  - `LaunchModeTests`: private mode gives `readsCalendar == false`, and the normal mode gives `true`.
- [ ] **Step 2: Run** `swift test --filter "LayoutValidatorTests|LaunchModeTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the permission, the service, the helper, the flag, the plist key, the AppDelegate changes and the menu item.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: Check private mode.** As in Task 5 Step 5, with a `core.calendar` tile. Expected: no `calendar` log entry and no prompt.
- [ ] **Step 6: Manual check on the Edge.** Ask the owner to quit the app that runs now, and to agree to the build. Then build as in Task 5 Step 6. With the owner, run the four calendar checks of §7 of the spec. Also grant access in System Settings while the app runs: the events show in 1 minute or less, and the menu item goes away. Confirm the settings URL. Write each result in `m5-deviations.md`.
- [ ] **Step 7: Commit** `Add the calendar service and the Calendar permission`.

### Task 9: Timer state, config, roster and the `timer` action

**Files:**
- Create: `Sources/EdgeCore/TimerState.swift`, `Sources/EdgeCore/TimerConfig.swift`
- Modify: `Sources/EdgeCore/Action.swift`, `Sources/EdgeServices/ActionRunner.swift` (a temporary `.timer` case)
- Test: `Tests/EdgeCoreTests/TimerStateTests.swift`, `Tests/EdgeCoreTests/TimerConfigTests.swift`, `Tests/EdgeCoreTests/ActionDecodeTests.swift`

**Interfaces:**
- Produces:
  - `public enum TimerState: Sendable, Equatable { case idle; case running(duration: TimeInterval, endsAt: Date); case paused(duration: TimeInterval, left: TimeInterval); case finished(duration: TimeInterval, endedAt: Date) }` with:
    - `func toggled(now: Date, duration: TimeInterval) -> TimerState`: applies `advanced(now:)` first, then the `toggle` column of §5.5. Idle uses `duration`. The others keep their own duration. Pause stores `left = endsAt - now`, and continue sets `endsAt = now + left`.
    - `func reset() -> TimerState`: `.idle`.
    - `func advanced(now: Date) -> TimerState`: `running` with `endsAt <= now` gives `finished(endedAt: endsAt)`. All else stays.
    - `func adjusted(toMinutes minutes: Int?) -> TimerState`: nil keeps the state. A value whose seconds differ from the duration gives `.idle`. Idle stays idle.
    - `init?(value: JSONValue)` and `var value: JSONValue?` (nil for idle), in the shape of §5.5. Bounds: `duration` 60…86 400, dates finite and between 0 and 1e11, `left` above 0 and at most `duration`.
    - `static let lateLimit: TimeInterval = 10` and `static func notifies(endedAt: Date, now: Date) -> Bool`: true when `now - endedAt <= lateLimit`.
  - `public struct TimerConfig: Decodable, Sendable, Equatable { public var label: String; public var minutes: Int }`: `label` defaults to `"Timer"` and is cut to 40 characters. `minutes` defaults to 25, and a value outside 1…1440 is a decode error.
  - `TimerConfig.topic(forWidgetID id: String) -> Topic?` (static): nil when `id` has a `.` or `timer.<id>` is not a valid topic.
  - `public struct TimerEntry: Sendable, Equatable { public var minutes: Int?; public var label: String }`
  - `public enum TimerRoster { public static func entries(_ layout: ValidatedLayout?) -> [String: TimerEntry]? }`: nil layout gives nil. Each `core.timer` widget with a valid topic id is in the map, also with a problem. `minutes` is nil when the widget has a placed problem or a config that does not decode. `label` is `"Timer"` then.
  - `public enum TimerOp: String, Sendable, Hashable { case toggle, reset }`, and `Action.timer(id: String, op: TimerOp)` with `kind == "timer"`. Decode errors: no `id`, an empty `id`, and an `op` other than `toggle` or `reset`.

- [ ] **Step 1: Write the tests that fail:**
  - `TimerStateTests.tableRows`: one `#expect` for each of the 12 cells of the table in §5.5, with `now` fixed and `duration` 1500.
  - `pauseAndContinueKeepLeft`: start at t, pause at t+600 (`left` 900), continue at t+1000 (`endsAt` t+1900).
  - `endInSleep`: `running` with `endsAt` t, then `advanced(now: t + 3600)` gives `finished(endedAt: t)`, and `notifies` gives false. `now: t + 1` gives true.
  - `restartAfterEnd`: `init(value:)` of a `running` value with a past `endsAt`, then `advanced`, gives `finished`.
  - `minutesChange`: `running` 1500 with `adjusted(toMinutes: 25)` stays, with 30 gives `.idle`, and with nil stays.
  - `valueRoundTrip`: the three values of §5.5 round-trip. A `duration` of 10, `"state": "x"` and `left` above `duration` give nil.
  - `TimerConfigTests.configDecode`: `{}` gives `"Timer"` and 25. `minutes` 0 and 1441 fail. A 60-character label is cut to 40.
  - `TimerConfigTests.topicForID`: `focus` gives `timer.focus`. `Focus`, `a.b`, `""` and a 123-character id give nil.
  - `TimerConfigTests.rosterKeepsProblemWidgets`: a widget with `.overlaps("x")` and one with `"minutes": "x"` are in the map with nil `minutes`. A valid widget has its `minutes` and `label`. A widget with the id `Bad` is not in the map. `entries(nil)` gives nil.
  - `ActionDecodeTests.decodesTimer`: the spec example gives `.timer(id: "focus", op: .toggle)`. No `id`, `"id": ""` and `"op": "stop"` fail.
- [ ] **Step 2: Run** `swift test --filter "TimerStateTests|TimerConfigTests|ActionDecodeTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the state, the config, the roster and the action kind. The `switch` in `ActionRunner.execute` must stay exhaustive: add a `.timer` case that fails with `.failed("no timer")` until Task 11.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: Commit** `Add the timer state and the timer action`.

### Task 10: Timer tile

**Files:**
- Create: `Sources/EdgeWidgets/TimerWidget.swift`
- Modify: `Sources/EdgeWidgets/WidgetRegistry.swift` (`checkID`), `Sources/EdgeWidgets/BuiltIns.swift` (register), `Sources/EdgeWidgets/WidgetTheme.swift` (`timerFinished`), `Tests/EdgeWidgetsTests/SnapshotTests.swift` (`sampleState`: `timer.focus`)
- Test: `Tests/EdgeWidgetsTests/TimerWidgetTests.swift`, `Tests/EdgeWidgetsTests/WidgetRegistryTests.swift`

**Interfaces:**
- Consumes: `TimerState`, `TimerConfig`, `Action.timer`, `TimerOp` (Task 9), `ButtonWidget.holdReached(pressSeconds:)` and `ButtonWidget.outcome(heldPastHoldTime:endedInside:)` (milestone 4).
- Produces:
  - `BuiltInWidget` gets the requirement `static func checkID(_ id: String) throws`, with a default that does nothing. `WidgetDescriptor` gets `checkID: (@Sendable (String) throws -> Void)?` (default nil). `WidgetRegistry.problem(for:)` and `makeView` call it before `checkConfig`, and a throw gives `.badConfig`. So the error tile and `edgectl layout problems` agree.
  - `public enum TimerWidget: BuiltInWidget` with `type = "core.timer"`, `sizeRule = .any`, `Config = TimerConfig`, and `checkID` that throws when `TimerConfig.topic(forWidgetID:)` is nil.
  - `struct Display: Equatable { var phase: Phase; var left: TimeInterval; var progress: Double }` with `enum Phase { case idle, running, paused, finished }`.
  - `static func display(state: TimerState?, minutes: Int, now: Date) -> Display`: nil or `.idle` gives the full `minutes` and progress 0. `running` gives `endsAt - now`, at least 0. `finished` gives 0 and progress 1.
  - `static func timeText(_ seconds: TimeInterval) -> String`: rounds up, `M:SS` below 1 hour and `H:MM:SS` from 1 hour.
  - `static func showsDetail(_ size: GridSize) -> Bool`: false only for 1×1.
  - `WidgetTheme.timerFinished`: a fixed state color.

View: the tile follows `timer.<id>` with `TopicObserver`, and a `TimelineView(.periodic(from: .now, by: 1))` while `running`. A tap sends `.timer(id: context.instanceID, op: .toggle)` through `context.actions`. A hold of `TouchTuning.holdSeconds` sends `.reset`, and the release after it sends nothing. Track the press as `ButtonTile` does. A finished timer pulses in `timerFinished` until its state changes. A failed action flashes red, as the button does.

- [ ] **Step 1: Write the tests that fail:**
  - `TimerWidgetTests.displayStates`: nil, `running` with 840 s left, `paused` with `left` 300, and `finished`, each with `minutes` 25.
  - `timeTextFormats`: 1500 gives `25:00`. 59.2 gives `1:00`. 0 gives `0:00`. 86 400 gives `24:00:00`.
  - `detailBySize`: 1×1 gives false. 2×1 and 1×2 give true.
  - `badIDIsErrorTile`: a placed `core.timer` with the id `Focus` gives `registry.problem(for:)` of `.badConfig`. The id `focus` gives nil.
  - `WidgetRegistryTests.checkIDRunsInMakeView`: a descriptor whose `checkID` throws gives `.failure(.badConfig(_))` from `makeView`.
- [ ] **Step 2: Run** `swift test --filter "TimerWidgetTests|WidgetRegistryTests"`. Expected: build failure.
- [ ] **Step 3: Implement** `checkID`, the tile, the color, the registration and the sample topic.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings. Then draw the snapshots, and examine a 1×1 and a 2×1 timer.
- [ ] **Step 5: Commit** `Add the timer tile`.

### Task 11: Timer service, notifications and the action route

**Files:**
- Create: `Sources/EdgeServices/TimerService.swift`, `Sources/EdgeServices/TimerNotifier.swift`
- Modify: `Sources/EdgeServices/ActionRunner.swift`, `Sources/EdgeServices/PrivateModeExecutors.swift` (`SilentTimerNotifier`), `Sources/EdgeServices/EdgeLog.swift` (`timer`), `Sources/EdgeCore/LaunchMode.swift` (`sendsNotifications`), `Sources/EdgeShell/AppDelegate.swift`
- Test: `Tests/EdgeServicesTests/TimerServiceTests.swift`, `Tests/EdgeServicesTests/ActionRunnerTests.swift`, `Tests/EdgeServicesTests/RequestHandlerTests.swift`, `Tests/EdgeCoreTests/LaunchModeTests.swift`

**Interfaces:**
- Consumes: `TimerState`, `TimerEntry`, `TimerRoster`, `TimerConfig.topic(forWidgetID:)`, `TimerOp` (Task 9).
- Produces:
  - `public protocol TimerControlling: Sendable { func perform(_ op: TimerOp, id: String) async throws }`
  - `public protocol TimerNotifying: Sendable { func prepare() async; func notify(label: String) async }`. `prepare()` asks for the permission only when the user did not decide yet.
  - `public protocol WallClockAlarm: Sendable { func set(_ date: Date?, fire: @escaping @Sendable () -> Void) }`. A new call replaces the earlier alarm, and nil cancels it.
  - `public final class DispatchWallClockAlarm: WallClockAlarm` (`public init()`): a `DispatchSourceTimer` with a `DispatchWallTime` deadline and a leeway of 100 ms.
  - `public final class UserNotificationTimerNotifier: TimerNotifying` (`public init()`): `requestAuthorization(options: [.alert, .sound])` when the status is `.notDetermined`. `notify` adds a request with the title `label`, the body "Time is up.", `.default` sound and no trigger. It is the delegate of the center and returns `[.banner, .sound]` from `willPresent`.
  - `public struct SilentTimerNotifier: TimerNotifying`: does nothing.
  - `public actor TimerService: TimerControlling` with `public init(store: StateStore, notifier: any TimerNotifying, alarm: any WallClockAlarm = DispatchWallClockAlarm(), now: @escaping @Sendable () -> Date = { Date() })`, `public func apply(timers: [String: TimerEntry]?) async` and `public func check() async`.
  - `ActionRunner.init` gets a last parameter `timers: (any TimerControlling)? = nil`. The `.timer` case calls `perform`. No service fails with `.failed("no timer")`.
  - `LaunchMode.sendsNotifications: Bool { !isPrivate }`, `EdgeLog.timer`.

Behaviour:
- `apply(nil)` does nothing. The first `apply` loads each `timer.*` topic of the store. Each `apply` advances each state with no notification, applies `adjusted(toMinutes:)`, and deletes each topic whose id is not in the map. It then writes each changed state (idle deletes the topic) and sets the alarm.
- `perform(.toggle, id:)` on an id that is not in the map, or on an idle timer with nil `minutes`, throws `UnknownTimer` (a `FixedCauseError` with the cause `no timer`). A change from idle to `running` calls `notifier.prepare()`.
- `check()` advances each state. A timer that becomes finished sends `notify(label:)` only when `TimerState.notifies(endedAt:now:)` is true.
- The alarm is set to the earliest `endsAt`, or nil. Its `fire` calls `check()`.
- Logs: each state change and the permission state at the info level, the widget id at the debug level only.
- AppDelegate: make the service in both modes, with `UserNotificationTimerNotifier` when `mode.sendsNotifications` and `SilentTimerNotifier` otherwise. Give it to `ActionRunner(timers:)`. Send `TimerRoster.entries(snapshot.layout)` in the layout callback. Call `check()` at `didWakeNotification`.

- [ ] **Step 1: Write the tests that fail.** Use a fake clock in a `Mutex<Date>`, a fake notifier that counts `prepare` and records labels, and a fake alarm that records the last date.
  - `TimerServiceTests.toggleStarts`: `apply(["focus": TimerEntry(minutes: 25, label: "Focus")])`, then `toggle` gives a `running` value with `endsAt` now + 1500, one `prepare`, and the alarm at `endsAt`.
  - `endNotifiesOnce`: move the clock to `endsAt`, call `check()` twice. The topic is `finished`, and the notifier has one label `Focus`.
  - `restartAfterEndIsSilent`: a store with a `running` value 1 hour past its end, then `apply`, gives `finished` and no notification.
  - `pauseClearsAlarm`: `toggle` twice gives `paused` and an alarm of nil.
  - `minutesChangeResets`: `apply` with 30 minutes for a `running` 25-minute timer deletes the topic.
  - `problemWidgetKeeps`: `apply` with `minutes` nil keeps a `running` timer.
  - `idLeavesLayout`: `apply([:])` deletes the topic.
  - `nilLayoutKeeps`: `apply(nil)` keeps a `running` timer and its alarm.
  - `unknownIDFails`: `toggle` of `x` throws with the cause `no timer`.
  - `ActionRunnerTests.timerRoutesToService`: a fake `TimerControlling` gets `(.reset, "focus")`.
  - `ActionRunnerTests.timerWithoutService`: no `timers` gives `.failed("no timer")`.
  - `RequestHandlerTests.timerActionForbidden`: the socket action `{"kind":"timer","id":"focus","op":"toggle"}` gives `forbidden`, and the fake service gets no call.
  - `LaunchModeTests`: private mode gives `sendsNotifications == false`, and the normal mode gives `true`.
- [ ] **Step 2: Run** `swift test --filter "TimerServiceTests|ActionRunnerTests|RequestHandlerTests|LaunchModeTests"`. Expected: build failure.
- [ ] **Step 3: Implement** the service, the alarm, the notifiers, the route, the flag, the log category and the AppDelegate changes.
- [ ] **Step 4: Run** `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5: Check private mode.** As in Task 5 Step 5, with a weather, a calendar and a timer tile. Send `{"kind":"timer",…}` from a `core.button` with the simulator shown (`EDGE_DASHBOARD_SIMULATOR=1`). Expected: the timer runs, no prompt shows, and the log has no `weather` or `calendar` entry.
- [ ] **Step 6: Manual check on the Edge.** Ask the owner to quit the app that runs now, and to agree to the build. Then build as in Task 5 Step 6. With the owner, run the four timer checks of §7 of the spec. If the notification of the 2-minute check comes more than 2 s after the end, hold `ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason:)` in `TimerService` while a timer is `running`, end it when none is, and do the check again. Write each result, and the activity decision, in `m5-deviations.md`.
- [ ] **Step 7: Commit** `Add the timer service and its notification`.

### Task 12: Full-day check, README and design docs

**Files:**
- Modify on `main`: `README.md` (the manual checklist; sections for `core.weather`, `core.calendar` and `core.timer`; the `timer` row in "Actions"; the Calendar permission in "Signature and permissions" and "The menu bar item"; the refused prefixes and the private topic in "State")
- Modify on `alan/design-docs` (worktree `.worktrees/design-docs`): `docs/edge-dashboard/specs/design.md` (each change of §9 of the spec, with a decision log line), `docs/edge-dashboard/specs/m5-day-at-a-glance.md` (status), and `docs/edge-dashboard/plans/m5-deviations.md` (create it if no earlier task did)

- [ ] **Step 1: Run the full-day check with the owner.** The three tiles run for a full work day on the Edge (§8 of the spec). Write the result in `m5-deviations.md`.
- [ ] **Step 2: Update the README.** Add each check of §7 of the spec to the manual checklist. Give each tile its config fields and sizes from §5.2, §5.4 and §5.6, and the `timer` action from §5.7.
- [ ] **Step 3: Commit on `main`:** `git add README.md`, then `git commit -m "Document the weather, calendar and timer tiles"`.
- [ ] **Step 4: Update the design docs.** Make the `design.md` changes of §9 of the spec. Set the status line of `m5-day-at-a-glance.md` to built, with the date. Put each departure from the spec and each manual result in `m5-deviations.md`.
- [ ] **Step 5: Commit on `alan/design-docs`:** `git -C .worktrees/design-docs add docs/edge-dashboard/specs/design.md docs/edge-dashboard/specs/m5-day-at-a-glance.md docs/edge-dashboard/plans/m5-deviations.md`, then `git -C .worktrees/design-docs commit -m "Record milestone 5 as built"`. Do not push.
