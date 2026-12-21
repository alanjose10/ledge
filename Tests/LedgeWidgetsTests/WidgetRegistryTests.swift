import CoreGraphics
import SwiftUI
import Testing
import LedgeCore
@testable import LedgeWidgets

private struct NoActions: ActionDispatching {
    func run(_ action: Action) async -> Result<Void, ActionError> { .success(()) }
}

@MainActor private final class CallCounter {
    var count = 0
}

private let metrics = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize.required)

private func placed(_ type: String, config: JSONValue = .emptyObject, problem: WidgetProblem? = nil) -> PlacedWidget {
    PlacedWidget(
        spec: WidgetSpec(id: "w1", type: type, frame: GridFrame(x: 0, y: 0, w: 2, h: 2), config: config),
        problem: problem)
}

private func problem(_ result: Result<AnyView, WidgetProblem>) -> WidgetProblem? {
    if case .failure(let problem) = result { return problem }
    return nil
}

private func isAny(_ rule: SizeRule?) -> Bool {
    if case .any = rule { return true }
    return false
}

@MainActor @Suite struct WidgetRegistryTests {
    struct Probe: BuiltInWidget {
        struct Config: Decodable, Sendable {
            var text: String = "default"
            var count: Int = 1

            private enum Key: String, CodingKey { case text, count }

            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: Key.self)
                if let text = try c.decodeIfPresent(String.self, forKey: .text) { self.text = text }
                if let count = try c.decodeIfPresent(Int.self, forKey: .count) { self.count = count }
            }
        }

        static let type = "test.probe"
        static let displayName = "Probe"
        static let sizeRule = SizeRule.any

        static func body(config: Config, context: WidgetContext) -> Text { Text(config.text) }
    }

    // Old tiles must show a local error. The timer and status list must still load.
    @Test(arguments: [true, false]) func retiredDisplayTiles(loadsWebPages: Bool) throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: loadsWebPages)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[
          {"name":"Main","widgets":[
            {"id":"clock","type":"core.clock","frame":[0,0,8,5]},
            {"id":"note","type":"core.text","frame":[20,3,10,6],"config":{"topic":"note"}},
            {"id":"timer","type":"core.timer","frame":[30,3,2,2]}]},
          {"name":"Status","widgets":[
            {"id":"disk","type":"core.progress","frame":[0,0,8,2],"config":{"topic":"mac.disk"}},
            {"id":"list","type":"core.status-list","frame":[0,2,8,4],"config":{"topic":"dev.services"}}]}
        ]}
        """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let widgets = layout.pages.flatMap(\.widgets)
        let problems = widgets.map(registry.problem(for:))
        #expect(problems == [.unknownType("core.clock"), .unknownType("core.text"), nil, .unknownType("core.progress"), nil])
        for problem in problems.compactMap({ $0 }) {
            #expect(problem.message.contains("Remove"))
        }
        #expect(TimerRoster.entries(layout)?["timer"]?.minutes == 25)
    }

    // The old player leaves the web tile and the Music shortcut available.
    @Test(arguments: [true, false]) func retiredPlayer(loadsWebPages: Bool) throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: loadsWebPages)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"Main","widgets":[
           {"id":"music","type":"core.now-playing","frame":[20,0,12,5]},
           {"id":"web","type":"core.web","frame":[0,0,10,5],"config":{"url":"https://example.com"}},
           {"id":"app","type":"core.button","frame":[30,5,2,2],
            "config":{"action":{"kind":"open-app","bundleId":"com.apple.Music"}}}
        ]}]}
        """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let widgets = try #require(layout.pages.first).widgets
        #expect(widgets.map(registry.problem(for:)) == [.unknownType("core.now-playing"), nil, nil])
        #expect(widgets.first?.problem?.message.contains("Remove") == true)
        #expect(!layout.needsAccessibility)
    }

    // Flag old tap and hold actions before a multi action can run its first step.
    @Test func retiredMediaButtons() throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"Main","widgets":[
           {"id":"tap","type":"core.button","frame":[0,0,1,1],"config":{"action":{"kind":"media","command":"toggle"}}},
           {"id":"hold","type":"core.button","frame":[1,0,1,1],"config":{"action":{"kind":"page","to":"previous"},
             "holdAction":{"kind":"multi","actions":[{"kind":"page","to":"next"},{"kind":"media","command":"next"}]}}},
           {"id":"good","type":"core.button","frame":[2,0,1,1],
            "config":{"action":{"kind":"page","name":"media","metadata":{"kind":"media"}}}}
        ]}]}
        """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let widgets = try #require(layout.pages.first).widgets
        for widget in widgets.prefix(2) {
            #expect(registry.problem(for: widget)?.message.contains("media") == true)
        }
        #expect(registry.problem(for: widgets[2]) == nil)
    }

    // An old layout reports the retired tile. The inbox and pet must still load.
    @Test(arguments: [true, false]) func retiredSessionsTile(loadsWebPages: Bool) throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: loadsWebPages)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"Main","widgets":[
           {"id":"claude","type":"claude.sessions","frame":[8,0,12,9]},
           {"id":"inbox","type":"core.attention","frame":[0,0,8,4]},
           {"id":"pet","type":"claude.pet","frame":[0,4,4,2]}
        ]}]}
        """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let widgets = try #require(layout.pages.first).widgets
        #expect(widgets.map(registry.problem(for:)) == [.unknownType("claude.sessions"), nil, nil])
        #expect(widgets.first?.problem?.message.contains("core.attention") == true)
    }

    // The world clock accepts the default and custom zones. Only the tile with an unknown zone fails.
    @Test(arguments: [true, false]) func worldClock(loadsWebPages: Bool) throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: loadsWebPages)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"Main","widgets":[
          {"id":"world","type":"core.world-clock","frame":[8,4,6,5]},
          {"id":"home","type":"core.world-clock","frame":[0,0,4,3],"config":{"zones":[{"timeZone":"Europe/London"}]}},
          {"id":"bad","type":"core.world-clock","frame":[4,0,4,3],"config":{"zones":[{"timeZone":"Mars/Olympus"}]}}
        ]}]}
        """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let widgets = try #require(layout.pages.first).widgets
        #expect(LayoutProblem.list(layout: layout, error: nil, widgetProblem: registry.problem(for:)) == [
            LayoutProblem(code: .badConfig, widgetID: "bad", page: 0)
        ])
        for widget in widgets {
            let view = registry.makeView(for: widget, metrics: metrics, actions: NoActions(), state: StateStore())
            #expect(problem(view) == registry.problem(for: widget))
        }
    }

    // Checks the size rule of each built-in type on the 32x9 grid: the minimum loads, one cell less in either
    // direction is refused, and the full grid loads. The values come from the size table of the square-grid spec.
    @Test(arguments: [true, false]) func builtInSizeRulesOnTheSquareGrid(loadsWebPages: Bool) throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: loadsWebPages)
        let minimums: [String: (Int, Int)] = [
            "core.status-list": (6, 4), "core.web": (4, 2), "core.weather": (2, 2),
            "core.calendar": (4, 4), "core.world-clock": (4, 3), "core.timer": (2, 2), "core.system-graph": (4, 2),
            "core.usage": (4, 4), "core.attention": (8, 4), "core.github": (4, 4),
        ]
        let types = Set(minimums.keys).union(["claude.pet", "core.slider", "core.button"])
        #expect(Set(registry.sizeRules.keys) == types)
        for (type, (columns, rows)) in minimums {
            let rule = try #require(registry.sizeRule(for: type), "\(type)")
            #expect(rule.allows(GridSize(columns: columns, rows: rows)), "\(type) minimum")
            #expect(!rule.allows(GridSize(columns: columns - 1, rows: rows)), "\(type) one column less")
            #expect(!rule.allows(GridSize(columns: columns, rows: rows - 1)), "\(type) one row less")
            #expect(rule.allows(GridSize.required), "\(type) full grid")
        }

        // The pet needs three rows when it has only three columns.
        let pet = try #require(registry.sizeRule(for: "claude.pet"))
        for (w, h) in [(3, 3), (3, 4), (4, 2), (6, 3)] {
            #expect(pet.allows(GridSize(columns: w, rows: h)))
        }
        for (w, h) in [(2, 3), (3, 2), (4, 1)] {
            #expect(!pet.allows(GridSize(columns: w, rows: h)))
        }

        // The slider accepts a compact column or a full-size pill.
        let slider = try #require(registry.sizeRule(for: "core.slider"))
        for (w, h) in [(1, 3), (2, 4), (4, 2), (2, 9), (32, 2), (32, 9)] {
            #expect(slider.allows(GridSize(columns: w, rows: h)), "slider \(w)x\(h)")
        }
        for (w, h) in [(1, 1), (1, 2), (2, 2), (3, 3), (1, 4), (2, 3), (3, 2), (4, 1)] {
            #expect(!slider.allows(GridSize(columns: w, rows: h)), "slider \(w)x\(h)")
        }

        // The button has six fixed sizes only.
        let button = try #require(registry.sizeRule(for: "core.button"))
        for (w, h) in [(1, 1), (2, 2), (3, 3), (4, 4), (4, 2), (6, 3)] {
            #expect(button.allows(GridSize(columns: w, rows: h)), "button \(w)x\(h)")
        }
        for (w, h) in [(1, 2), (2, 1), (5, 5), (3, 2), (2, 4), (6, 4), (8, 4)] {
            #expect(!button.allows(GridSize(columns: w, rows: h)), "button \(w)x\(h)")
        }
    }

    // A registered type reports its size rule; an unknown type reports nil; a second registration replaces the first.
    @Test func registersAndReportsSizeRule() {
        let registry = WidgetRegistry()
        registry.register(Probe.self)
        #expect(isAny(registry.sizeRule(for: "test.probe")))
        #expect(isAny(registry.sizeRules["test.probe"]))
        #expect(registry.sizeRule(for: "nope") == nil)

        let one = GridSize(columns: 1, rows: 1)
        registry.register(WidgetDescriptor(
            type: "test.probe", displayName: "Probe 2", sizeRule: .fixed([one]), make: { _ in AnyView(EmptyView()) }))
        guard case .fixed(let sizes) = registry.sizeRule(for: "test.probe") else {
            Issue.record("The second registration did not replace the first.")
            return
        }
        #expect(sizes == [one])
        #expect(registry.sizeRules.count == 1)
    }

    // An empty config object uses the config defaults and makes a view.
    @Test func makesViewWithEmptyConfig() {
        let registry = WidgetRegistry()
        registry.register(Probe.self)
        let result = registry.makeView(for: placed("test.probe"), metrics: metrics, actions: NoActions(), state: StateStore())
        #expect(problem(result) == nil)
    }

    // A config value of the wrong type becomes a badConfig problem.
    @Test func badConfigBecomesProblem() {
        let registry = WidgetRegistry()
        registry.register(Probe.self)
        let config: JSONValue = .object(["count": .string("three")])
        let result = registry.makeView(for: placed("test.probe", config: config), metrics: metrics, actions: NoActions(), state: StateStore())
        guard case .badConfig(let text) = problem(result) else {
            Issue.record("Expected badConfig, got \(String(describing: problem(result)))")
            return
        }
        #expect(text.hasPrefix("count: "))
    }

    // A non-decoding error from make becomes a badConfig problem with the error description.
    @Test func otherErrorBecomesBadConfig() {
        struct Boom: Error {}
        let registry = WidgetRegistry()
        registry.register(WidgetDescriptor(
            type: "test.boom", displayName: "Boom", sizeRule: .any, make: { _ in throw Boom() }))
        let result = registry.makeView(for: placed("test.boom"), metrics: metrics, actions: NoActions(), state: StateStore())
        #expect(problem(result) == .badConfig(String(describing: Boom())))
    }

    // A problem from the validator is returned as is, and make is not called.
    @Test func validatorProblemIsPassedThrough() {
        let counter = CallCounter()
        let registry = WidgetRegistry()
        registry.register(WidgetDescriptor(
            type: "test.count", displayName: "Count", sizeRule: .any,
            make: { _ in
                counter.count += 1
                return AnyView(EmptyView())
            }))
        let result = registry.makeView(
            for: placed("test.count", problem: .outOfBounds), metrics: metrics, actions: NoActions(), state: StateStore())
        #expect(problem(result) == .outOfBounds)
        #expect(counter.count == 0)
    }

    // The problem lookup agrees with the error tile and makes no view.
    @Test func problemAgreesWithMakeView() {
        let counter = CallCounter()
        let registry = WidgetRegistry()
        registry.register(Probe.self)
        registry.register(WidgetDescriptor(
            type: "test.count", displayName: "Count", sizeRule: .any,
            make: { _ in
                counter.count += 1
                return AnyView(EmptyView())
            }))
        let widgets = [
            placed("test.probe"),
            placed("test.probe", config: .object(["count": .string("three")])),
            placed("test.missing"),
            placed("test.probe", problem: .unsupportedSize),
        ]
        for widget in widgets {
            let tile = problem(registry.makeView(for: widget, metrics: metrics, actions: NoActions(), state: StateStore()))
            #expect(registry.problem(for: widget) == tile)
        }
        guard case .badConfig(let text)? = registry.problem(for: widgets[1]) else {
            Issue.record("Expected badConfig")
            return
        }
        #expect(text.hasPrefix("count: "))
        // A descriptor with no config check reports no problem, and the lookup never calls make.
        #expect(registry.problem(for: placed("test.count")) == nil)
        #expect(counter.count == 0)
    }

    // A descriptor whose id check throws gives a badConfig problem from makeView, and make is not called.
    @Test func checkIDRunsInMakeView() {
        struct BadID: Error {}
        let counter = CallCounter()
        let registry = WidgetRegistry()
        registry.register(WidgetDescriptor(
            type: "test.id", displayName: "ID", sizeRule: .any,
            checkID: { _ in throw BadID() },
            make: { _ in
                counter.count += 1
                return AnyView(EmptyView())
            }))
        let widget = placed("test.id")
        guard case .failure(.badConfig(_)) = registry.makeView(
            for: widget, metrics: metrics, actions: NoActions(), state: StateStore())
        else {
            Issue.record("Expected badConfig from makeView")
            return
        }
        #expect(registry.problem(for: widget) == .badConfig(String(describing: BadID())))
        #expect(counter.count == 0)
    }

    // Checks that the empty cells are the cells that no frame covers, also with a frame outside the grid.
    @Test func emptyCellsAreTheCellsWithNoWidget() {
        let grid = GridSize(columns: 3, rows: 2)
        let frames = [GridFrame(x: 0, y: 0, w: 2, h: 1), GridFrame(x: 2, y: 1, w: 5, h: 9)]
        #expect(GridView.emptyCells(grid: grid, frames: frames) == [
            GridFrame(x: 2, y: 0, w: 1, h: 1), GridFrame(x: 0, y: 1, w: 1, h: 1), GridFrame(x: 1, y: 1, w: 1, h: 1),
        ])
        #expect(GridView.emptyCells(grid: grid, frames: [GridFrame(x: 0, y: 0, w: 3, h: 2)]).isEmpty)
        let far = [GridFrame(x: .max, y: .min, w: .max, h: .max), GridFrame(x: -4, y: -4, w: -1, h: 2)]
        #expect(GridView.emptyCells(grid: grid, frames: far).count == 6)
        #expect(GridView.emptyCells(grid: GridSize(columns: 0, rows: 2), frames: []).isEmpty)
    }
}
