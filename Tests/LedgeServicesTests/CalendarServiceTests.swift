import CoreGraphics
import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

private var london: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/London")!
    return calendar
}

private func date(_ hour: Int, _ minute: Int = 0) -> Date {
    london.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: minute))!
}

private func item(_ title: String, _ start: Date, _ end: Date) -> CalendarItem {
    CalendarItem(
        title: title, calendar: "Work", colorHex: "#0A84FF", start: start, end: end,
        isAllDay: false, declined: false, cancelled: false)
}

/// Stands in for EventKit, so no automatic test touches the Calendar data or shows a prompt.
@MainActor private final class FakeSource: CalendarEventSource {
    var status: CalendarPermission.Status
    var grants = true
    var items: [CalendarItem] = []
    var requests = 0
    var renewals = 0
    var ranges: [(Date, Date)] = []
    let changeNotification = Notification.Name("FakeCalendarChanged-\(UUID().uuidString)")

    init(status: CalendarPermission.Status) {
        self.status = status
    }

    func requestFullAccess() async -> Bool {
        requests += 1
        status = grants ? .fullAccess : .denied
        return grants
    }

    func items(from start: Date, to end: Date) -> [CalendarItem] {
        ranges.append((start, end))
        return items
    }

    func renew() {
        renewals += 1
    }
}

@MainActor private func makeService(_ store: StateStore, _ source: FakeSource) -> CalendarService {
    CalendarService(store: store, source: source, interval: .seconds(3600), now: { date(10) }, calendar: london)
}

@MainActor @Suite struct CalendarServiceTests {
    // Checks that without full access the topic says denied and no event is read.
    @Test func deniedWithoutFullAccess() async {
        for status in [CalendarPermission.Status.denied, .notDetermined] {
            let store = StateStore()
            let source = FakeSource(status: status)
            source.items = [item("Standup", date(11), date(12))]
            await makeService(store, source).refresh()
            #expect(await store.get(CalendarToday.topic)?.value == CalendarToday.deniedValue)
            #expect(source.ranges.isEmpty)
        }
    }

    // Checks that the source request covers seven local dates.
    @Test func fullAccessPublishesWeek() async {
        let store = StateStore()
        let source = FakeSource(status: .fullAccess)
        source.items = [item("Past", date(8), date(9)), item("Standup", date(11), date(12))]
        await makeService(store, source).refresh()
        let expected = CalendarToday.value(CalendarToday.select(source.items, now: date(10), calendar: london))
        #expect(await store.get(CalendarToday.topic)?.value == expected)
        #expect(source.ranges.count == 1)
        #expect(source.ranges.first?.0 == date(0))
        #expect(source.ranges.first?.1 == london.date(byAdding: .day, value: 7, to: date(0)))
    }

    // Checks that a refresh with the same value writes nothing, and a changed value writes once.
    @Test func publishesOnlyOnChange() async {
        let store = StateStore()
        let source = FakeSource(status: .fullAccess)
        source.items = [item("Standup", date(11), date(12))]
        let service = makeService(store, source)
        await service.refresh()
        let first = await store.revision
        await service.refresh()
        #expect(await store.revision == first)
        source.items.append(item("Review", date(14), date(15)))
        await service.refresh()
        #expect(await store.revision == first + 1)
        source.status = .denied
        await service.refresh()
        await service.refresh()
        #expect(await store.revision == first + 2)
    }

    // Checks that each change to full access makes a new event store once, and a start with access makes none.
    @Test func newStoreAfterGrant() async {
        let store = StateStore()
        let source = FakeSource(status: .denied)
        let service = makeService(store, source)
        await service.refresh()
        source.status = .fullAccess
        await service.refresh()
        await service.refresh()
        #expect(source.renewals == 1)
        // A removal and a new grant need a new store again.
        source.status = .denied
        await service.refresh()
        source.status = .fullAccess
        await service.refresh()
        #expect(source.renewals == 2)

        let granted = FakeSource(status: .fullAccess)
        await makeService(StateStore(), granted).refresh()
        #expect(granted.renewals == 0)
    }

    // Checks that the start asks once when access is not decided, and a second start does nothing.
    @Test func startAsksOnceWhenNotDecided() async throws {
        let store = StateStore()
        let source = FakeSource(status: .notDetermined)
        source.items = [item("Standup", date(11), date(12))]
        let service = makeService(store, source)
        service.start()
        service.start()
        let expected = CalendarToday.value(CalendarToday.select(source.items, now: date(10), calendar: london))
        let updated = await waitUntil { await store.get(CalendarToday.topic)?.value == expected }
        #expect(updated, "The topic did not reach the expected value in 2 s.")
        #expect(source.requests == 1)
        // The store of the source was made before the grant, so it must be new.
        #expect(source.renewals == 1)
        service.stop()
    }

