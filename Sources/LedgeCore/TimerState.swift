import Foundation

public enum TimerOp: Sendable, Hashable {
    case toggle, reset
    case select(minutes: Int)
}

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
    case ready(duration: TimeInterval, defaultMinutes: Int)
    case running(duration: TimeInterval, endsAt: Date, defaultMinutes: Int? = nil)
    case paused(duration: TimeInterval, left: TimeInterval, defaultMinutes: Int? = nil)
    case finished(duration: TimeInterval, endedAt: Date, defaultMinutes: Int? = nil)

    public static func selected(minutes: Int, defaultMinutes: Int) -> TimerState? {
        guard TimerConfig.presetMinutes.contains(minutes), TimerConfig.minutesRange.contains(defaultMinutes) else { return nil }
        return minutes == defaultMinutes ? .idle : .ready(duration: TimeInterval(minutes) * 60, defaultMinutes: defaultMinutes)
    }

    public var duration: TimeInterval? {
        switch self {
        case .idle: nil
        case .ready(let seconds, _), .running(let seconds, _, _), .paused(let seconds, _, _), .finished(let seconds, _, _):
            seconds
        }
    }

    // A preset survives a reload only if the layout still has the same default.
    private var defaultMinutes: Int? {
        switch self {
        case .idle: nil
        case .ready(_, let minutes): minutes
        case .running(_, _, let minutes), .paused(_, _, let minutes), .finished(_, _, let minutes): minutes
        }
    }

    public var canStart: Bool {
        switch self {
        case .idle, .ready: true
        case .running, .paused, .finished: false
        }
    }

    /// A timer that ended more than this long ago gives no notification.
    public static let lateLimit: TimeInterval = 10

    public static func notifies(endedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(endedAt) <= lateLimit
    }

    public func advanced(now: Date) -> TimerState {
        if case .running(let duration, let endsAt, let minutes) = self, endsAt <= now {
            return .finished(duration: duration, endedAt: endsAt, defaultMinutes: minutes)
        }
        return self
    }

    public func toggled(now: Date, duration: TimeInterval) -> TimerState {
        switch advanced(now: now) {
        case .idle:
            Self.durationRange.contains(duration) ? .running(duration: duration, endsAt: now.addingTimeInterval(duration)) : .idle
        case .ready(let own, let minutes):
            .running(duration: own, endsAt: now.addingTimeInterval(own), defaultMinutes: minutes)
        case .running(let own, let endsAt, let minutes):
            // A wall clock that stepped back makes endsAt - now exceed the duration; the parser rejects that.
            .paused(duration: own, left: min(endsAt.timeIntervalSince(now), own), defaultMinutes: minutes)
        case .paused(let own, let left, let minutes):
            .running(duration: own, endsAt: now.addingTimeInterval(left), defaultMinutes: minutes)
        case .finished: .idle
        }
    }

    public func reset() -> TimerState { .idle }

    /// A changed `minutes` resets the timer. A nil `minutes` keeps it.
    public func adjusted(toMinutes minutes: Int?) -> TimerState {
        guard let minutes else { return self }
        if let defaultMinutes { return minutes == defaultMinutes ? self : .idle }
        return duration == TimeInterval(minutes) * 60 ? self : .idle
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
        var original: Int?
        if value["defaultMinutes"] != nil {
            guard let n = number("defaultMinutes"), let minutes = Int(exactly: n),
                  TimerConfig.minutesRange.contains(minutes),
                  TimerConfig.presetMinutes.contains(where: { TimeInterval($0) * 60 == duration })
            else { return nil }
            original = minutes
        }
        switch name {
        case "ready":
            guard let original else { return nil }
            self = .ready(duration: duration, defaultMinutes: original)
        case "running":
            guard let endsAt = date("endsAt") else { return nil }
            self = .running(duration: duration, endsAt: endsAt, defaultMinutes: original)
        case "paused":
            guard let left = number("left"), left > 0, left <= duration else { return nil }
            self = .paused(duration: duration, left: left, defaultMinutes: original)
        case "finished":
            guard let endedAt = date("endedAt") else { return nil }
            self = .finished(duration: duration, endedAt: endedAt, defaultMinutes: original)
        default:
            return nil
        }
    }

    /// The topic value. Idle has none.
    public var value: JSONValue? {
        guard let duration else { return nil }
        var fields: [String: JSONValue] = ["duration": .number(duration)]
        if let defaultMinutes { fields["defaultMinutes"] = .number(Double(defaultMinutes)) }
        switch self {
        case .idle: return nil
        case .ready:
            fields["state"] = .string("ready")
        case .running(_, let endsAt, _):
            fields["state"] = .string("running")
            fields["endsAt"] = .number(endsAt.timeIntervalSince1970)
        case .paused(_, let left, _):
            fields["state"] = .string("paused")
            fields["left"] = .number(left)
        case .finished(_, let endedAt, _):
            fields["state"] = .string("finished")
            fields["endedAt"] = .number(endedAt.timeIntervalSince1970)
        }
        return .object(fields)
    }
}
