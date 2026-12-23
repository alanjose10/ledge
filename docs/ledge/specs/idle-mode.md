# Ledge: Idle Mode — Design

Status: approved for build on 2026-12-23. Branch `alan/idle-mode`.

## 1. Intent

The Mac mini often runs as a server with its displays asleep. Nobody sees the dashboard then, but Ledge continues
to draw it. The owner wants Ledge to use almost no CPU and less memory in that state.

## 2. Facts (2026-12-23)

- In server mode, macOS still lists the Edge as online, but asleep. Its USB touch device stays attached.
  A check for a missing Edge is thus not sufficient.
- Ledge used about 25% of one core with the displays asleep, and 27% on average over 35 hours.
- Memory: Ledge 154 MB. Its WebKit processes about 660 MB (matched by start time, not by a parent link).
- Private copies of the app, half-size simulator, no web tile: all tiles 10.3%, pet 6.5%, system graph 0.9%,
  each other tile 0.0%. The pet draws 5 times each second. The rest of the 25% has no measured cause.
- `SessionConditionsMonitor` knows `displaysAsleep`. Only the touch code reads it. It does not read the state at start.
- With no target display, the panel orders out. No code stops the tile loops or the services.

## 3. Approaches

- **Pause the content and the feeds inside the app (chosen by the owner).** The hooks and the timers continue.
- **Quit the app, and start it at wake.** Rejected: the socket, the Claude hooks and the timers stop.
- **Order the panel out only.** Rejected: the services and tile loops continue. An unlocked panel can also come back
  on a different Space.

## 4. Design

### 4.1 States

| State | When | Tiles | Feeds |
|---|---|---|---|
| active | not idle | all | on |
| paused | idle for less than 10 minutes | web tiles only, hidden | off |
| unloaded | idle for 10 minutes or more | none | off |

- Idle: the displays sleep, or no target display exists and the simulator window is closed.
- An open simulator does not prevent idle while the displays sleep.
- A web tile in an "Open Web Tile" window prevents `unloaded`, so that a login in progress stays. The state can
  become `unloaded` after that window closes. [call]
- The end of idle gives `active` at once, from each state.

### 4.2 What stops

- Feeds: attention, GitHub, weather and calendar. Their topics keep their last value or expire by their TTL.
- Tiles leave the view tree, so their loops end. The system graph starts empty at wake.
- The unload releases the web pages. At wake, each web tile loads its config URL again. Playback does not start
  again unless `autoplay` is on and the page starts it.

### 4.3 What stays on

The socket, `ledgectl`, the Claude hooks, the timers and their notifications, the state file, the volume and
brightness services, the menu bar item, and the touch code.
The Edge can remove its touch device while it sleeps. A touch then cannot wake the displays.

### 4.4 Wake

- Each feed refreshes at once.
- The panel stays ordered in during display sleep, so it keeps its Space. Only its content goes. [call]
- A missed wake notification must not leave the dashboard black. The app reads the sleep state of the
  displays at start and each 30 s, also while active, and corrects its state. The touch gate gets the same state. [call]

### 4.5 Private mode

Private mode never becomes idle, so checks with the simulator do not change.

## 5. Non-goals

- "Dashboard Off" does not start idle.
- A lower CPU use of the pet while the dashboard is active. This is a separate follow-up.
- No new setting and no config field.

## 6. Success

With the displays asleep for more than 10 minutes: Ledge uses less than 2% of one core over 60 s, and its web
content processes are gone. [call]

## 7. Decision log

- 2026-12-23: The owner approved the design. No music plays in server mode, so the web tile unloads after 10 minutes.
- 2026-12-23: The review found that a poll only while idle cannot correct a missed sleep notification. The poll now
  runs in each state, and it corrects the touch gate too.
- 2026-12-23: The log of a real sleep shows that the Edge removes its touch device at sleep and adds it at wake.
  Section 4.3 no longer says that a touch wakes the displays.