    // Checks that the start does not ask when access is decided.
    @Test func startDoesNotAskWhenDecided() async throws {
        for status in [CalendarPermission.Status.denied, .fullAccess] {
            let store = StateStore()
            let source = FakeSource(status: status)
            let service = makeService(store, source)
            service.start()
            let ready = await waitUntil { await store.get(CalendarToday.topic) != nil }
        #expect(ready, "The first read did not publish the topic in 2 s.")
            #expect(source.requests == 0)
            service.stop()
        }
    }

    // Checks that a change notification of the store refreshes the topic at once.
    @Test func changeNotificationRefreshes() async throws {
        let store = StateStore()
        let source = FakeSource(status: .fullAccess)
        let service = makeService(store, source)
        service.start()
        let ready = await waitUntil { await store.get(CalendarToday.topic) != nil }
        #expect(ready, "The first read did not publish the topic in 2 s.")
        source.items = [item("Standup", date(11), date(12))]
        NotificationCenter.default.post(name: source.changeNotification, object: nil)
        let expected = CalendarToday.value(CalendarToday.select(source.items, now: date(10), calendar: london))
        let updated = await waitUntil { await store.get(CalendarToday.topic)?.value == expected }
        #expect(updated, "The topic did not reach the expected value in 2 s.")
        service.stop()
    }

    // Checks that a burst of change notifications makes at most 2 reads: one in flight and one queued.
    @Test func changeBurstIsCoalesced() async throws {
        let store = StateStore()
        let source = FakeSource(status: .fullAccess)
        let service = makeService(store, source)
        service.start()
        let ready = await waitUntil { await store.get(CalendarToday.topic) != nil }
        #expect(ready, "The first read did not publish the topic in 2 s.")
        let before = source.ranges.count
        source.items = [item("Standup", date(11), date(12))]
        for _ in 0..<10 { NotificationCenter.default.post(name: source.changeNotification, object: nil) }
        let expected = CalendarToday.value(CalendarToday.select(source.items, now: date(10), calendar: london))
        let updated = await waitUntil { await store.get(CalendarToday.topic)?.value == expected }
        #expect(updated, "The topic did not reach the expected value in 2 s.")
        // Absence check: no signal shows that a third read will not come, so wait a short time.
        try await Task.sleep(for: .milliseconds(100))
        #expect(source.ranges.count - before <= 2)
        service.stop()
    }

    // Checks that a wake refreshes the topic at once.
    @Test func wakeRefreshes() async throws {
        let store = StateStore()
        let source = FakeSource(status: .fullAccess)
        let service = makeService(store, source)
        service.start()
        let ready = await waitUntil { await store.get(CalendarToday.topic) != nil }
        #expect(ready, "The first read did not publish the topic in 2 s.")
        source.items = [item("Standup", date(11), date(12))]
        await service.didWake()
        let expected = CalendarToday.value(CalendarToday.select(source.items, now: date(10), calendar: london))
        #expect(await store.get(CalendarToday.topic)?.value == expected)
        service.stop()
    }

    // Checks that a stopped service reads nothing at a change, and a new start reads at once and asks for no access.
    @Test func restartAfterStopRefreshes() async throws {
        let store = StateStore()
        let source = FakeSource(status: .notDetermined)
        let service = makeService(store, source)
        service.start()
        let ready = await waitUntil { await store.get(CalendarToday.topic) != nil }
        #expect(ready, "The first read did not publish the topic in 2 s.")
        service.stop()
        let before = source.ranges.count
        source.items = [item("Standup", date(11), date(12))]
        NotificationCenter.default.post(name: source.changeNotification, object: nil)
        // Absence check: no signal shows that a read will not come, so wait a short time.
        try await Task.sleep(for: .milliseconds(50))
        #expect(source.ranges.count == before)

        service.start()
        let expected = CalendarToday.value(CalendarToday.select(source.items, now: date(10), calendar: london))
        let updated = await waitUntil { await store.get(CalendarToday.topic)?.value == expected }
        #expect(updated, "The topic did not reach the expected value in 2 s.")
        #expect(source.requests == 1)
        service.stop()
    }

    // Checks that a wake before the start reads nothing: the layout has no calendar tile.
    @Test func wakeBeforeStartReadsNothing() async {
        let store = StateStore()
        let source = FakeSource(status: .fullAccess)
        await makeService(store, source).didWake()
        #expect(source.ranges.isEmpty)
        #expect(await store.get(CalendarToday.topic) == nil)
    }

    // Checks the calendar color as #RRGGBB in sRGB, and no color for no color.
    @Test func colorHex() {
        #expect(CalendarService.hex(CGColor(srgbRed: 1, green: 159.0 / 255, blue: 10.0 / 255, alpha: 1)) == "#FF9F0A")
        #expect(CalendarService.hex(CGColor(gray: 0, alpha: 1)) == "#000000")
        #expect(CalendarService.hex(nil) == nil)
    }
}
