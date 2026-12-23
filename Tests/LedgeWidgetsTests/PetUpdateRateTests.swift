import AppKit
import LedgeCore
import SwiftUI
import Testing
@testable import LedgeWidgets

private struct NoActions: ActionDispatching {
    func run(_ action: Action) async -> Result<Void, ActionError> { .success(()) }
}

private final class CountingHost<Content: View>: NSHostingView<Content> {
    var layouts = 0
    override func layout() {
        super.layout()
        layouts += 1
    }
}

@MainActor @Suite struct PetUpdateRateTests {
    // The pet moves 5 times each second, so its window must not lay out at the refresh rate of the display.
    // A window update costs CPU for each tile of the page, not only for the pet.
    @Test func petUpdatesTheWindowOnlyAtItsTicks() async throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        let json = """
        {"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"Main","widgets":[
           {"id":"pet","type":"claude.pet","frame":[0,0,3,3]}
        ]}]}
        """
        let model = DashboardModel()
        model.apply(layout: try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get(), error: nil)
        let host = CountingHost(rootView: GridView(model: model, registry: registry, actions: NoActions(), state: StateStore()))
        host.frame = CGRect(x: 0, y: 0, width: 1280, height: 360)
        let panel = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.alphaValue = 0
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }

        #expect(await waitUntil { host.layouts > 0 })
        try await Task.sleep(for: .milliseconds(500))
        let before = host.layouts
        let start = ContinuousClock.now
        // This measures a rate, so it needs a fixed time and not a condition.
        try await Task.sleep(for: .seconds(2))
        let seconds = (ContinuousClock.now - start) / .seconds(1)
        let rate = Double(host.layouts - before) / seconds
        // Above 0: the animation runs. Below 15: 5 ticks, with room for other updates.
        #expect(rate > 1 && rate < 15, "The window had \(rate) layouts each second.")
    }
}
