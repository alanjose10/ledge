import LedgeCore
import Foundation
import Synchronization

/// Runs the `timer` action. Tests of the action runner give a fake.
public protocol TimerControlling: Sendable {
    func perform(_ op: TimerOp, id: String) async throws
}

struct UnknownTimer: FixedCauseError {
    var cause: String { "no timer" }
}

/// One alarm at a wall-clock date. A new call replaces the earlier alarm, and nil cancels it.
public protocol WallClockAlarm: Sendable {
    func set(_ date: Date?, fire: @escaping @Sendable () -> Void)
}

/// A wall-clock deadline counts the time of a sleep, and the system moves it when the clock changes, so the alarm
/// fires at the date and not after an amount of process time.
public final class DispatchWallClockAlarm: WallClockAlarm {
    private let queue = DispatchQueue(label: "io.github.alanjose10.Ledge.timer-alarm")
    private let source = Mutex<(any DispatchSourceTimer)?>(nil)

    public init() {}

    public func set(_ date: Date?, fire: @escaping @Sendable () -> Void) {
        source.withLock { current in
            current?.cancel()
            current = nil
            guard let date else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler(handler: fire)
            timer.schedule(wallDeadline: Self.wallTime(date), leeway: .milliseconds(100))
            timer.resume()
            current = timer
        }
    }

    static func wallTime(_ date: Date) -> DispatchWallTime {
        let interval = date.timeIntervalSince1970
        let seconds = interval.rounded(.down)
        return DispatchWallTime(timespec: timespec(tv_sec: Int(seconds), tv_nsec: Int((interval - seconds) * 1e9)))
    }
}

/// Keeps App Nap off while a timer runs. Tests give a fake.
public protocol AppNapGuarding: Sendable {
    func hold(_ active: Bool)
}

/// App Nap can delay a timer of an agent app that is never active by many seconds, and the tile shows a running
/// 0:00 until the service publishes the end.
public final class ProcessActivityNapGuard: AppNapGuarding {
    private let activity = Mutex<(any NSObjectProtocol)?>(nil)

    public init() {}

    public func hold(_ active: Bool) {
        activity.withLock { current in
            if active, current == nil {
                current = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep, reason: "A dashboard timer runs.")
            } else if !active, let token = current {
                ProcessInfo.processInfo.endActivity(token)
                current = nil
            }
        }
    }
}

