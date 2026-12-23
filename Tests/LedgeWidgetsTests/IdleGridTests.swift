import AppKit
import LedgeCore
import SwiftUI
import Testing
@testable import LedgeWidgets

private struct NoActions: ActionDispatching {
    func run(_ action: Action) async -> Result<Void, ActionError> { .success(()) }
}

/// The events of the test tiles. A tile that leaves the view tree ends its `.task`, as the loop of a real tile does.
@MainActor private final class TileLog {
    var running: [String: Int] = [:]
    var starts: [String: Int] = [:]
}

private struct LoopTile: View {
    let type: String
    let log: TileLog

    var body: some View {
        Color.gray.task {
            log.running[type, default: 0] += 1
            log.starts[type, default: 0] += 1
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
            log.running[type, default: 0] -= 1
        }
    }
}

@MainActor @Suite struct IdleGridTests {
    // A pause ends the loop of a normal tile and keeps the view of a kept tile. An unload ends both. A wake starts them.
    @Test func tilesStopWhileIdle() async {
        let log = TileLog()
        let registry = WidgetRegistry()
        for (type, kept) in [("test.tile", false), ("test.web", true)] {
            registry.register(WidgetDescriptor(
                type: type, displayName: type, sizeRule: .any, keepsLoaded: kept
            ) { _ in AnyView(LoopTile(type: type, log: log)) })
        }
        let widgets = [("test.tile", 0), ("test.web", 8)].map { type, x in
            PlacedWidget(
                spec: WidgetSpec(id: String(type.dropFirst(5)), type: type, frame: GridFrame(x: x, y: 0, w: 4, h: 4), config: .emptyObject),
                problem: nil)
        }
        let model = DashboardModel()
        model.apply(layout: ValidatedLayout(grid: .required, pages: [ValidatedPage(name: "Main", widgets: widgets)]), error: nil)
        let host = NSHostingView(rootView: GridView(model: model, registry: registry, actions: NoActions(), state: StateStore()))
        host.frame = CGRect(x: 0, y: 0, width: 1280, height: 360)
        let panel = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }

        func reaches(tile: Int, web: Int) async -> Bool {
            await waitUntil {
                host.layoutSubtreeIfNeeded()
                return log.running["test.tile"] == tile && log.running["test.web"] == web
            }
        }
        #expect(await reaches(tile: 1, web: 1))
        model.activity = .paused
        #expect(await reaches(tile: 0, web: 1))
        model.activity = .active
        #expect(await reaches(tile: 1, web: 1))
        // The kept tile is the same view, so a short idle time loads no page again.
        #expect(log.starts == ["test.tile": 2, "test.web": 1])
        model.activity = .unloaded
        #expect(await reaches(tile: 0, web: 0))
        model.activity = .active
        #expect(await reaches(tile: 1, web: 1))
    }
}
