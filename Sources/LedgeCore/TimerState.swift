import Foundation

public enum TimerOp: String, Sendable, Hashable { case toggle, reset }

public struct TimerEntry: Sendable, Equatable {
    public var minutes: Int?
    public var label: String

    public init(minutes: Int?, label: String) {
        self.minutes = minutes
        self.label = label
    }
}

public enum TimerRoster {
    /// The `core.timer` widgets with a valid topic id, also those with a problem. `minutes` is nil when the widget has a
    /// problem or its config does not decode. The label is the config label when it can be read, also for a widget
    /// with a problem, because the end notification shows it. Nil when no layout is loaded.
    public static func entries(_ layout: ValidatedLayout?) -> [String: TimerEntry]? {
        guard let layout else { return nil }
        var map: [String: TimerEntry] = [:]
        for widget in layout.widgets(ofType: "core.timer") where TimerConfig.topic(forWidgetID: widget.spec.id) != nil {
            let minutes = widget.problem == nil ? (try? widget.spec.config.decode(TimerConfig.self))?.minutes : nil
            map[widget.spec.id] = TimerEntry(minutes: minutes, label: TimerConfig.label(in: widget.spec.config))
        }
        return map
    }
}

/// The state of one timer. It holds no clock: every transition takes `now`.
public enum TimerState: Sendable, Equatable {
    case idle
    case running(duration: TimeInterval, endsAt: Date)
    case paused(duration: TimeInterval, left: TimeInterval)
    case finished(duration: TimeInterval, endedAt: Date)

    /// A timer that ended more than this long ago gives no notification.
    public static let lateLimit: TimeInterval = 10

    public static func notifies(endedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(endedAt) <= lateLimit
    }

    public func advanced(now: Date) -> TimerState {
        if case .running(let duration, let endsAt) = self, endsAt <= now {
            return .finished(duration: duration, endedAt: endsAt)
        }
        return self
    }

    public func toggled(now: Date, duration: TimeInterval) -> TimerState {
        switch advanced(now: now) {
        case .idle:
            Self.durationRange.contains(duration) ? .running(duration: duration, endsAt: now.addingTimeInterval(duration)) : .idle
        case .running(let own, let endsAt):
            // A wall clock that stepped back makes endsAt - now exceed the duration; the parser rejects that.
            .paused(duration: own, left: min(endsAt.timeIntervalSince(now), own))
        case .paused(let own, let left): .running(duration: own, endsAt: now.addingTimeInterval(left))
        case .finished: .idle
        }
    }

    public func reset() -> TimerState { .idle }

    /// A changed `minutes` resets the timer. A nil `minutes` keeps it.
    public func adjusted(toMinutes minutes: Int?) -> TimerState {
        guard let minutes else { return self }
        switch self {
        case .idle: return .idle
        case .running(let duration, _), .paused(let duration, _), .finished(let duration, _):
            let (seconds, overflow) = minutes.multipliedReportingOverflow(by: 60)
            return !overflow && duration == TimeInterval(seconds) ? self : .idle
        }
    }

    private static let durationRange: ClosedRange<TimeInterval> = 60...86_400
    private static let dateRange: ClosedRange<TimeInterval> = 0...1e11

    /// Parses an untrusted topic value. Anything outside the bounds gives nil.
    public init?(value: JSONValue) {
        guard case .object = value, case .string(let name)? = value["state"],
              case .number(let duration)? = value["duration"],
              duration.isFinite, Self.durationRange.contains(duration)
        else { return nil }
        func number(_ key: String) -> Double? {
            if case .number(let n)? = value[key], n.isFinite { return n }
            return nil
        }
        func date(_ key: String) -> Date? {
            guard let n = number(key), Self.dateRange.contains(n) else { return nil }
            return Date(timeIntervalSince1970: n)
        }
        switch name {
        case "running":
            guard let endsAt = date("endsAt") else { return nil }
            self = .running(duration: duration, endsAt: endsAt)
        case "paused":
            guard let left = number("left"), left > 0, left <= duration else { return nil }
            self = .paused(duration: duration, left: left)
        case "finished":
            guard let endedAt = date("endedAt") else { return nil }
            self = .finished(duration: duration, endedAt: endedAt)
        default:
            return nil
        }
    }

    /// The topic value. Idle has none.
    public var value: JSONValue? {
        switch self {
        case .idle: nil
        case .running(let duration, let endsAt):
            .object(["state": .string("running"), "duration": .number(duration), "endsAt": .number(endsAt.timeIntervalSince1970)])
        case .paused(let duration, let left):
            .object(["state": .string("paused"), "duration": .number(duration), "left": .number(left)])
        case .finished(let duration, let endedAt):
            .object(["state": .string("finished"), "duration": .number(duration), "endedAt": .number(endedAt.timeIntervalSince1970)])
        }
    }
}