/// Keeps the state of each `core.timer` of the layout in `timer.<widget id>`. The topic value is the saved state, so
/// a timer continues over a reload and a restart.
///
/// Each call changes `states` with no suspension point, then writes the topics. `sync` writes again when another
/// call changed a state while a write was waiting, so the topic always ends at the last state.
public actor TimerService: TimerControlling {
    private let store: StateStore
    private let notifier: any TimerNotifying
    private let alarm: any WallClockAlarm
    private let napGuard: any AppNapGuarding
    private let now: @Sendable () -> Date

    private var entries: [String: TimerEntry] = [:]
    /// Idle has no key.
    private var states: [String: TimerState] = [:]
    private var loaded = false

    public init(
        store: StateStore, notifier: any TimerNotifying, alarm: any WallClockAlarm = DispatchWallClockAlarm(),
        napGuard: any AppNapGuarding = ProcessActivityNapGuard(), now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.notifier = notifier
        self.alarm = alarm
        self.napGuard = napGuard
        self.now = now
    }

    /// Sets the timers of the layout. Nil means no layout loaded: the timers stay.
    public func apply(timers map: [String: TimerEntry]?) async {
        guard let map else { return }
        // The first call loads the saved states. An end that passed before the start sends no notification
        // because it comes late; an end the alarm missed while the app runs still does.
        let restored = await loadIfNeeded()
        let current = now()
        let ended = advance(now: current, notifying: restored == nil)
        var changed = ended.changed
        for (id, state) in states.sorted(by: { $0.key < $1.key }) {
            let next = map[id].map { state.adjusted(toMinutes: $0.minutes) } ?? .idle
            if next != state {
                set(id, next, from: state)
                changed.insert(id)
            }
        }
        entries = map
        LedgeLog.timer.info("Timers: \(map.count, privacy: .public) in the layout, \(self.states.count, privacy: .public) not idle.")
        updateAlarm()
        for topic in restored ?? [] { await store.delete(topic) }
        for id in changed.sorted() { await sync(id) }
        for label in ended.labels { await notifier.notify(label: label) }
    }

    /// Ends each timer whose end time passed. The alarm and the wake call it.
    public func check() async {
        let ended = advance(now: now(), notifying: true)
        updateAlarm()
        for id in ended.changed.sorted() { await sync(id) }
        for label in ended.labels { await notifier.notify(label: label) }
    }

    public func perform(_ op: TimerOp, id: String) async throws {
        guard let entry = entries[id] else { throw UnknownTimer() }
        let current = now()
        let state = (states[id] ?? .idle).advanced(now: current)
        let next: TimerState
        switch op {
        case .reset: next = state.reset()
        case .select(let minutes):
            guard let original = entry.minutes,
                  let choice = TimerState.selected(minutes: minutes, defaultMinutes: original)
            else { throw UnknownTimer() }
            next = choice
        case .toggle:
            if state.canStart, entry.minutes == nil { throw UnknownTimer() }
            next = state.toggled(now: current, duration: TimeInterval(entry.minutes ?? 0) * 60)
        }
        // An end that the alarm did not handle yet notifies before the op.
        let ended = advance(now: current, notifying: true)
        var changed = ended.changed
        if next != state {
            set(id, next, from: state)
            changed.insert(id)
        }
        updateAlarm()
        for changedID in changed.sorted() { await sync(changedID) }
        for label in ended.labels { await notifier.notify(label: label) }
        if state.canStart, case .running = next { await notifier.prepare() }
    }

    /// Reads the saved states once. Returns the topics to delete, which hold a bad value or id, for the call that
    /// loaded them, and nil for each later call.
    private func loadIfNeeded() async -> [Topic]? {
        guard !loaded else { return nil }
        let saved = await store.list(prefix: "timer.")
        guard !loaded else { return nil }
        loaded = true
        var bad: [Topic] = []
        for entry in saved {
            let id = String(entry.topic.name.dropFirst("timer.".count))
            if TimerConfig.topic(forWidgetID: id) != nil, let state = TimerState(value: entry.value) {
                states[id] = state
            } else {
                bad.append(entry.topic)
            }
        }
        LedgeLog.timer.info("Timers restored: \(self.states.count, privacy: .public), \(bad.count, privacy: .public) bad.")
        return bad
    }

    private func advance(now current: Date, notifying: Bool) -> (changed: Set<String>, labels: [String]) {
        var changed: Set<String> = []
        var labels: [String] = []
        for (id, state) in states.sorted(by: { $0.key < $1.key }) {
            let next = state.advanced(now: current)
            guard next != state else { continue }
            set(id, next, from: state)
            changed.insert(id)
            if notifying, case .finished(_, let endedAt, _) = next, TimerState.notifies(endedAt: endedAt, now: current) {
                labels.append(entries[id]?.label ?? TimerConfig.defaultLabel)
            }
        }
        return (changed, labels)
    }

    private func set(_ id: String, _ next: TimerState, from state: TimerState) {
        states[id] = next == .idle ? nil : next
        LedgeLog.timer.info("Timer state: \(state.logName, privacy: .public) to \(next.logName, privacy: .public).")
        LedgeLog.timer.debug("Timer id: \(id, privacy: .private)")
    }

    private func updateAlarm() {
        let next = states.values.compactMap { state -> Date? in
            if case .running(_, let endsAt, _) = state { return endsAt }
            return nil
        }.min()
        alarm.set(next) { [weak self] in
            Task { await self?.check() }
        }
        napGuard.hold(next != nil)
    }

    private func sync(_ id: String) async {
        guard let topic = TimerConfig.topic(forWidgetID: id) else { return }
        while true {
            let target = states[id] ?? .idle
            if let value = target.value {
                do {
                    try await store.publish(topic, value)
                } catch {
                    LedgeLog.timer.error("Cannot store the timer state.")
                    return
                }
            } else {
                await store.delete(topic)
            }
            if (states[id] ?? .idle) == target { return }
        }
    }
}

private extension TimerState {
    var logName: String {
        switch self {
        case .idle: "idle"
        case .ready: "ready"
        case .running: "running"
        case .paused: "paused"
        case .finished: "finished"
        }
    }
}
