import CoreGraphics
import LedgeCore
import EventKit
import Foundation

/// The EventKit side of the calendar service. Tests give a fake, so no automatic test reads the Calendar data.
@MainActor protocol CalendarEventSource: AnyObject {
    var status: CalendarPermission.Status { get }
    /// The source posts this name when its events change.
    var changeNotification: Notification.Name { get }
    func requestFullAccess() async -> Bool
    func items(from start: Date, to end: Date) -> [CalendarItem]
    /// Makes a new event store: a store made before a grant reads no events.
    func renew()
}

@MainActor final class EventKitCalendarSource: CalendarEventSource {
    /// Made at the first read, so a layout with no calendar tile makes no EventKit store.
    private var cachedStore: EKEventStore?
    private var store: EKEventStore {
        if let cachedStore { return cachedStore }
        let made = EKEventStore()
        cachedStore = made
        return made
    }

    var status: CalendarPermission.Status { CalendarPermission.status }
    var changeNotification: Notification.Name { .EKEventStoreChanged }

    func requestFullAccess() async -> Bool {
        await CalendarPermission.request()
    }

    func items(from start: Date, to end: Date) -> [CalendarItem] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard let eventStart = event.startDate, let eventEnd = event.endDate else { return nil }
            let declined = event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
            return CalendarItem(
                title: event.title ?? "", calendar: event.calendar?.title ?? "",
                colorHex: CalendarService.hex(event.calendar?.cgColor), start: eventStart, end: eventEnd,
                isAllDay: event.isAllDay, declined: declined, cancelled: event.status == .canceled)
        }
    }

    func renew() {
        cachedStore = EKEventStore()
    }
}

/// Publishes the private `calendar.today` topic: at the start, at each change of the Calendar data, after a wake
/// and each minute. It writes the topic only when the value changes.
@MainActor public final class CalendarService {
    private let store: StateStore
    private let source: any CalendarEventSource
    private let interval: Duration
    private let now: () -> Date
    private let calendar: Calendar

    private var started = false
    private var loop: Task<Void, Never>?
    private var observer: (any NSObjectProtocol)?
    private var lastStatus: CalendarPermission.Status?
    /// The status at the last refresh, or when the source made its store. A store made before a grant reads no events.
    private var storeStatus: CalendarPermission.Status
    private var lastValue: JSONValue?
    /// A burst of change notifications gives one refresh in flight and at most one queued.
    private var changeRefreshing = false
    private var changePending = false
    /// Each publish waits for the one before it, so the store always ends with the last value.
    private var publishing: Task<Void, Never>?

    public convenience init(store: StateStore) {
        self.init(store: store, source: EventKitCalendarSource())
    }

    init(
        store: StateStore, source: any CalendarEventSource, interval: Duration = .seconds(60),
        now: @escaping () -> Date = { Date() }, calendar: Calendar = .autoupdatingCurrent
    ) {
        self.store = store
        self.source = source
        self.interval = interval
        self.now = now
        self.calendar = calendar
        storeStatus = source.status
    }

    /// Asks for access if it is not decided, then refreshes each `interval`. Only the first call does something.
    public func start() {
        guard !started else { return }
        started = true
        observer = NotificationCenter.default.addObserver(
            forName: source.changeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.changeNotified()
            }
        }
        let interval = self.interval
        loop = Task { [weak self] in
            if let source = self?.source, source.status == .notDetermined {
                LedgeLog.calendar.info("Calendar access is not decided. The app asks for it.")
                _ = await source.requestFullAccess()
            }
            while !Task.isCancelled {
                // The strong reference ends with the `if`, so the service can end during the sleep.
                let alive: Bool
                if let service = self {
                    await service.refresh()
                    alive = true
                } else {
                    alive = false
                }
                guard alive else { return }
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
            }
        }
    }

    private func changeNotified() {
        if changeRefreshing {
            changePending = true
            return
        }
        changeRefreshing = true
        Task {
            repeat {
                changePending = false
                await refresh()
            } while changePending
            changeRefreshing = false
        }
    }

    /// Stops the loop and the change observer. The topic stays in memory; it never goes to `state.json`.
    public func stop() {
        loop?.cancel()
        loop = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// The system woke up: the day or the events can be different now. Before the start, or after the stop, it does nothing.
    public func didWake() async {
        guard loop != nil else { return }
        await refresh()
    }

    public func refresh() async {
        let status = source.status
        if status != lastStatus {
            LedgeLog.calendar.info("Calendar access: \(String(describing: status), privacy: .public).")
            lastStatus = status
        }
        if status == .fullAccess, storeStatus != .fullAccess { source.renew() }
        storeStatus = status

        let value: JSONValue
        var counts: (events: Int, allDay: Int)?
        if status == .fullAccess {
            let date = now()
            let items = source.items(
                from: calendar.startOfDay(for: date), to: CalendarToday.nextMidnight(after: date, calendar: calendar))
            let selection = CalendarToday.select(items, now: date, calendar: calendar)
            counts = (selection.events.count, selection.allDay.count)
            value = CalendarToday.value(selection)
        } else {
            value = CalendarToday.deniedValue
        }
        guard value != lastValue else { return }
        lastValue = value

        let previous = publishing
        let store = self.store
        let task = Task {
            await previous?.value
            do {
                try await store.publish(CalendarToday.topic, value)
                if let counts {
                    LedgeLog.calendar.info(
                        "Calendar today: \(counts.events, privacy: .public) events, \(counts.allDay, privacy: .public) all-day.")
                }
            } catch {
                LedgeLog.calendar.error("Cannot store the calendar value.")
                // The next refresh then tries again.
                if lastValue == value { lastValue = nil }
            }
        }
        publishing = task
        await task.value
    }

    /// The color as `#RRGGBB` in sRGB. Nil when the color has no sRGB form.
    static func hex(_ color: CGColor?) -> String? {
        guard let color, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3 else { return nil }
        let bytes = components.prefix(3).map { component in
            Int(((component.isFinite ? min(max(component, 0), 1) : 0) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }
}
