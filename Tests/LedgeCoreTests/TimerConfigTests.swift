import Foundation
import Testing
@testable import LedgeCore

private func config(_ text: String) throws -> TimerConfig {
    try JSONDecoder().decode(TimerConfig.self, from: Data(text.utf8))
}

private func widget(_ id: String, _ config: String, problem: WidgetProblem? = nil, type: String = "core.timer") -> PlacedWidget {
    let value = try! JSONDecoder().decode(JSONValue.self, from: Data(config.utf8))
    return PlacedWidget(spec: WidgetSpec(id: id, type: type, frame: GridFrame(x: 0, y: 0, w: 1, h: 1), config: value), problem: problem)
}

@Suite struct TimerConfigTests {
    // The menu includes the short intervals and a full hour.
    @Test func presetMinutes() {
        #expect(TimerConfig.presetMinutes == [1, 2, 5, 10, 15, 25, 30, 60])
        for minutes in TimerConfig.presetMinutes {
            let ready = TimerState.selected(minutes: minutes, defaultMinutes: 7)
            #expect(ready?.duration == TimeInterval(minutes * 60))
            #expect(ready?.canStart == true)
        }
    }

    // Checks the defaults, the minutes range and the label cut.
    @Test func configDecode() throws {
        let empty = try config("{}")
        #expect(empty.label == "Timer")
        #expect(empty.minutes == 25)
        #expect(throws: (any Error).self) { try config(#"{"minutes":0}"#) }
        #expect(throws: (any Error).self) { try config(#"{"minutes":1441}"#) }
        #expect(try config(#"{"minutes":1}"#).minutes == 1)
        #expect(try config(#"{"minutes":1440}"#).minutes == 1440)
        let long = String(repeating: "a", count: 60)
        #expect(try config(#"{"label":"\#(long)"}"#).label.count == 40)
    }

    // Checks which widget ids give a topic.
    @Test func topicForID() {
        #expect(TimerConfig.topic(forWidgetID: "focus")?.name == "timer.focus")
        #expect(TimerConfig.topic(forWidgetID: "Focus") == nil)
        #expect(TimerConfig.topic(forWidgetID: "a.b") == nil)
        #expect(TimerConfig.topic(forWidgetID: "") == nil)
        #expect(TimerConfig.topic(forWidgetID: String(repeating: "a", count: 123)) == nil)
    }

    // Checks that problem and bad-config widgets stay in the roster with nil minutes.
    @Test func rosterKeepsProblemWidgets() {
        let layout = ValidatedLayout(grid: GridSize(columns: 4, rows: 4), pages: [
            ValidatedPage(name: "a", widgets: [
                widget("ok", #"{"label":"Focus","minutes":10}"#),
                widget("lap", #"{"minutes":5}"#, problem: .overlaps("x")),
                widget("bad", #"{"minutes":"x"}"#),
                widget("Bad", #"{}"#),
                widget("wx", #"{}"#, type: "core.weather"),
            ]),
        ])
        let roster = TimerRoster.entries(layout)
        #expect(roster?.count == 3)
        #expect(roster?["ok"] == TimerEntry(minutes: 10, label: "Focus"))
        #expect(roster?["lap"] == TimerEntry(minutes: nil, label: "Timer"))
        #expect(roster?["bad"] == TimerEntry(minutes: nil, label: "Timer"))
        #expect(roster?["Bad"] == nil)
        #expect(TimerRoster.entries(nil) == nil)
    }

    // Checks that a widget with a problem, or with bad minutes, keeps a label that it can read.
    @Test func rosterKeepsReadableLabel() {
        let layout = ValidatedLayout(grid: GridSize(columns: 4, rows: 4), pages: [
            ValidatedPage(name: "a", widgets: [
                widget("lap", #"{"label":"Tea","minutes":5}"#, problem: .overlaps("x")),
                widget("bad", #"{"label":"Walk","minutes":"x"}"#),
                widget("long", #"{"label":"\#(String(repeating: "a", count: 60))","minutes":0}"#, problem: .overlaps("x")),
                widget("num", #"{"label":7}"#, problem: .overlaps("x")),
            ]),
        ])
        let roster = TimerRoster.entries(layout)
        #expect(roster?["lap"] == TimerEntry(minutes: nil, label: "Tea"))
        #expect(roster?["bad"] == TimerEntry(minutes: nil, label: "Walk"))
        #expect(roster?["long"] == TimerEntry(minutes: nil, label: String(repeating: "a", count: 40)))
        #expect(roster?["num"] == TimerEntry(minutes: nil, label: "Timer"))
    }
}
