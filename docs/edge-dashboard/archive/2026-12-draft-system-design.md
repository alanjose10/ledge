# Edge Dashboard for macOS — System Design

Status: draft for discussion. Nothing here has been tested against real Xeneon Edge
hardware yet; items that depend on the hardware are marked **[verify]**.

## 1. Goal

A native macOS app that turns a Corsair Xeneon Edge (2560×720 touch strip) into an
always-present productivity dashboard: a grid of widgets and touch shortcuts, extendable
through plugins.

### Requirements

- **Sticky surface.** The dashboard is always on the Edge. It does not appear as an open
  app (no Dock icon, no Cmd-Tab entry, not in Mission Control) and does not move or
  change when swiping between desktops.
- **Free-form grid.** Any widget can be placed anywhere on a grid, at any supported size.
- **Plugin architecture.** New widgets, data sources and actions can be added without
  touching the core.
- **Productivity focus.** Music, Claude Code status, Stream Deck style shortcuts,
  calendar, clock, launcher, web widgets.

### Non-goals

- Hardware sensors (fan speed, temperatures), RGB, or any Corsair device control.
- Mac App Store distribution (the app needs HID access and cannot be sandboxed).
- Windows or Linux support.

## 2. Architecture overview

```
┌──────────────────────────── Host app (agent, no Dock icon) ───────────────────────────┐
│                                                                                       │
│  Shell (AppKit)            Grid engine              Widget runtime                    │
│  ├ DisplayManager          ├ Layout model           ├ Widget registry                 │
│  ├ DashboardPanel          ├ Pages / profiles       ├ Instance lifecycle              │
│  ├ Menu bar item           └ Edit mode              └ Per-instance config             │
│  └ Settings window                                                                    │
│                                                                                       │
│  Core services                                      Plugin host                       │
│  ├ StateStore (topic → JSON, pub/sub)               ├ Plugin discovery + manifests    │
│  ├ ActionRunner (keys, apps, URLs, scripts)         ├ Web widget bridge (WKWebView)   │
│  ├ TouchService (HID digitizer → window events)     └ Process supervisor              │
│  ├ NowPlayingService, CalendarService, …                                              │
│  └ Local API (Unix socket, JSON lines) ◄────────────┐                                 │
└─────────────────────────────────────────────────────┼─────────────────────────────────┘
                                                      │
        `edgectl` CLI ── Claude Code hooks, shell scripts, CI, cron, plugin processes
```

Three ideas carry the design:

1. **Everything on the grid is a widget; everything a widget shows comes from the
   StateStore; everything a widget does goes through the ActionRunner.** Built-in
   widgets use exactly the same interfaces plugins get.
2. **Pushing state into the dashboard is a one-line shell command.** Most integrations
   (Claude Code, builds, deploys) need no plugin code at all, only a hook that calls
   `edgectl`.
3. **The host owns permissions and hardware.** Plugins never talk to HID, never
   synthesize keystrokes themselves; they ask the host.

## 3. The sticky window

The dashboard is a single borderless `NSPanel` covering the Edge's screen.

| Requirement | Mechanism |
|---|---|
| Not an "open app" | `LSUIElement = true` (agent app): no Dock icon, no Cmd-Tab entry. A menu bar item gives access to settings, edit mode and quit. |
| Same on every desktop | `collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]` |
| Not in Mission Control / Exposé | `.stationary` plus a panel that is not a normal document window |
| Never steals focus | `.nonactivatingPanel` style mask and `canBecomeKey = false` by default. Tapping a shortcut must not deactivate the app you are working in, otherwise a "send ⌘⇧P" button would send it to the dashboard. The panel becomes key only while a widget needs text input. |
| Owns the whole screen | Window level just above the menu bar (`.mainMenu + 1`), with the panel sized to the full `screen.frame`. With "Displays have separate Spaces" on, macOS draws a menu bar on every display; at a lower level it would cover the top strip of the dashboard, a large loss on a screen this short. This level also keeps stray windows and the Dock from covering the dashboard. Menus and popovers from other apps still appear above it. The simulator window uses an ordinary floating level instead. |
| Survives unplug / replug / sleep | `DisplayManager` listens to `NSApplication.didChangeScreenParametersNotification`, re-identifies the Edge and re-attaches the panel. |

