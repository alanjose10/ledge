import CoreGraphics
import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor @Suite struct SystemGraphWidgetTests {
    private typealias Ticks = SystemGraphWidget.CPUTicks

    // Checks that the graph stays loaded, hidden, on another page, so its history does not start again.
    @Test func graphStaysLoadedOnAnotherPage() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: true)
        let json = """
            {"version": 1, "grid": {"columns": 32, "rows": 9}, "pages": [
              {"name": "A", "widgets": [
                {"id": "graph", "type": "core.system-graph", "frame": [0, 0, 6, 4]},
                {"id": "timer", "type": "core.timer", "frame": [6, 0, 4, 2]}]},
              {"name": "B", "widgets": [
                {"id": "volume", "type": "core.slider", "frame": [0, 0, 4, 2], "config": {"control": "volume"}}]}]}
            """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        #expect(layout.pages.flatMap(\.widgets).allSatisfy { registry.problem(for: $0) == nil })
        let rendered = layout.renderedWidgets(pageIndex: 1, keepsLoaded: registry.keepsLoaded(type:))
        let graph = try #require(rendered.first { $0.widget.spec.id == "graph" })
        #expect(!graph.shown)
        #expect(!rendered.contains { $0.widget.spec.id == "timer" })
    }

    // Checks the busy part between two readings, and the readings that give no value.
    @Test func cpuFractionFromTickDeltas() {
        #expect(SystemGraphWidget.cpuFraction(previous: Ticks(busy: 100, total: 1000), current: Ticks(busy: 150, total: 1200)) == 0.25)
        #expect(SystemGraphWidget.cpuFraction(previous: Ticks(busy: 100, total: 1000), current: Ticks(busy: 300, total: 1200)) == 1)
        #expect(SystemGraphWidget.cpuFraction(previous: Ticks(busy: 100, total: 1000), current: Ticks(busy: 100, total: 1000)) == nil)
        #expect(SystemGraphWidget.cpuFraction(previous: Ticks(busy: 100, total: 1000), current: Ticks(busy: 50, total: 1200)) == nil)
        #expect(SystemGraphWidget.cpuFraction(previous: Ticks(busy: 100, total: 1000), current: Ticks(busy: 100, total: 900)) == nil)
    }

    // Checks that the history keeps only the newest samples.
    @Test func historyKeepsTheNewestSamples() {
        var history: [SystemGraphWidget.Sample] = []
        for index in 0..<5 {
            history = SystemGraphWidget.appended(history, .init(cpu: Double(index) / 10, memory: 0.5), capacity: 3)
        }
        #expect(history.map(\.cpu) == [0.2, 0.3, 0.4])
    }

    // Checks that the newest point is at the right edge, and that a value outside 0...1 stays in the area.
    @Test func pointsEndAtTheRightEdge() {
        let size = CGSize(width: 100, height: 50)
        let points = SystemGraphWidget.points([0, 1, 2], capacity: 5, in: size)
        #expect(points == [CGPoint(x: 50, y: 50), CGPoint(x: 75, y: 0), CGPoint(x: 100, y: 0)])
        #expect(SystemGraphWidget.points([0.5], capacity: 1, in: size).isEmpty)
    }

    // Checks the percentage text, also with no sample.
    @Test func percentText() {
        #expect(SystemGraphWidget.percentText(0.234) == "23%")
        #expect(SystemGraphWidget.percentText(nil) == "–")
    }

    // Checks that the real sampler reads this Mac and gives values in 0...1.
    @Test func hostSamplerGivesValuesInRange() async throws {
        let sampler = HostSampler()
        // The first reading only starts the CPU counter.
        #expect(sampler.sample() == nil)
        // The kernel counters move in steps, so a reading can come before the next step.
        var found: SystemGraphWidget.Sample?
        for _ in 0..<30 where found == nil {
            try await Task.sleep(for: .milliseconds(200))
            found = sampler.sample()
        }
        let sample = try #require(found)
        #expect((0...1).contains(sample.cpu))
        #expect(sample.memory > 0 && sample.memory <= 1)
    }
}
