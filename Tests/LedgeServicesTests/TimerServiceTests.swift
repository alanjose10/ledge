import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

private final class TimerClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_797_000_000))

    var now: Date { date.withLock { $0 } }

    func set(_ value: Date) { date.withLock { $0 = value } }

    func advance(_ seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

private final class FakeNotifier: TimerNotifying {
    private let data = Mutex<(prepares: Int, labels: [String])>((0, []))

    var prepares: Int { data.withLock { $0.prepares } }
    var labels: [String] { data.withLock { $0.labels } }

    func prepare() async { data.withLock { $0.prepares += 1 } }

    func notify(label: String) async { data.withLock { $0.labels.append(label) } }
}

private final class FakeAlarm: WallClockAlarm {
    private let data = Mutex<(date: Date?, fire: (@Sendable () -> Void)?)>((nil, nil))

    var date: Date? { data.withLock { $0.date } }

    func set(_ date: Date?, fire: @escaping @Sendable () -> Void) {
        data.withLock { $0 = (date, date == nil ? nil : fire) }
    }

    func fire() {
        let handler = data.withLock { $0.fire }
        handler?()
    }
}

private final class FakeNapGuard: AppNapGuarding {
    private let held = Mutex(false)

    var isHeld: Bool { held.withLock { $0 } }

    func hold(_ active: Bool) { held.withLock { $0 = active } }
}

private let focus = Topic("timer.focus")!
private let focusMap = ["focus": TimerEntry(minutes: 25, label: "Focus")]

private struct Fixture {
    let clock = TimerClock()
    let notifier = FakeNotifier()
    let alarm = FakeAlarm()
    let napGuard = FakeNapGuard()
    let store: StateStore
    let service: TimerService

    init(store: StateStore = StateStore()) {
        self.store = store
        let clock = self.clock
        service = TimerService(store: store, notifier: notifier, alarm: alarm, napGuard: napGuard, now: { clock.now })
    }

    func state(_ topic: Topic = focus) async -> TimerState? {
        guard let entry = await store.get(topic) else { return nil }
        return TimerState(value: entry.value)
    }
}

private func store(with state: TimerState, topic: Topic = focus) async throws -> StateStore {
    let store = StateStore()
    try await store.publish(topic, try #require(state.value))
    return store
}

@Suite struct TimerServiceTests {
    // The menu replaces the countdown. Only the next tap starts the new duration.
    @Test func selectDuration() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        fixture.clock.advance(10)
        try await fixture.service.perform(.select(minutes: 5), id: "focus")
        #expect(fixture.alarm.date == nil)
        #expect(!fixture.napGuard.isHeld)
        fixture.clock.advance(1600)
        await fixture.service.check()
        #expect(fixture.notifier.labels.isEmpty)
        #expect(fixture.notifier.prepares == 1)
        let choice = try #require(await fixture.store.get(focus)?.value)
        #expect(choice["state"] == .string("ready"))
        #expect(choice["duration"] == .number(300))
        try await fixture.service.perform(.toggle, id: "focus")
        #expect(fixture.alarm.date == fixture.clock.now.addingTimeInterval(300))
        #expect(fixture.notifier.prepares == 2)
        try await fixture.service.perform(.toggle, id: "focus")
        try await fixture.service.perform(.select(minutes: 25), id: "focus")
        #expect(await fixture.store.get(focus) == nil)
        #expect(fixture.alarm.date == nil)
    }

    // Invalid choices cannot change the alarm or create a new timer.
    @Test func rejectInvalidChoices() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        let original = fixture.alarm.date
        for (id, minutes) in [("missing", 1), ("focus", -1), ("focus", 0), ("focus", 3), ("focus", Int.max)] {
            await #expect(throws: (any Error).self) {
                try await fixture.service.perform(.select(minutes: minutes), id: id)
            }
        }
        #expect(fixture.alarm.date == original)
        #expect(fixture.napGuard.isHeld)
    }

    // A saved choice has no alarm until the user starts the timer.
    @Test func presetSurvivesRestart() async throws {
        let store = StateStore()
        try await store.publish(focus, .object([
            "state": .string("ready"), "duration": .number(120), "defaultMinutes": .number(25),
        ]))
        let fixture = Fixture(store: store)
        await fixture.service.apply(timers: focusMap)
        fixture.clock.advance(180)
        await fixture.service.check()
        #expect(await fixture.store.get(focus)?.value["state"] == .string("ready"))
        #expect(fixture.alarm.date == nil)
        #expect(!fixture.napGuard.isHeld)
        #expect(fixture.notifier.prepares == 0)
        #expect(fixture.notifier.labels.isEmpty)
        try await fixture.service.perform(.toggle, id: "focus")
        let end = fixture.clock.now.addingTimeInterval(120)
        #expect(fixture.alarm.date == end)
        #expect(fixture.napGuard.isHeld)
        #expect(fixture.notifier.prepares == 1)
        await fixture.service.apply(timers: focusMap)
        #expect(fixture.alarm.date == end)
        fixture.clock.set(end)
        await fixture.service.check()
        #expect(fixture.notifier.labels == ["Focus"])
        try await fixture.service.perform(.reset, id: "focus")
        try await fixture.service.perform(.toggle, id: "focus")
        #expect(fixture.alarm.date == end.addingTimeInterval(1500))
    }

    // Checks that a toggle starts the timer, asks for the permission once, sets the alarm at the end and holds off App Nap.
    @Test func toggleStarts() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        let endsAt = fixture.clock.now.addingTimeInterval(1500)
        #expect(await fixture.state() == .running(duration: 1500, endsAt: endsAt))
        #expect(fixture.notifier.prepares == 1)
        #expect(fixture.alarm.date == endsAt)
        #expect(fixture.napGuard.isHeld)
    }

    // Checks that the end gives finished and one notification with the label, also with a second check.
    @Test func endNotifiesOnce() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        let endsAt = try #require(fixture.alarm.date)
        fixture.clock.set(endsAt)
        await fixture.service.check()
        await fixture.service.check()
        #expect(await fixture.state() == .finished(duration: 1500, endedAt: endsAt))
        #expect(fixture.notifier.labels == ["Focus"])
        #expect(fixture.alarm.date == nil)
        #expect(!fixture.napGuard.isHeld)
    }

    // Checks that the fire of the alarm ends the timer.
    @Test func alarmFireEnds() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        fixture.clock.advance(1500)
        fixture.alarm.fire()
        try #require(await waitUntil { !fixture.notifier.labels.isEmpty }, "The alarm did not notify in 2 s.")
        #expect(fixture.notifier.labels == ["Focus"])
        if case .finished = await fixture.state() {} else { Issue.record("the timer did not finish") }
    }

    // Checks that a running value from before a restart, 1 hour past its end, gives finished and no notification.
    @Test func restartAfterEndIsSilent() async throws {
        let clock = TimerClock()
        let endsAt = clock.now.addingTimeInterval(-3600)
        let fixture = Fixture(store: try await store(with: .running(duration: 1500, endsAt: endsAt)))
        await fixture.service.apply(timers: focusMap)
        #expect(await fixture.state() == .finished(duration: 1500, endedAt: endsAt))
        #expect(fixture.notifier.labels.isEmpty)
        #expect(fixture.alarm.date == nil)
    }

    // Checks that a running value from before a restart keeps running and sets the alarm at its end.
    @Test func restartKeepsRunning() async throws {
        let clock = TimerClock()
        let endsAt = clock.now.addingTimeInterval(600)
        let fixture = Fixture(store: try await store(with: .running(duration: 1500, endsAt: endsAt)))
        await fixture.service.apply(timers: focusMap)
        #expect(await fixture.state() == .running(duration: 1500, endsAt: endsAt))
        #expect(fixture.alarm.date == endsAt)
        #expect(fixture.napGuard.isHeld)
    }

    // Checks that an end the alarm missed while the app runs still notifies at the next reload.
    @Test func reloadAfterEndNotifies() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        fixture.clock.advance(1501)
        await fixture.service.apply(timers: focusMap)
        if case .finished = await fixture.state() {} else { Issue.record("the timer did not finish") }
        #expect(fixture.notifier.labels == ["Focus"])
    }

    // Checks that a second toggle pauses the timer and clears the alarm.
    @Test func pauseClearsAlarm() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        fixture.clock.advance(60)
        try await fixture.service.perform(.toggle, id: "focus")
        #expect(await fixture.state() == .paused(duration: 1500, left: 1440))
        #expect(fixture.alarm.date == nil)
        #expect(!fixture.napGuard.isHeld)
        #expect(fixture.notifier.prepares == 1)
    }

    // Checks that a reset deletes the topic.
    @Test func resetDeletes() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        try await fixture.service.perform(.reset, id: "focus")
        #expect(await fixture.store.get(focus) == nil)
        #expect(fixture.alarm.date == nil)
    }

    // Checks that a valid change of minutes resets a running timer.
    @Test func minutesChangeResets() async throws {
        let clock = TimerClock()
        let fixture = Fixture(store: try await store(with: .running(duration: 1500, endsAt: clock.now.addingTimeInterval(600))))
        await fixture.service.apply(timers: ["focus": TimerEntry(minutes: 30, label: "Focus")])
        #expect(await fixture.store.get(focus) == nil)
        #expect(fixture.alarm.date == nil)
    }

    // Checks that a widget with a problem keeps its running timer.
    @Test func problemWidgetKeeps() async throws {
        let clock = TimerClock()
        let running = TimerState.running(duration: 1500, endsAt: clock.now.addingTimeInterval(600))
        let fixture = Fixture(store: try await store(with: running))
        await fixture.service.apply(timers: ["focus": TimerEntry(minutes: nil, label: TimerConfig.defaultLabel)])
        #expect(await fixture.state() == running)
    }

    // Checks that a timer whose id leaves the layout loses its topic.
    @Test func idLeavesLayout() async throws {
        let clock = TimerClock()
        let fixture = Fixture(store: try await store(with: .running(duration: 1500, endsAt: clock.now.addingTimeInterval(600))))
        await fixture.service.apply(timers: [:])
        #expect(await fixture.store.get(focus) == nil)
        #expect(fixture.alarm.date == nil)
    }

    // Checks that no layout keeps a running timer and its alarm.
    @Test func nilLayoutKeeps() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: focusMap)
        try await fixture.service.perform(.toggle, id: "focus")
        let running = await fixture.state()
        let alarm = fixture.alarm.date
        await fixture.service.apply(timers: nil)
        #expect(await fixture.state() == running)
        #expect(fixture.alarm.date == alarm)
        #expect(alarm != nil)
    }

    // Checks that an unknown id, or an idle timer of a widget with a problem, fails with the cause "no timer".
    @Test func unknownIDFails() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: ["broken": TimerEntry(minutes: nil, label: TimerConfig.defaultLabel)])
        for id in ["x", "broken"] {
            do {
                try await fixture.service.perform(.toggle, id: id)
                Issue.record("toggle of \(id) did not throw")
            } catch {
                #expect((error as? any FixedCauseError)?.cause == "no timer")
            }
        }
        #expect(fixture.notifier.prepares == 0)
    }

    // Checks that two running timers set the alarm at the earlier end, then the later end, and hold off App Nap until both end.
    @Test func twoTimersAlarmAtEarliest() async throws {
        let fixture = Fixture()
        let tea = Topic("timer.tea")!
        await fixture.service.apply(timers: [
            "focus": TimerEntry(minutes: 25, label: "Focus"), "tea": TimerEntry(minutes: 5, label: "Tea"),
        ])
        try await fixture.service.perform(.toggle, id: "focus")
        try await fixture.service.perform(.toggle, id: "tea")
        let teaEnd = fixture.clock.now.addingTimeInterval(300)
        let focusEnd = fixture.clock.now.addingTimeInterval(1500)
        #expect(fixture.alarm.date == teaEnd)

        fixture.clock.set(teaEnd)
        await fixture.service.check()
        #expect(await fixture.state(tea) == .finished(duration: 300, endedAt: teaEnd))
        #expect(fixture.notifier.labels == ["Tea"])
        #expect(fixture.alarm.date == focusEnd)
        #expect(fixture.napGuard.isHeld)

        fixture.clock.set(focusEnd)
        await fixture.service.check()
        #expect(fixture.notifier.labels == ["Tea", "Focus"])
        #expect(fixture.alarm.date == nil)
        #expect(!fixture.napGuard.isHeld)
    }

    // Checks that the first apply deletes saved timer topics with a bad value or a bad id, and keeps a good one.
    @Test func badSavedTopicsDeleted() async throws {
        let clock = TimerClock()
        let running = TimerState.running(duration: 1500, endsAt: clock.now.addingTimeInterval(600))
        let store = try await store(with: running)
        let bogus = Topic("timer.x")!
        let nested = Topic("timer.a.b")!
        try await store.publish(bogus, .object(["state": .string("bogus")]))
        try await store.publish(nested, try #require(running.value))
        let fixture = Fixture(store: store)
        await fixture.service.apply(timers: focusMap)
        #expect(await store.get(bogus) == nil)
        #expect(await store.get(nested) == nil)
        #expect(await fixture.state() == running)
    }

    // Checks that a toggle on an idle timer of a widget with a problem fails with "no timer" and writes nothing.
    @Test func problemWidgetCannotStart() async throws {
        let fixture = Fixture()
        await fixture.service.apply(timers: ["focus": TimerEntry(minutes: nil, label: "Focus")])
        do {
            try await fixture.service.perform(.toggle, id: "focus")
            Issue.record("toggle did not throw")
        } catch {
            #expect((error as? any FixedCauseError)?.cause == "no timer")
        }
        #expect(await fixture.store.get(focus) == nil)
        #expect(fixture.alarm.date == nil)
        #expect(fixture.notifier.prepares == 0)
    }

    // Checks that an alarm date splits into whole seconds and nanoseconds.
    @Test func wallTimeSplitsSeconds() {
        let whole = DispatchWallClockAlarm.wallTime(Date(timeIntervalSince1970: 1_797_000_000))
        #expect(whole.rawValue == DispatchWallTime(timespec: timespec(tv_sec: 1_797_000_000, tv_nsec: 0)).rawValue)
        let fraction = DispatchWallClockAlarm.wallTime(Date(timeIntervalSince1970: 1_797_000_000.25))
        #expect(fraction.rawValue == DispatchWallTime(timespec: timespec(tv_sec: 1_797_000_000, tv_nsec: 250_000_000)).rawValue)
    }
}
