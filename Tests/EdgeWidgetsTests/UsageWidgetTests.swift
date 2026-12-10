import Foundation
import Testing
import EdgeCore
@testable import EdgeWidgets

@Suite struct UsageWidgetTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func window(used: Double, left: TimeInterval?, period: TimeInterval? = 18_000) -> UsageWidget.Window {
        UsageWidget.Window(
            label: "Current", used: used, resetsAt: left.map { now.addingTimeInterval($0) }, period: period)
    }

    // Checks that a good value gives its windows, with the default title.
    @Test func contentFromGoodValue() {
        let value = JSONValue.object([
            "windows": .array([
                .object([
                    "label": .string("Current"), "used": .number(34), "resetsAt": .number(1_800_008_040),
                    "period": .number(18_000),
                ]),
                .object(["label": .string("Weekly"), "used": .number(22)]),
            ])
        ])
        let content = UsageWidget.content(from: value)
        #expect(content?.title == "Usage")
        #expect(content?.windows.count == 2)
        #expect(content?.windows[0].resetsAt == Date(timeIntervalSince1970: 1_800_008_040))
        #expect(content?.windows[0].period == 18_000)
        #expect(content?.windows[1] == UsageWidget.Window(label: "Weekly", used: 22))
    }

    // Checks the bounds on untrusted numbers and text, and that bad elements are skipped.
    @Test func contentBoundsUntrustedValues() {
        let long = String(repeating: "x", count: 200)
        let many = (0..<30).map { JSONValue.object(["label": .string("w\($0)"), "used": .number(1)]) }
        let value = JSONValue.object([
            "title": .string(long),
            "windows": .array(
                [
                    .object(["label": .string(long), "used": .number(250), "resetsAt": .number(-5), "period": .number(1)]),
                    .object(["label": .string("low"), "used": .number(-3), "resetsAt": .number(1e30)]),
                    .object(["used": .number(10)]),
                    .object(["label": .string("text"), "used": .string("10")]),
                ] + many),
        ])
        let content = UsageWidget.content(from: value)
        #expect(content?.title.count == UsageWidget.maxLabel)
        #expect(content?.windows.count == UsageWidget.maxWindows)
        #expect(content?.windows[0].label.count == UsageWidget.maxLabel)
        #expect(content?.windows[0].used == 100)
        #expect(content?.windows[0].resetsAt == nil)
        #expect(content?.windows[0].period == nil)
        #expect(content?.windows[1].used == 0)
        #expect(content?.windows[1].resetsAt == nil)
        #expect(content?.windows[2].label == "w0")
    }

    // Checks that a value with no usable window gives no content.
    @Test func contentFromBadValue() {
        #expect(UsageWidget.content(from: nil) == nil)
        #expect(UsageWidget.content(from: .string("34")) == nil)
        #expect(UsageWidget.content(from: .object(["windows": .array([])])) == nil)
        #expect(UsageWidget.content(from: .object(["windows": .string("x")])) == nil)
    }

    // Checks that a window past its reset time shows as empty with no reset time.
    @Test func windowPastResetIsEmpty() {
        let old = window(used: 80, left: -10)
        #expect(UsageWidget.current(old, now: now) == UsageWidget.Window(label: "Current", used: 0, period: 18_000))
        let live = window(used: 80, left: 10)
        #expect(UsageWidget.current(live, now: now) == live)
    }

    // Checks the pace: below the constant rate is on track, above it gives the time when the limit comes.
    @Test func paceFollowsTheConstantRate() {
        // Half of the window is over.
        #expect(UsageWidget.pace(window(used: 40, left: 9000), now: now) == .onTrack)
        #expect(UsageWidget.pace(window(used: 50, left: 9000), now: now) == .onTrack)
        // 75% in 9000 s: the last 25% take 3000 s more.
        #expect(UsageWidget.pace(window(used: 75, left: 9000), now: now) == .over(runsOutAt: now.addingTimeInterval(3000)))
        #expect(UsageWidget.pace(window(used: 100, left: 9000), now: now) == .atLimit)
    }

    // Checks that a new window, or a window with no period or reset time, has no pace.
    @Test func paceUnknownWithTooLittleData() {
        #expect(UsageWidget.pace(window(used: 4, left: 17_900), now: now) == .unknown)
        #expect(UsageWidget.pace(window(used: 40, left: 9000, period: nil), now: now) == .unknown)
        #expect(UsageWidget.pace(window(used: 40, left: nil), now: now) == .unknown)
    }

    // Checks the duration text at each step.
    @Test func durationTextSteps() {
        #expect(UsageWidget.durationText(-5) == "<1m")
        #expect(UsageWidget.durationText(59) == "<1m")
        #expect(UsageWidget.durationText(60) == "1m")
        #expect(UsageWidget.durationText(8040) == "2h 14m")
        #expect(UsageWidget.durationText(388_800) == "4d 12h")
        #expect(UsageWidget.durationText(.infinity) == "<1m")
    }

    // Checks the fixed texts below the bar.
    @Test func detailTexts() {
        #expect(UsageWidget.resetText(window(used: 34, left: 8040), now: now) == "Resets in 2h 14m")
        #expect(UsageWidget.resetText(window(used: 34, left: nil), now: now) == nil)
        #expect(UsageWidget.paceText(.onTrack, now: now) == "On track")
        #expect(UsageWidget.paceText(.over(runsOutAt: now.addingTimeInterval(3000)), now: now) == "Runs out in 50m")
        #expect(UsageWidget.paceText(.atLimit, now: now) == "At the limit")
        #expect(UsageWidget.paceText(.unknown, now: now) == nil)
    }

    // Checks that only an old value shows its age.
    @Test func ageShowsOnlyWhenOld() {
        #expect(UsageWidget.ageText(updatedAt: now.addingTimeInterval(-60), now: now) == nil)
        #expect(UsageWidget.ageText(updatedAt: now.addingTimeInterval(-3600), now: now) == "1h 0m ago")
    }
}
