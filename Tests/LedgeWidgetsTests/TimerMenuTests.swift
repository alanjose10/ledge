import AppKit
import LedgeCore
import SwiftUI
import Testing
@testable import LedgeWidgets

@MainActor private final class TimerActions: ActionDispatching {
    var sent: [Action] = []

    func run(_ action: Action) async -> Result<Void, ActionError> {
        sent.append(action)
        return .success(())
    }
}

@MainActor @Suite struct TimerMenuTests {
    // A hold opens the menu. The release must not reset the timer or select a duration.
    @Test func holdShowsChoices() async throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"Main","widgets":[
           {"id":"focus","type":"core.timer","frame":[0,0,2,2],"config":{"label":"Focus","minutes":25}},
           {"id":"tea","type":"core.timer","frame":[8,0,2,2],"config":{"label":"Tea","minutes":5}},
           {"id":"large","type":"core.timer","frame":[0,5,4,4]}
        ]},{"name":"Other","widgets":[
           {"id":"other","type":"core.timer","frame":[10,4,2,2]}
        ]}]}
        """
        let layout = try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get()
        let model = DashboardModel()
        model.apply(layout: layout, error: nil)
        let actions = TimerActions()
        let host = NSHostingView(rootView: GridView(model: model, registry: registry, actions: actions, state: StateStore()))
        host.frame = CGRect(x: 0, y: 0, width: 2560, height: 720)
        let panel = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        // SwiftUI accepts a press only after AppKit has the panel in its window list.
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        // SwiftUI ends a press in the next update of the view. A person cannot start a new press before that update,
        // but a test can, and the new press then never reaches its hold time. This occurred on the CI runner.
        // One pass of the run loop and one layout give SwiftUI that update.
        func settle() {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            host.layoutSubtreeIfNeeded()
        }

        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
            if type == .leftMouseDown { settle() }
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: 720 - y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            NSApp.sendEvent(event)
        }

        func tap(_ x: CGFloat, _ y: CGFloat) throws {
            try send(.leftMouseDown, x, y)
            try send(.leftMouseUp, x, y)
        }

        // The hidden panel has no accessibility children. A control has a lighter surface than an empty cell.
        func controlVisible(_ x: CGFloat, _ y: CGFloat) -> Bool {
            host.layoutSubtreeIfNeeded()
            let region = CGRect(x: x, y: y, width: 4, height: 4)
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: region) else { return false }
            host.cacheDisplay(in: region, to: bitmap)
            return (bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.15
        }

        func menuVisible() -> Bool { controlVisible(342, 110) }

        // A touch on the first tile must leave the original countdown intact.
        try send(.leftMouseDown, 80, 80)
        let responded = await waitUntil { menuVisible() || !actions.sent.isEmpty }
        try send(.leftMouseUp, -10000, -10000)
        try #require(responded)
        #expect(actions.sent.isEmpty)
        #expect(menuVisible())
        #expect(!panel.isKeyWindow)

        // A tap on two minutes selects the duration. Only a separate tap starts the timer.
        try tap(400, 112)
        try #require(await waitUntil { !actions.sent.isEmpty && !menuVisible() })
        #expect(actions.sent == [.timer(id: "focus", op: .select(minutes: 2))])
        try tap(80, 80)
        try #require(await waitUntil { actions.sent.count == 2 })
        #expect(actions.sent.last == .timer(id: "focus", op: .toggle))

        // The first tap outside closes the menu. Only the second tap can reach a different tile.
        try send(.leftMouseDown, 80, 80)
        try #require(await waitUntil { menuVisible() })
        try send(.leftMouseUp, 80, 80)
        try tap(720, 80)
        try #require(await waitUntil { !menuVisible() })
        #expect(actions.sent.count == 2)
        try tap(720, 80)
        try #require(await waitUntil { actions.sent.count == 3 })
        #expect(actions.sent.last == .timer(id: "tea", op: .toggle))
        #expect(!panel.isKeyWindow)

        // Reset acts only on the timer that opened the menu.
        try send(.leftMouseDown, 80, 80)
        try #require(await waitUntil { menuVisible() })
        try send(.leftMouseUp, 80, 80)
        try tap(320, 370)
        try #require(await waitUntil { actions.sent.count == 4 && !menuVisible() })
        #expect(actions.sent.last == .timer(id: "focus", op: .reset))

        // A large tile keeps its direct reset on a hold.
        try send(.leftMouseDown, 160, 560)
        let reset = await waitUntil { actions.sent.count == 5 }
        try send(.leftMouseUp, 160, 560)
        #expect(reset)
        #expect(actions.sent.last == .timer(id: "large", op: .reset))
        #expect(!menuVisible())

        // A layout change must discard the old menu even if the same timer stays on the page.
        try send(.leftMouseDown, 80, 80)
        try #require(await waitUntil { menuVisible() })
        try send(.leftMouseUp, 80, 80)
        let updated = json.replacingOccurrences(of: "Focus", with: "Work")
        model.apply(layout: try LayoutLoader.load(Data(updated.utf8), sizeRule: registry.sizeRule(for:)).get(), error: nil)
        try #require(await waitUntil { !menuVisible() })
        #expect(actions.sent.count == 5)

        // A page change must close the menu and let the first tap reach the new page.
        try send(.leftMouseDown, 80, 80)
        try #require(await waitUntil { menuVisible() })
        try send(.leftMouseUp, 80, 80)
        try model.switchPage(.next)
        // The menu disappears before the second timer completes its slide.
        try #require(await waitUntil { !menuVisible() && controlVisible(880, 338) })
        try tap(880, 400)
        try #require(await waitUntil { actions.sent.count == 6 })
        #expect(actions.sent.last == .timer(id: "other", op: .toggle))
    }
}
