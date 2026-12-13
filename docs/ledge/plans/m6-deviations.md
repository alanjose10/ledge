# Milestone 6 deviations log

Each line records one departure from the M6 plan or spec, with its date.

- 2026-12-12: `edgeBrightnessGap` and `frameGap` are in the non-generic `LevelGaps`, because a generic type cannot have static stored properties.
- 2026-12-12: The other-app sink clears its window at a momentum end or at the next gesture start, not at a scroll end.
- 2026-12-12: One `refreshConditions()` builds the touch gate inputs for a touch and for a frame tick.
- 2026-12-12: The services start after the stale level topics are deleted.
- 2026-12-12: The gesture-window lifecycle is one pure `EdgeCore` helper that both sinks use.
- 2026-12-12: The decision rules of Tasks 13 to 15 are in tested `EdgeCore` types. The AppKit glue stays thin.
- 2026-12-12: `TouchInjector` has `dashboardOn`, which `DisplayManager` sets.
- 2026-12-12: After a read-back that differs, the brightness service does not set the old value again when a newer value waits.
- 2026-12-12: The `IOAVService` transport refuses each write that is not a VCP 0x10 get or set to address 0x37, offset 0x51.
- 2026-12-12: The stale delete of both level topics runs in each mode that is not private, not only when the app controls the volume.
- 2026-12-12: `OtherAppSink` also drops a scroll `began` when the poster is not available. It uses the `at` point for each output, and it calculates the window location of each gesture event from the kept window origin.
- 2026-12-12: A page change also ignores the rest of a touch that is down, as a screen change does. Thus the next sample cannot start a press on the new page.
- 2026-12-12: `TouchInterpreter` has `flingVelocity`, so the injector can log the fling speed at the debug level.
- 2026-12-12: The panel sink keeps the scroll view up to the momentum end or the next scroll start, as the other-app sink does. It keeps a weak reference to the view.
- 2026-12-12: Off ends typing mode through `WebTyping.shared.end(.dashboardOff)`, not through `typingHost.endTyping()`. A direct host call leaves `WebTyping` in typing mode, with its monitors and the tile highlight. `TypingGate.EndReason` has the new case `dashboardOff`.
- 2026-12-12: The slider icon uses the fill variant of its SF Symbol, as Control Center does. The size rule uses the new case `SizeRule.atLeastOneOf`. The icon and the percent sit in an end zone of `min(short side, length / 2)`, so the two ends of a near-square pill do not overlap. `WidgetTheme` has the new color `sliderTrack`.
- 2026-12-12: The slider pill radius is half the short side, but at most 86 points times `unit` (`SliderGeometry.maxCornerRadius`). The value 86 is half a one-row tile of the default grid, so 1xN and Nx1 tiles stay full pills and a 2x2 tile is not a circle. The icon and the percent on the fill use `WidgetTheme.highlight`, not `blue`, as the reference shows.
- 2026-12-12: After a drag, the slider keeps the last drag level on the pill until the next topic update, for at most 1 s (`SliderLift`). Then it follows the topic again. Spec 7.5 lets the pill follow the topic at the lift, but the brightness topic changes only after the read-back, so the pill showed the old level for 120 to 200 ms.
- 2026-12-12: A drag that starts on the speaker icon of a `volume` slider with `muteTap` changes the level, as a track drag does. Only a tap on the icon toggles the mute. The plan let a start on the icon only toggle the mute. The icon zone is a full end square of the pill, so at a low volume the fill end was in it, and a drag there did nothing.
- 2026-12-12: The panel sink logs the scroll target and a summary of each momentum at the debug level. This log is temporary. It is for the check of Task 17 on the Edge, because the momentum in the YouTube Music tile did not move the page there. Off the Edge, a spike showed that `WKWebView` follows the momentum events from `scrollWheel(with:)`.
- 2026-12-12: Each panel scroll event now has a timestamp from `ScrollEventValues.timestamp(uptime:)`. Spec 6.4 does not set one, and a new `CGEvent` has 0. With 0, WebKit does not start the rubber band snap-back during momentum, so a fling to the end of a web page left a gap.
- 2026-12-12: The location of each panel scroll event is now `ScrollEventValues.windowlessLocation`, not the global Quartz point of the finger. The event has no window, so AppKit gives its global point as `locationInWindow`. WebKit then found no inner scroller, so a page that scrolls an inner part, as YouTube Music does, did not scroll.

## Owner checks on the Edge, 2026-12-12

- Momentum: works on a long local test page. The first run failed: a fling left the page stretched past the end. The scroll events had timestamp 0. WebKit starts the snap-back in momentum only with a non-zero timestamp. Fixed in 5982ba0.
- Web tile scroll in YouTube Music: it never worked by touch, also before milestone 6. The windowless scroll event had a global location, so WebKit found no inner scroller. Fixed in 5982ba0. Vertical scroll and momentum now work.
- Volume slider: a drag failed at low volume. The speaker icon zone, the full end square of the pill, took the drag. Now a drag along the slider moves the level also from the icon. A tap on the icon still mutes (785dff0).
- Edge brightness slider: pass. Mute tap: pass.
- Dashboard On/Off: pass. The owner asked for a switch like other macOS menu items. The menu now has a first row **Dashboard** with a self-drawn switch (cd9003f, 0b1d946).
- Touch Other Apps: pass.
- Not done yet: the full work day (spec section 18). The rest of the README manual checklist: headphones, sleep and wake, unplug, VoiceOver and Accessibility removal.
- Parked by the owner: a sideways scroll inside web tiles. A sideways swipe still changes the page. Revisit later.
