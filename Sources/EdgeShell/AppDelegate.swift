import AppKit
import EdgeCore
import EdgeServices
import EdgeWidgets

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let defaults = UserDefaults.standard

    // The app keeps these objects alive while it runs.
    private var simulator: SimulatorWindow?
    private var displayManager: DisplayManager?
    private var statusItem: StatusItemController?
    private var layoutStore: LayoutStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let registry = WidgetRegistry()
        registerBuiltIns(registry)

        let model = DashboardModel()

        let runner = ActionRunner(workspace: SystemWorkspace(), pages: { model })
        let actions = runner.dispatcher(origin: .layout)

        let panelGrid = GridView(model: model, registry: registry, actions: actions)
        let simulatorGrid = GridView(model: model, registry: registry, actions: actions)

        let panel = DashboardPanel(content: panelGrid)
        let displayManager = DisplayManager(panel: panel, defaults: defaults)
        let statusItem = StatusItemController(model: model, displayManager: displayManager, defaults: defaults) {
            [weak self] shown in self?.setSimulatorShown(shown)
        }
        displayManager.start()

        let sizeRules = registry.sizeRules
        let layoutStore = LayoutStore(directory: LayoutStore.defaultDirectory) { sizeRules[$0] }
        statusItem.layoutStore = layoutStore
        do {
            try layoutStore.start { snapshot in
                model.apply(layout: snapshot.layout, error: snapshot.error)
                statusItem.refresh()
            }
            statusItem.canReload = true
        } catch {
            EdgeLog.layout.error("Cannot start the layout store: \(Self.code(of: error), privacy: .public)")
            model.apply(layout: nil, error: .unreadable(error.localizedDescription))
            statusItem.refresh()
        }

        let simulator = SimulatorWindow(content: simulatorGrid)
        simulator.delegate = self
        simulator.center()

        self.simulator = simulator
        self.displayManager = displayManager
        self.statusItem = statusItem
        self.layoutStore = layoutStore

        defaults.register(defaults: [StatusItemController.showSimulatorKey: true])
        if defaults.bool(forKey: StatusItemController.showSimulatorKey) {
            setSimulatorShown(true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === simulator else { return }
        defaults.set(false, forKey: StatusItemController.showSimulatorKey)
    }

    private func setSimulatorShown(_ shown: Bool) {
        guard let simulator else { return }
        if shown {
            simulator.makeKeyAndOrderFront(nil)
            // An accessory app is not active after a start from a terminal or the menu bar,
            // so a plain order front puts the window behind the windows of the active app.
            simulator.orderFrontRegardless()
            NSApp.activate()
        } else {
            simulator.close()
        }
    }

    private static func code(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}
