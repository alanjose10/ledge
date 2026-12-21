import Foundation
import Testing
@testable import LedgeCore

@Suite struct LevelTopicsTests {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    // Checks that a good topic value gives a level and that each other value gives a problem.
    @Test func readingParse() throws {
        #expect(LevelReading.parse(try json(#"{"level":0.42,"muted":false}"#)) == .level(0.42, muted: false))
        #expect(LevelReading.parse(try json(#"{"level":0.95,"raw":95,"max":100}"#)) == .level(0.95, muted: false))
        #expect(LevelReading.parse(try json(#"{"level":0,"muted":true}"#)) == .level(0, muted: true))
        for text in [
            #"{"problem":"no-answer"}"#, #"{"level":1.5}"#, #"{"level":-0.1}"#, #"{"level":"x"}"#,
            #"{"level":0.5,"muted":"no"}"#, #""x""#, "{}",
        ] {
            #expect(LevelReading.parse(try json(text)) == .problem, "\(text)")
        }
        #expect(LevelReading.parse(nil) == .problem)
    }

    // Checks the topic value shapes of the spec and that each parses back.
    @Test func topicValues() throws {
        #expect(LevelTopicValue.volume(level: 0.42, muted: false) == (try json(#"{"level":0.42,"muted":false}"#)))
        #expect(LevelTopicValue.edgeBrightness(VCPReading(current: 95, max: 100)) == (try json(#"{"level":0.95,"raw":95,"max":100}"#)))
        #expect(LevelTopicValue.noAnswer == (try json(#"{"problem":"no-answer"}"#)))
        #expect(LevelTopicValue.noVolumeControl == (try json(#"{"problem":"no-volume-control"}"#)))
        #expect(LevelReading.parse(LevelTopicValue.volume(level: 0.42, muted: true)) == .level(0.42, muted: true))
        #expect(LevelReading.parse(LevelTopicValue.edgeBrightness(VCPReading(current: 95, max: 100))) == .level(0.95, muted: false))
        #expect(LevelReading.parse(LevelTopicValue.noAnswer) == .problem)
        #expect(LevelReading.parse(LevelTopicValue.noVolumeControl) == .problem)
    }

    // Checks that a reading with a zero max gives the no-answer value and not a divide by zero.
    @Test func zeroMaxReading() {
        #expect(LevelTopicValue.edgeBrightness(VCPReading(current: 5, max: 0)) == LevelTopicValue.noAnswer)
    }

    private func placed(_ type: String, _ config: String, problem: WidgetProblem? = nil) throws -> PlacedWidget {
        PlacedWidget(
            spec: WidgetSpec(id: UUID().uuidString, type: type, frame: GridFrame(x: 0, y: 0, w: 1, h: 1),
                config: try JSONDecoder().decode(JSONValue.self, from: Data(config.utf8))),
            problem: problem)
    }

    private func layout(_ pages: [[PlacedWidget]]) -> ValidatedLayout {
        ValidatedLayout(grid: GridSize(columns: 4, rows: 4), pages: pages.enumerated().map { ValidatedPage(name: "p\($0.offset)", widgets: $0.element) })
    }

    // Checks which level services a layout wants, with sliders, button actions and multi actions.
    @Test func startRule() throws {
        let volumeSlider = try placed("core.slider", #"{"control":"volume"}"#)
        #expect(LevelServices.wanted(layout([[volumeSlider]])) == [.volume])
        let edgeButton = try placed("core.button", #"{"action":{"kind":"level","control":"edgeBrightness","op":"set","value":0.5}}"#)
        #expect(LevelServices.wanted(layout([[edgeButton]])) == [.edgeBrightness])
        let holdMulti = try placed("core.button", #"""
        {"action":{"kind":"page","to":"next"},"holdAction":{"kind":"multi","actions":[{"kind":"page","to":"next"},{"kind":"level","control":"volume","op":"toggle-mute"}]}}
        """#)
        #expect(LevelServices.wanted(layout([[holdMulti]])) == [.volume])
        let plain = try placed("core.button", #"{"action":{"kind":"page","to":"next"}}"#)
        #expect(LevelServices.wanted(layout([[plain, try placed("core.timer", "{}")]])).isEmpty)
        #expect(LevelServices.wanted(nil).isEmpty)
        let bad = try placed("core.slider", #"{"control":"volume"}"#, problem: .outOfBounds)
        #expect(LevelServices.wanted(layout([[bad]])).isEmpty)
        let badConfig = try placed("core.slider", #"{"control":"nope"}"#)
        #expect(LevelServices.wanted(layout([[badConfig]])).isEmpty)
        let badButton = try placed("core.button", #"{"action":{"kind":"level","control":"edgeBrightness","op":"toggle-mute"}}"#)
        #expect(LevelServices.wanted(layout([[badButton]])).isEmpty)
        let volumeButton = try placed("core.button", #"{"action":{"kind":"level","control":"volume","op":"set","value":0.5}}"#)
        #expect(LevelServices.wanted(layout([[volumeButton]])) == [.volume])
        let problemButton = try placed("core.button", #"{"action":{"kind":"level","control":"volume","op":"set","value":0.5}}"#, problem: .outOfBounds)
        #expect(LevelServices.wanted(layout([[problemButton]])).isEmpty)
    }

    // Checks the sliders of one page and that a page out of range gives an empty set.
    @Test func slidersOnPage() throws {
        let l = layout([[try placed("core.slider", #"{"control":"volume"}"#)], [try placed("core.slider", #"{"control":"edgeBrightness"}"#)]])
        #expect(LevelServices.sliders(onPage: 1, of: l) == [.edgeBrightness])
        #expect(LevelServices.sliders(onPage: 0, of: l) == [.volume])
        #expect(LevelServices.sliders(onPage: 9, of: l).isEmpty)
        #expect(LevelServices.sliders(onPage: -1, of: l).isEmpty)
        #expect(LevelServices.sliders(onPage: 0, of: nil).isEmpty)
    }
}
