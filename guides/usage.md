# Usage limits and costs

[← Ledge](../README.md) · [Usage widget](#usage-widget) · [Claude and Codex side by side](#claude-and-codex-side-by-side) · [Claude Code plan usage](#claude-code-plan-usage) · [Claude account usage, with the limit of one model](#claude-account-usage-with-the-limit-of-one-model) · [Facts and bars in the usage widget](#facts-and-bars-in-the-usage-widget)

## Usage widget

`core.usage` shows how much of a limit you've used, when the limit resets, and whether you're using it too fast. Its config has a `topic` and an optional `placeholder`, and the size is at least 4×4. A tile that is at most 6 rows high puts the windows side by side if it's wide enough: 8 columns for one or two windows, 12 for three and 16 for four. That gives each window at least 4 columns, so its label and number aren't cut. Other sizes stack them in a column.

The value is an object with a `windows` array of 1 to 4 windows, and an optional `title`:

```json
{"title": "Usage", "windows": [
  {"label": "Current", "used": 34, "resetsAt": 1800008040, "period": 18000},
  {"label": "Weekly", "used": 22, "resetsAt": 1800388800, "period": 604800}
]}
```

- `used` is a percentage from 0 to 100.
- `resetsAt` is in seconds since 1970. After that time, the window shows 0%.
- `period` is the length of the window in seconds. Together with `resetsAt`, it gives the pace.

The white mark on the bar shows how much of the window has passed. The number is green while the used part is at or below the mark. It turns orange when, at the same rate, you'd hit the limit before the reset, and the tile then shows `Runs out in …`. From 90% it's red. A value older than 15 minutes shows its age at the top right.

## Claude and Codex side by side

The [session dashboard example](../examples/session-dashboard.json) puts both providers above six app shortcuts. It includes the session inbox, system graph, smaller pet, calendar and a web tile. Replace the example.com URL with your preferred page.

Use a 6×9 tile for stacked providers or an 8×5 or larger tile for two columns. A 12×7 tile gives the model names and forecasts more room.

```json
{"id":"limits","type":"core.usage","frame":[0,0,12,7],"config":{"topic":"usage.ai"}}
```

Run `python3 examples/provider-usage.py` with Python 3.9 or later to publish once. Set `LEDGE_DRY_RUN=1` to print the JSON without a publish. The example does not install a background job. Refresh it before the 15-minute topic expiry.

- The script reads `usage.claude` from Ledge. Keep one of the Claude feeds below active. The account feed can supply Fable. The check time is the time of the combined report, not the time of the last Claude request.
- The installed Codex CLI requests account limits from OpenAI through `account/rateLimits/read`. The script uses the CLI's existing account. It never sends Claude or T3 data to OpenAI.
- The script reads the latest daily summary from `$T3CODE_HOME/userdata/usage-summary-cache-v1.json` (default home `~/.t3`). This internal format can change. Open Usage in T3 to refresh the source. The footer shows the summary date and local scan time. Totals cover that calendar day up to the scan, not a rolling 24 hours.
- The tile shows up to three models per provider. Fable and Astra take priority, then estimated API cost. These estimates are not subscription charges. The normal socket and state rules apply to the published percentages, reset times, model names, counts and costs. See [State](../README.md#state).

The `providers` object has `claude` and `codex` entries. Each accepts `windows` as above, an optional `stale` flag and a `models` list with `name`, `tokens` and optional `cost` in USD. The optional top-level `historyLabel` identifies the source date.

A dash means the provider did not report that limit or the reset passed. The white tick marks the fraction of the period that has passed. A bar past the tick means usage exceeds an even pace. The tile waits for 5% of the period before it projects exhaustion or spare quota. The projection assumes a constant rate.

## Claude Code plan usage

Claude Code only gives plan usage to a status line command, and only to subscribers. `examples/claude-usage.sh` reads that JSON from stdin and publishes the two windows to `usage.claude`. It sends four numbers and no other field, and it needs `jq`. Add one line to your status line script, after the line that reads stdin into `input`:

```sh
printf '%s' "$input" | sh /path/to/examples/claude-usage.sh >/dev/null 2>&1 &
```

Then add the widget to the layout:

```json
{"id": "usage", "type": "core.usage", "frame": [16, 0, 4, 9], "config": {"topic": "usage.claude"}}
```

The numbers only change while a Claude Code session is active, because that's the only time the status line runs. Claude Code gives no separate number for a single model.

## Claude account usage, with the limit of one model

`examples/claude-account-usage.py` gets every limit on your account, including a limit for a single model, and doesn't need an active session. It publishes to the same topic, `usage.claude`, so use only one of the two scripts. It needs Python 3.9 or later and `curl`.

This script reads the Claude Code sign-in token from the macOS keychain and sends it to `api.anthropic.com`. That endpoint is undocumented and can change without notice. The token goes to no other host, and never into a file or onto a command line. The script never renews the token. When the token has expired, the script keeps the limits from its last run, and the title says `Usage (old limits)`.

The script also reads the Claude Code session logs on this Mac to count today's tokens. From each record it takes only the token counts, the model name, the time and two identifiers. Nothing from the logs leaves the Mac.

Run it on a timer, for example every 5 minutes from a launchd agent, with `LEDGECTL` set to the path of `ledgectl`.

Besides the limits, the script publishes:

- A window named `Today`, with the usage since midnight as a share of one seventh of the week. At 100% you've used one day's share.
- `Burn`, the usage of the last hour, in percent of the week per hour. The text below it compares that with the rate that would last until the weekly reset: `Low`, `On track`, `High` or `Too high`. It needs 10 minutes of samples.
- `Tokens`, all of today's tokens in the session logs, including cache reads.
- `API value`, what those tokens would cost at the API prices of 2026-12-10, which are kept as a table in the script. This isn't a charge on a subscription plan. `Today, in part` means that some model had no price in the table.
- `7 days`, one bar for each of the last 7 days in percent of the week, with a line at one seventh. The script only knows about the days on which it ran.

The script keeps its history in the topic `usage.claude-state`.

## Facts and bars in the usage widget

The value of a `core.usage` widget can also have `stats` and `series`. A tile with 7 or more rows shows them below the windows. So does a 5- or 6-row tile that puts the windows side by side, which needs 8 columns for one or two windows, 12 for three and 16 for four.

```json
{"windows": [{"label": "Weekly", "used": 22}],
 "stats": [{"label": "Burn", "value": "0.8%/h", "detail": "On track", "color": "#30D158"}],
 "series": {"label": "7 days", "values": [4, 11, 19, 8, 0, 13, 9], "labels": ["F", "S", "S", "M", "T", "W", "T"], "mark": 14.29}}
```

- `stats` has at most 4 items. Each one has a `label` and a `value` as text, and an optional `detail` and `color`.
- `series` has at most 31 `values`. The `labels` are optional, one per value, with at most 3 characters each.
- A bar above the `mark` is orange, and the last bar is green.
