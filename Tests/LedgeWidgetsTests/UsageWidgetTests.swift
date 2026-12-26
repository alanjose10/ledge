import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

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

    // Checks that the facts and the bars come from the value, with bounds on text, count and numbers.
    @Test func statsAndSeriesFromValue() {
        let long = String(repeating: "x", count: 200)
        let value = JSONValue.object([
            "windows": .array([.object(["label": .string("Weekly"), "used": .number(5)])]),
            "stats": .array(
                [
                    .object(["label": .string("Burn"), "value": .string("0.8%/h"), "detail": .string("On track"),
                             "color": .string("#30D158")]),
                    .object(["label": .string(long), "value": .string(long)]),
                    .object(["label": .string("no value")]),
                ] + (0..<10).map { .object(["label": .string("s\($0)"), "value": .string("1")]) }),
            "series": .object([
                "label": .string("7 days"), "values": .array([.number(1), .number(-2), .string("x"), .number(20)]),
                "labels": .array([.string("Mon"), .string("Tuesday"), .string("W"), .number(4)]), "mark": .number(14.29),
            ]),
        ])
        let content = UsageWidget.content(from: value)
        #expect(content?.stats.count == UsageWidget.maxStats)
        #expect(content?.stats[0] == UsageWidget.Stat(label: "Burn", value: "0.8%/h", detail: "On track", colorHex: "#30D158"))
        #expect(content?.stats[1].value.count == UsageWidget.maxLabel)
        #expect(content?.stats[2].label == "s0")
        #expect(content?.series?.values == [1, 0, 0, 20])
        #expect(content?.series?.labels == ["Mon", "Tue", "W", ""])
        #expect(content?.series?.mark == 14.29)
    }

    // Checks that a value with no facts and no bars still gives the windows, and that bad parts are dropped.
    @Test func statsAndSeriesAreOptional() {
        let plain = JSONValue.object(["windows": .array([.object(["label": .string("Weekly"), "used": .number(5)])])])
        #expect(UsageWidget.content(from: plain)?.stats.isEmpty == true)
        #expect(UsageWidget.content(from: plain)?.series == nil)
        #expect(UsageWidget.series(from: .object(["values": .array([])])) == nil)
        #expect(UsageWidget.series(from: .string("x")) == nil)
        // Labels of another count than the values are not used, and a mark that is not positive is dropped.
        let odd = UsageWidget.series(from: .object([
            "values": .array([.number(1), .number(2)]), "labels": .array([.string("a")]), "mark": .number(-1),
        ]))
        #expect(odd?.labels.isEmpty == true)
        #expect(odd?.mark == nil)
    }

    // Checks that one or two windows go side by side only from 8 columns, and only up to 6 rows.
    @Test func windowsSideBySideBySize() {
        for windows in [1, 2] {
            #expect(UsageWidget.windowsSideBySide(GridSize(columns: 8, rows: 4), windows: windows))
            #expect(UsageWidget.windowsSideBySide(GridSize(columns: 8, rows: 6), windows: windows))
            #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 7, rows: 4), windows: windows))
            #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 8, rows: 7), windows: windows))
        }
    }

    // Checks that each window side by side gets 4 columns or more, so three windows need 12 columns and four need 16.
    @Test func windowsSideBySideNeedColumnsForEachWindow() {
        #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 8, rows: 4), windows: 3))
        #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 11, rows: 4), windows: 3))
        #expect(UsageWidget.windowsSideBySide(GridSize(columns: 12, rows: 4), windows: 3))
        #expect(UsageWidget.windowsSideBySide(GridSize(columns: 12, rows: 6), windows: 3))
        #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 12, rows: 7), windows: 3))
        #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 15, rows: 4), windows: 4))
        #expect(UsageWidget.windowsSideBySide(GridSize(columns: 16, rows: 4), windows: 4))
        #expect(UsageWidget.windowsSideBySide(GridSize(columns: 32, rows: 6), windows: UsageWidget.maxWindows))
    }

    // Checks that a window count out of range gives no crash: it counts as 1 window or as the largest count.
    @Test func windowsSideBySideWithCountOutOfRange() {
        for windows in [0, -1, Int.min] {
            #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 7, rows: 4), windows: windows))
            #expect(UsageWidget.windowsSideBySide(GridSize(columns: 8, rows: 4), windows: windows))
        }
        for windows in [UsageWidget.maxWindows + 1, Int.max] {
            #expect(!UsageWidget.windowsSideBySide(GridSize(columns: 15, rows: 4), windows: windows))
            #expect(UsageWidget.windowsSideBySide(GridSize(columns: 16, rows: 4), windows: windows))
        }
    }

    // Checks the facts and the bars: from 5 rows with the windows side by side, else from 7 rows.
    @Test func factsBySize() {
        #expect(!UsageWidget.showsFacts(GridSize(columns: 12, rows: 4), windows: 2))
        #expect(UsageWidget.showsFacts(GridSize(columns: 8, rows: 5), windows: 2))
        #expect(!UsageWidget.showsFacts(GridSize(columns: 6, rows: 5), windows: 2))
        #expect(!UsageWidget.showsFacts(GridSize(columns: 6, rows: 6), windows: 2))
        #expect(UsageWidget.showsFacts(GridSize(columns: 6, rows: 7), windows: 2))
        #expect(UsageWidget.showsFacts(GridSize(columns: 4, rows: 9), windows: 2))
    }

    // Checks that windows in a column leave no height for the facts below 7 rows, also in a wide tile.
    @Test func factsNeedWindowsSideBySide() {
        #expect(!UsageWidget.showsFacts(GridSize(columns: 8, rows: 5), windows: 3))
        #expect(!UsageWidget.showsFacts(GridSize(columns: 11, rows: 6), windows: 3))
        #expect(UsageWidget.showsFacts(GridSize(columns: 12, rows: 5), windows: 3))
        #expect(UsageWidget.showsFacts(GridSize(columns: 8, rows: 7), windows: 3))
        #expect(!UsageWidget.showsFacts(GridSize(columns: 15, rows: 6), windows: 4))
        #expect(UsageWidget.showsFacts(GridSize(columns: 16, rows: 5), windows: 4))
    }

    // Checks that the top of the bar area leaves room above the mark and never is 0.
    @Test func seriesTopHasRoomForTheMark() {
        #expect(UsageWidget.seriesTop(.init(label: "", values: [1, 2], labels: [], mark: 10)) == 12.5)
        #expect(UsageWidget.seriesTop(.init(label: "", values: [30, 2], labels: [], mark: 10)) == 30)
        #expect(UsageWidget.seriesTop(.init(label: "", values: [0, 0], labels: [], mark: nil)) > 0)
    }
}