**Display identification.** The Edge is matched by display vendor/product ID and name,
with a manual "use this display" override in settings **[verify: actual IDs]**. If no
Edge is present the app can show a simulator window (2560×720, scaled) on any screen.
The simulator is also how the app is developed before the hardware arrives.

**Orientation.** The Edge can be mounted vertically. Layouts are stored per orientation
(landscape 2560×720, portrait 720×2560).

## 4. Grid and layout

- The screen is divided into a uniform grid. Default: **16 × 4 cells in landscape**
  (160 × 180 px each at native resolution), 4 × 16 in portrait. The grid size is a
  setting.
- A widget instance occupies a rectangle of cells: `{ x, y, w, h }`. Each widget type
  declares which sizes it supports (for example a shortcut button is 1×1, now-playing is
  4×2 or 6×4).
- **Pages.** A layout has multiple pages, swiped horizontally, like Stream Deck profiles.
- **Context profiles (later).** A page can be bound to a frontmost app, so the shortcut
  page changes when you switch from Xcode to a browser.
- **Edit mode.** Entered from the menu bar or a long press. Drag to move, drag a corner
  to resize, a widget gallery to add. Edit mode works with the mouse too, so touch is not
  required to set things up.
- **Persistence.** One human-readable JSON file in
  `~/Library/Application Support/EdgeDashboard/layout.json`. It can be hand-edited,
  version-controlled and shared.

```json
{
  "grid": { "columns": 16, "rows": 4 },
  "pages": [
    {
      "name": "Work",
      "widgets": [
        { "id": "a1", "type": "core.clock",        "frame": [0, 0, 3, 2],  "config": { "style": "digital" } },
        { "id": "a2", "type": "core.now-playing",  "frame": [3, 0, 5, 2],  "config": {} },
        { "id": "a3", "type": "claude.sessions",   "frame": [8, 0, 4, 4],  "config": {} },
        { "id": "a4", "type": "core.button",       "frame": [12, 0, 1, 1],
          "config": { "icon": "hammer", "action": { "kind": "keystroke", "keys": "cmd+b" } } }
      ]
    }
  ]
}
```

## 5. Plugin architecture

### 5.1 What a plugin can contribute

| Contribution | What it is | Example |
|---|---|---|
| **Widget** | A view placed on the grid | Now playing, Claude sessions, PR list |
| **Provider** | A background source that publishes state to topics | Poll GitHub, watch a file |
| **Action** | Something a button or widget can trigger | "Toggle mute in Zoom", "Run deploy" |

A plugin is a folder, `Something.edgeplugin/`, in
`~/Library/Application Support/EdgeDashboard/Plugins/`, described by a manifest:

```json
{
  "id": "com.example.github",
  "name": "GitHub",
  "version": "0.1.0",
  "widgets": [
    { "type": "github.prs", "name": "Pull requests", "sizes": [[4, 2], [4, 4]],
      "ui": "web", "entry": "prs/index.html", "configSchema": "prs/config.schema.json" }
  ],
  "providers": [
    { "id": "github.poller", "command": ["./bin/poller"], "publishes": ["github.prs"] }
  ],
  "actions": [
    { "id": "github.open-pr", "name": "Open PR in browser" }
  ],
  "permissions": ["network", "actions.open-url"]
}
```

### 5.2 Three tiers of extension, cheapest first

**Tier 0 — no plugin: push state from a script.**
`edgectl publish <topic> <json>` writes to the StateStore. Generic built-in widgets
(text, status list, progress, badge) can be bound to any topic in their config. This
covers a large share of "I want X on my dashboard" without writing a plugin.

**Tier 1 — web widgets.**
The widget UI is HTML/CSS/JS in a `WKWebView`, with a small injected bridge:

```js
edge.state.subscribe("github.prs", (value) => render(value));
edge.action.run({ kind: "open-url", url: pr.url });
edge.config.get();              // this instance's config
edge.widget.size;               // cells and pixels, for responsive layout
```

