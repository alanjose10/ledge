# Dashboard widgets

[← Ledge](../README.md) · [System graph](#system-graph) · [Weather](#weather) · [Calendar](#calendar) · [World clock](#world-clock) · [Timer](#timer) · [Slider](#slider) · [GitHub pull requests](#github-pull-requests)

## System graph

`core.system-graph` draws the CPU load and memory use of this Mac as two lines over the last minute. It has no config, and the size is at least 4×2. It reads the kernel counters once a second, starts no process and needs no permission. It keeps reading while another page shows, so the line is still full when you come back. The memory value is app memory, wired memory and compressed memory, as a share of physical memory.

## Weather

`core.weather` shows the weather for one city, with no script and no account. The data comes from Open-Meteo.

```json
{ "id": "weather", "type": "core.weather", "frame": [0, 5, 4, 4],
  "config": { "city": "London", "country": "GB", "units": "fahrenheit" } }
```

| Field | Meaning |
|---|---|
| `city` | Necessary. The name of the city, at most 100 characters. |
| `country` | Optional. A country name or an ISO code, for a city name that several countries have. |
| `units` | Optional. `celsius` (the default) or `fahrenheit`. |

The tile is 2×2 or larger, and it shows more as it grows:

| Size | Content |
|---|---|
| 2 or 3 columns | The icon and the temperature now. |
| 4 or more columns, 2 or 3 rows | Also the condition and the high and low of today. |
| 4 or more columns, 4 or more rows | Also the city, the chance of rain for the rest of today, and the next 6 hours. |

- A service reads the cities from the layout and fetches the data every 15 minutes, and right away after a wake. It publishes the data to the topic `weather.<city key>`, which scripts can read but not write.
- The city key is the city plus the `country`, in lowercase, with each run of other characters turned into one `-`. `New York` gives `weather.new-york`, and `London` with `CA` gives `weather.london-ca`. Tiles with the same key share one topic.
- The service looks up the position of the city once and keeps it in the topic. Without `country`, it takes the first match.
- The topic holds the temperature in °C. The tile converts it, so two tiles for the same city can show different units.
- The chance of rain is the highest chance between now and midnight.
- A failed request keeps the last value. After 20 minutes the tile shows `Updated HH:MM`. After 3 hours, when the update time is more than 5 minutes in the future, or when there's no value at all, it shows `No weather data`. An unknown city shows `City not found`.
- A tap does nothing.
- Only the city name (once, to find the position) and the position (to get the forecast, rounded to 4 decimal places) leave the Mac. See [Security](../README.md#security).

## Calendar

`core.calendar` shows the rest of today and the next six days in your local time zone. It groups events by date and skips empty days.

```json
{ "id": "today", "type": "core.calendar", "frame": [24, 0, 8, 9],
  "config": { "calendars": ["Work", "Home"] } }
```

- The size is 4×4 or larger.
- `calendars` is optional. It's a list of calendar titles, and it can't be empty. Without it, the tile shows all calendars.
- Each tile applies its calendar filter before it counts up to 100 timed events and 20 all-day events. The private topic keeps up to 1,000 of each type across all calendars, with the same 100 and 20 limits per calendar. On very busy weeks, later events can still drop out if the topic reaches these limits or its 256 KiB size limit.
- All-day events share one line at the top of each date they cover, for example `Holiday · Sam's birthday`.
- Each timed event has a bar in the color of its calendar, the start and end time, and the title. An event in progress is also highlighted, and the highlight goes away when the event ends.
- An overnight event appears once, on its start date or under Today if it already started. The end time includes the day offset, such as `23:00–01:00 +1d`.
- If the events don’t fit, the tile puts each time and title on one line. It shows as many rows as fit, then `+N more` for the hidden rows. An empty week shows `No events in the next 7 days`.
- Events you declined and cancelled events are hidden.
- Without access, or with no data, the tile shows `No calendar access`.
- A tap does nothing.

The app needs the Calendar permission (full access to events):

- macOS asks for it on the first start with a `core.calendar` in the layout.
- While the app has no access and the layout has a calendar tile, the menu bar item shows **Grant Calendar Access…**. If you haven't decided yet, it asks. If you denied access, it opens **System Settings > Privacy & Security > Calendars**, where you turn on **Ledge**.
- The app reads the calendars on every change and every minute. Nothing from your calendars leaves the Mac.
- The data lives in the private topic `calendar.today`. See [State](../README.md#state).

## World clock

`core.world-clock` shows the local date and 24-hour time for India, California, Chicago and Hong Kong. Add this tile to the `widgets` array for those four locations.

```json
{ "id": "world-clock", "type": "core.world-clock", "frame": [8, 4, 6, 5] }
```

Use a frame of at least 4×3. At six columns or more, the tile also shows each UTC offset. All rows update together each minute. Ledge uses the time zone rules on your Mac, so the offsets change with daylight saving time.

A symbol beside each location shows the period of the day. Ledge uses local clock hours for these periods. The symbols do not predict sunrise or sunset.

| Local time | Period | Symbol |
|---|---|---|
| 06:00–11:59 | Morning | Sunrise |
| 12:00–17:59 | Afternoon | Sun |
| 18:00–20:59 | Evening | Sunset |
| 21:00–05:59 | Night | Moon and stars |

A 6×5 tile has space for both the symbol and the period name. VoiceOver includes the period at every size.

To change the locations or their order, set `config.zones`. This list replaces the defaults. The example below spells out the four default zones.

```json
{
  "id": "world-clock", "type": "core.world-clock", "frame": [8, 4, 6, 5],
  "config": {
    "zones": [
      { "label": "India",      "timeZone": "Asia/Kolkata" },
      { "label": "California", "timeZone": "America/Los_Angeles" },
      { "label": "Chicago",    "timeZone": "America/Chicago" },
      { "label": "Hong Kong",  "timeZone": "Asia/Hong_Kong" }
    ]
  }
}
```

- Use one to six entries per tile. Each needs a `timeZone` that macOS recognizes, such as `Europe/London` (up to 64 UTF-8 bytes).
- Omit `label` to use the city name. For example, `America/New_York` gives `New York`. Ledge limits labels to 40 characters.
- An empty list, an unknown time zone or a blank label gives an error on this tile only.
- A tap has no effect. The clock needs no permission and sends no data off the Mac.

## Timer

`core.timer` counts down from a duration in minutes.

```json
{ "id": "focus", "type": "core.timer", "frame": [4, 5, 2, 2],
  "config": { "label": "Focus", "minutes": 25 } }
```

| Field | Meaning |
|---|---|
| `label` | Optional. The name of the timer, at most 40 characters. The default is `Timer`. |
| `minutes` | Optional. From 1 to 1440. The default is 25. |

- The tile is 2×2 or larger. A 2×2 tile shows a ring with the time left, and a larger tile also shows the label and a bar.
- The `id` of the widget names the timer. It can contain only `a-z`, `0-9`, `_` and `-`, or the tile becomes an error tile. Use one tile per timer.
- Tap the tile to start, pause or resume the countdown. Tap a finished timer to reset it to the duration in the layout.
- Hold a **2×2 timer** for 0.5 s to open its menu. Choose **1, 2, 5, 10, 15, 25, 30 or 60 minutes**. This replaces the countdown. Tap the tile again to start it.
- The countdown continues while the menu is open. Tap **×** or outside the menu to close it without a change. **Reset** restores the duration in the layout.
- On a larger tile, a hold of 0.5 s resets the timer at once. For both sizes, the release after a hold does nothing.
- VoiceOver reads the tile as a button with the label, the state and the time left, for example "Focus, Running, 4 minutes 30 seconds left". Its default action is the tap. The hold is in the actions menu, as **Choose duration or reset** on a 2×2 tile and as **Reset** on a larger tile.
- The timer follows the wall clock, so page changes, sleep and app restarts don't stop it. A timer that ends while the app isn't running or the Mac is asleep shows as finished and sends no notification. The app also sends no notification for an end that it notices more than 10 s late.
- When the timer ends, the tile pulses until you reset it or choose a duration. The app shows one notification with a sound. The app asks for notification permission the first time a timer starts. Without it, only the tile pulses.
- A change to `minutes` resets the timer. A timer keeps its state, including a preset, across reloads and restarts as long as its widget stays in the layout.
- The app saves the state in the topic `timer.<widget id>`, which scripts can read but not write. A preset that differs from the layout starts in state `ready`. The topic stores `duration` in seconds and `defaultMinutes` from the layout.
- Only the menu can set a preset. The [timer action](layout.md#actions) supports `toggle` and `reset` from the layout. The timer sends no data off the Mac.

## Slider

`core.slider` sets the system volume or the brightness of the Edge with a finger drag. The whole tile is a rounded pill, like the ones in Control Center.

```json
{ "id": "volume", "type": "core.slider", "frame": [20, 7, 6, 2],
  "config": { "control": "volume", "label": "Volume" } }
```

| Field | Meaning |
|---|---|
| `control` | Necessary. `volume` or `edgeBrightness`. Another value makes an error tile. |
| `label` | Optional. The name for VoiceOver, at most 40 characters. The default is `Volume` or `Edge`. The tile shows no label. |
| `muteTap` | Optional. `true` or `false`. The default is `true` for `volume`. `true` with `edgeBrightness` makes an error tile. |

- Use 1×3 for a compact vertical pill. Full-size pills require at least 2×4 or 4×2. Other sizes, such as 2×2 or 3×3, show an error tile.
- The shape of the tile sets the direction. A tile that is taller than it is wide is vertical: the fill grows from the bottom, and dragging up raises the value. Any other tile is horizontal: the fill grows from the left, and dragging right raises the value.
- The volume pill has a cyan speaker and a pale blue fill. Edge brightness has an amber sun and a pale gold fill. Both use a charcoal track.
- The small handle marks the level. It grows during a drag, and the percentage appears at the far end. At high levels the percentage moves to the center to stay clear of the handle.
- The value moves by the distance of your drag, so it never jumps to where your finger is. A drag of 4 points or less changes nothing.
- A tap on the pill changes nothing, and neither does a still hold followed by a lift.
- After you lift your finger, the pill keeps the dragged value until the tile gets the new value, for at most 1 s.
- On a `volume` slider, a tap on the speaker icon mutes the volume, and a second tap unmutes it. `"muteTap": false` turns this off.
  A drag that starts on the icon changes the level, the same as anywhere else on the pill. If the handle crosses the speaker, tap the visible part of the speaker to mute. A tap on the handle does nothing.
  A muted slider shows a dimmer fill and a white `speaker.slash` icon, and dragging a muted slider changes the level and unmutes.
- The mouse works the same way: drag on the pill.
- Volume:
  - The slider follows the default output device and shows every change, including ones from a volume key or another app.
  - If the device has no volume control, the tile shows `No volume control`, and a drag does nothing.
  - The app uses the public CoreAudio API.
- Edge brightness:
  - The app sets the brightness of the Edge over DDC/CI, with VCP code `0x10`.
  - The tile shows the value that the Edge reports, including after a change with the buttons on the Edge. It reads the value again on wake, when the page shows, and when the Edge comes back or becomes a different display. A change to another display, such as a new resolution, doesn't make the app connect to the Edge again.
  - If the Edge doesn't answer, the tile shows `Edge does not answer`, and a drag does nothing.
  - During a drag, the app sends at most one value every 50 ms.
- A `core.button` can make the same change with a `level` action in `action` or `holdAction`. See [Actions](layout.md#actions).
- The app only starts the volume and brightness services when the layout needs them, which means a slider or a `level` action on a button.
- In [private mode](setup.md#run-an-isolated-instance), a `level` action fails with the cause `not available`.

The services publish two topics. Scripts can read them with `ledgectl state get`, but can't write them.

| Topic | Value |
|---|---|
| `core.volume` | `{"level": 0.42, "muted": false}`, or `{"problem": "no-volume-control"}` |
| `core.edge-brightness` | `{"level": 0.95, "raw": 95, "max": 100}`, or `{"problem": "no-answer"}` |

`level` is a number from 0 to 1, and `raw` and `max` are the numbers that the Edge reports. The app deletes both topics at start, so an old value never shows.

## GitHub pull requests

```json
{"id":"github","type":"core.github","frame":[4,5,4,4]}
```

This 4×4 or larger tile uses the active GitHub CLI account on github.com. Install `gh` in `/opt/homebrew/bin`, `/usr/local/bin` or `/usr/bin` and run `gh auth login` if needed. The [sample dashboard](../examples/session-dashboard.json) puts it beside the system graph.

- **Review** lists open PRs that request your review, oldest first. The age starts when the author opened the PR.
- **Approved** lists your open PRs with approval, newest update first. Each row shows the checks on the latest commit. Approval alone does not mean a PR can merge.
- Both tabs exclude drafts. Counts show all matches. Each tab loads up to 50 PRs, three per page. Swipe vertically or tap the branch icon to advance. Tap a row to open the PR in your browser. No tap submits a review. Set `"config":{"showApproved":true}` to start on Approved.

The tile refreshes every two minutes. If GitHub is unavailable, check `gh auth status` and the account's repository access. The feed uses the private `core.github` topic. See [State](../README.md#state).
