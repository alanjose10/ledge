# Command line and custom data

[← Ledge](../README.md) · [ledgectl](#ledgectl) · [Topic widgets](#topic-widgets)

## ledgectl

`ledgectl` is the command line client for the app. It lives in `Ledge.app/Contents/MacOS/ledgectl`.

- After `brew install --cask alanjose10/ledge/ledge`, Homebrew links `ledgectl` into its `bin` folder (`/opt/homebrew/bin` or `/usr/local/bin`), so it's already on your `PATH`.
- With a source build, it lives at `build/Ledge.app/Contents/MacOS/ledgectl`. Run `make app` and then `make install` to put a link to it in `~/.local/bin`, and make sure `~/.local/bin` is on your `PATH`.

```sh
ledgectl ping                                         # prints ok when the app runs
ledgectl publish build.status '{"text":"green"}'      # sets the value of a topic
ledgectl publish build.status '{"text":"busy"}' --ttl 60  # the value expires after 60 s
echo '"from stdin"' | ledgectl publish build.message - # reads the value from stdin
ledgectl state get build.status                       # prints the value as JSON
ledgectl state list build                             # prints each topic that starts with "build"
ledgectl state delete build.status                    # removes the topic
ledgectl state watch 'build.*'                        # prints each change until you stop it
ledgectl page Work                                    # shows the page "Work"
ledgectl page next                                    # shows the next page (or "previous")
ledgectl reload                                       # loads layout.json again
ledgectl layout problems                              # prints each problem of the layout
ledgectl version                                      # prints the version, for example "Ledge 0.2.0"
ledgectl help                                         # prints the usage
```

`ledgectl version` (or `--version`) prints the same line as the bottom of the [menu](dashboard.md#the-menu-bar-item), such as `Ledge 0.2.0` for a release or `Ledge 0.2.0 (source build)` for a build from source. It reads the `Info.plist` of the app bundle that holds it, also through the Homebrew link or the `make install` link, so it works when the app doesn't run. A `ledgectl` that isn't in an app bundle, such as `.build/debug/ledgectl`, prints `Ledge (unknown version)`.

`ledgectl claude-hook` with no other argument is the hook command for Claude Code, so don't run it yourself. See [Claude Code hooks](sessions.md#claude-code-hooks).

Values are JSON. A bare word isn't JSON, so wrap a string in double quotes: `'"hello"'`.

`state list` prints one line per topic: the topic name, a tab, and the value. A reply is at most 1 MiB, and if the list is larger, `state list` fails with `too_large`. Give a prefix to list fewer topics. Requests are capped at 1 MiB too, and a larger publish fails with `too_large`.

`state watch` prints `set`, the topic and the value, or `removed` and the topic, separated by tabs. Its pattern is a single topic, a prefix that ends with `.*`, or `*` for all topics. At most 32 `state watch` commands can run at the same time, and the next one fails with `too_large: too many subscribers`.

Exit codes:

| Code | Meaning |
|---|---|
| `0` | The command succeeded. |
| `1` | The command failed. `ledgectl` prints the error code and a message, for example `ledgectl: not_found: topic not found`. |
| `2` | The app does not run. |

`layout problems` prints one line per widget problem: the widget id, the page index (from 0) and a code, separated by tabs. The codes are `unknown-type`, `out-of-bounds`, `unsupported-size`, `overlap` and `bad-config`. If the layout file doesn't load, the only line is `-`, `-` and a code that starts with `file-`. Before the first load, the line has the code `not-loaded`.

The list stops after 500 problems, and a last line `-`, `-`, `more` shows that it was cut. In the id, any character that isn't printable ASCII shows as `?`, and an id longer than 256 bytes is cut and ends with `...`. The command exits with `0` and prints nothing when the layout has no problems, and exits with `1` when it has some.

Set `LEDGE_SOCKET` to use a different socket path.

## Topic widgets

Status List and [Usage](usage.md#usage-widget) read a topic from the state store. Set `topic` to its name. The optional `placeholder` appears in dim text if the topic has no usable value.

`core.status-list` shows one row per item, where `state` is `ok`, `warn`, `error`, `running` or `idle`:

```json
{ "id": "services", "type": "core.status-list", "frame": [14, 5, 8, 4],
  "config": { "topic": "services.status", "placeholder": "No services" } }
```

```sh
ledgectl publish services.status '{"items":[{"label":"api","state":"ok"},{"label":"db","state":"warn","detail":"slow"}]}'
```

A `core.button` with a `stateTopic` changes its look based on the value of that topic. The value is an object with optional `icon`, `label`, `color` and `badge` fields:

```json
{ "id": "mute", "type": "core.button", "frame": [22, 5, 2, 2],
  "config": { "icon": "mic", "label": "Mic", "stateTopic": "mic.state",
              "action": { "kind": "shortcut", "name": "Toggle Mic" } } }
```

```sh
ledgectl publish mic.state '{"icon":"mic.slash","label":"Muted","color":"#FF3B30"}'
ledgectl publish mic.state '{"badge":3}'
```

### Status page example

The [status script](../examples/status-feed.sh) publishes a summary and a separate list of local services. Add this object to the `pages` array in your layout.

```json
{
  "name": "Status",
  "widgets": [
    { "id": "mac-status", "type": "core.status-list", "frame": [0, 0, 12, 4],
      "config": { "topic": "mac.status", "placeholder": "No Mac data" } },
    { "id": "local-services", "type": "core.status-list", "frame": [12, 0, 12, 4],
      "config": { "topic": "dev.services", "placeholder": "No services" } }
  ]
}
```

- `mac.status` shows the power source, battery charge if available, and disk use. With `LEDGE_GITHUB=1`, it also shows how many pull requests need your review.
- `dev.services` shows one row per local port in `LEDGE_PORTS`.

The script still publishes the individual `mac.power`, `mac.disk` and optional `github.reviews` topics for other clients.

```sh
LEDGE_PORTS="db:5432 api:8080" examples/status-feed.sh --loop 60
```

Each value has a time limit of 300 seconds, so a stopped script doesn't leave old data behind. The port checks use `127.0.0.1`. Only `LEDGE_GITHUB=1` sends a request off the Mac, through `gh`. Set `LEDGE_DRY_RUN=1` to print each command and publish nothing.