This is the main third-party plugin surface: any web developer can write one, they hot
reload, and a broken widget cannot crash the host. Cost: each web view carries memory
overhead, so the host shares one process pool and suspends web views on hidden pages.

**Tier 2 — provider processes.**
A plugin can ship an executable in any language. The host launches and supervises it and
talks JSON lines over stdin/stdout (same message format as the local socket). Providers
publish state and can register action handlers. This is the Stream Deck model, minus the
rendering.

**Built-in widgets** are native SwiftUI, compiled into the app, and written against the
same `Widget` protocol and the same StateStore/ActionRunner interfaces:

```swift
protocol WidgetDefinition {
    static var type: String { get }                 // "core.now-playing"
    static var supportedSizes: [GridSize] { get }
    associatedtype Config: Codable
    associatedtype Body: View
    @MainActor static func makeView(context: WidgetContext<Config>) -> Body
}

struct WidgetContext<Config> {
    let config: Config
    let size: GridSize
    let state: StateStore          // subscribe / publish
    let actions: ActionRunner
}
```

**Deliberately deferred:** loading third-party *native* code into the host process
(dynamic Swift bundles). It brings ABI and crash-isolation problems, and tiers 1–2 cover
the need. Revisit only if a real widget cannot be built as web UI.

### 5.3 StateStore

- A keyed store of JSON values: `topic → value`, with subscribe and publish.
- Topics are namespaced by plugin id (`claude.sessions`, `core.now-playing`).
- Values can carry a TTL so stale state disappears (a crashed build script should not
  leave "building…" on screen forever).
- Last values are persisted so the dashboard is populated immediately after launch.

### 5.4 ActionRunner

Built-in action kinds, usable by any button or widget:

| Kind | Mechanism | Permission |
|---|---|---|
| `keystroke` | `CGEvent` posted to the frontmost app | Accessibility |
| `open-app`, `open-url`, `open-file` | `NSWorkspace` | none |
| `shortcut` | Run a Shortcuts.app shortcut | none |
| `shell` | Run a command | none (user-authored only) |
| `applescript` | `NSAppleScript` | Automation, per target app |
| `media` | Play/pause, next, previous, volume | see §6.2 |
| `page` | Switch dashboard page | none |
| `multi` | Sequence of actions with delays | — |
| plugin-defined | Dispatched to the provider process that registered it | declared in manifest |

### 5.5 Local API and `edgectl`

- Unix domain socket at `~/Library/Application Support/EdgeDashboard/edge.sock`,
  file-permission protected (no TCP port, nothing reachable from the network).
- Protocol: newline-delimited JSON, request/response plus subscriptions.
- `edgectl` is a thin CLI over the socket:

```sh
edgectl publish build.status '{"state":"running","label":"api tests"}' --ttl 600
edgectl action run '{"kind":"page","name":"Meetings"}'
edgectl state get claude.sessions
```

### 5.6 Trust model

Plugins are code the user chose to install; provider processes run with the user's
privileges and are not sandboxed. What the host does enforce:

- Web widgets can only reach the host through the bridge, and only for the permissions
  declared in the manifest. Sensitive action kinds (`keystroke`, `shell`, `applescript`)
  require explicit user approval per plugin.
- Plugins never receive raw touch or HID data.
- Topic writes are restricted to the plugin's own namespace.

## 6. First-party widgets

### 6.1 Claude Code status

No plugin process needed. Claude Code hooks call `edgectl`, which updates one topic.

| Hook event | Session state shown |
|---|---|
| `SessionStart` | idle |
| `UserPromptSubmit`, `PreToolUse` | working |
| `Notification` | **needs you** (permission prompt or waiting for input) |
| `Stop` | done / idle |
| `SessionEnd` | removed |

Each hook receives JSON on stdin (session id, working directory, event name), which a
small script forwards: `edgectl claude-hook`. The widget lists sessions by project
folder with their state, and highlights any session that is waiting on you. That is the
one piece of information worth a dedicated screen. Model, cost and context usage can be
added from the status line JSON the same way. Tapping a session activates the terminal
app; focusing the exact tab is terminal-specific and deferred. **[verify: exact hook
payload fields against current Claude Code docs when implementing]**

