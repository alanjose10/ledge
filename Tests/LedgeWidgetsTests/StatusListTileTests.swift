import AppKit
import LedgeCore
import SwiftUI
import Testing
@testable import LedgeWidgets

private struct NoActions: ActionDispatching {
    func run(_ action: Action) async -> Result<Void, ActionError> { .success(()) }
}

@MainActor @Suite struct StatusListTileTests {
    /// True when a pixel in the left part of the view is green: the mark of an item with the state `ok`.
    private func showsGreenMark(_ host: NSView) -> Bool {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide / 6 {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.greenComponent > color.redComponent + 0.2, color.greenComponent > color.blueComponent + 0.2 {
                    return true
                }
            }
        }
        return false
    }

    // Checks that a status list with no placeholder shows an item of its topic. The tile was empty and black before.
    @Test func tileWithNoPlaceholderShowsItsItems() async throws {
        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: false)
        let json = """
            {"version": 1, "grid": {"columns": 32, "rows": 9}, "pages": [{"name": "Main", "widgets": [
              {"id": "services", "type": "core.status-list", "frame": [0, 0, 32, 9], "config": {"topic": "dev.services"}}]}]}
            """
        let model = DashboardModel()
        model.apply(layout: try LayoutLoader.load(Data(json.utf8), sizeRule: registry.sizeRule(for:)).get(), error: nil)
        let store = StateStore()
        try await store.publish(
            Topic("dev.services")!,
            .object(["items": .array([.object(["label": .string("web"), "state": .string("ok")])])]))

        let host = NSHostingView(
            rootView: GridView(model: model, registry: registry, actions: NoActions(), state: store)
                .environment(\.colorScheme, .dark))
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 180)
        // The window gives the tile its task. It is never put on a display.
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host

        #expect(await waitUntil { showsGreenMark(host) })
    }
}