### 6.2 Music / now playing

`NowPlayingService` publishes `core.now-playing` (title, artist, artwork, position,
playing) and handles `media` actions. It has swappable backends because the system-wide
route is fragile:

1. **Per-app scripting (first):** Spotify and Apple Music via AppleScript. Public,
   stable, needs the Automation permission once per app.
2. **System-wide (later):** the private MediaRemote framework, which Apple restricted in
   recent macOS versions; it needs a helper workaround and may break with OS updates.

### 6.3 The rest of the starter set

| Widget | Source |
|---|---|
| Shortcut button (Stream Deck style: icon, label, action, optional live state from a topic) | ActionRunner |
| Clock / date / world clocks | — |
| Calendar: next meeting, join button | EventKit |
| Launcher / app dock | NSWorkspace |
| Timer / pomodoro | — |
| Generic topic widgets: text, status list, progress, badge | StateStore |
| Web widget: any URL or local HTML | WKWebView |

## 7. Touch input — the main technical risk

macOS has no native touchscreen support. A USB touch digitizer is usually treated as an
absolute pointing device: touching the Edge would move the system cursor (often mapped
to the wrong display) and click, stealing the pointer from your work.

`TouchService` hides this behind one interface, with two strategies:

- **A. Pointer fallback.** Let macOS treat touches as mouse clicks. Zero work, but the
  cursor jumps to the Edge on every tap. Acceptable for the first milestone only.
- **B. Direct HID (target).** Open the digitizer with `IOHIDManager`, **seize** it so
  macOS stops moving the cursor, parse the touch reports (contact id, x, y, down/up),
  map coordinates to the panel, and deliver them to the window as synthetic events via
  `NSWindow.sendEvent`. SwiftUI buttons and web views then respond normally and the real
  cursor never moves. Requires the Input Monitoring permission.

Gestures needed: tap, long press, horizontal swipe (pages), vertical scroll inside a
widget. Multi-touch is not required.

**[verify with hardware]** whether the digitizer can be seized, its report format, and
whether coordinates need rotation in portrait. This is the first thing to prove once the
device arrives, because it decides how good the product feels.

## 8. Technology choices

| Area | Choice | Reason |
|---|---|---|
| Language / UI | Swift 6, SwiftUI for widgets, AppKit for the panel and display handling | Window behaviour this specific needs AppKit; widgets are quick in SwiftUI |
| Minimum OS | macOS 14 | Modern SwiftUI and Observation |
| Structure | Swift packages: `EdgeCore` (models, StateStore, protocol), `EdgeShell`, `EdgeWidgets`, `EdgePluginHost`, `edgectl` | Core is testable without a UI; `edgectl` shares the protocol types |
| Distribution | Developer ID signed and notarized, outside the App Store, not sandboxed | HID seizing, keystroke posting and running scripts are incompatible with the sandbox |
| Permissions | Accessibility (keystrokes), Input Monitoring (touch), Automation (music), Calendar | Requested lazily, when the first widget that needs each one is added |

## 9. Milestones

1. **Sticky grid.** Agent app, panel pinned to a chosen display (or simulator window),
   grid rendered from `layout.json`, clock + button + launcher widgets, mouse input.
2. **State and actions.** StateStore, ActionRunner, local socket, `edgectl`, generic
   topic widgets.
3. **Claude Code + music.** Hook script and sessions widget; now playing with Spotify
   and Apple Music backends.
4. **Touch.** Direct HID strategy on real hardware.
5. **Plugins.** Manifest loading, web widget bridge, provider process supervision.
6. **Edit mode.** Drag, resize, widget gallery, pages.

Milestones 1–3 need no Edge hardware and can be built against any second display.

## 10. Open questions

- Does the current iCUE for macOS interfere with the display or the touch device when
  installed alongside? **[verify]**
- Does macOS run the Edge at native 2560×720 or offer a HiDPI mode, and which reads
  better at that pixel density? **[verify]**
- Should web widgets be allowed network access by default, or only when declared?
  (Design above says declared.)
- Product name. "EdgeDashboard" is a placeholder used in paths.
