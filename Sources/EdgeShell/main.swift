import AppKit
import EdgeCore
import EdgeServices
import EdgeWidgets

// A temporary start with the default layout. Task 10 replaces it.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let registry = WidgetRegistry()
registerBuiltIns(registry)
let model = DashboardModel()
switch LayoutLoader.load(Data(DefaultLayout.json.utf8), sizeRule: { registry.sizeRule(for: $0) }) {
case .success(let layout):
    model.apply(layout: layout, error: nil)
case .failure(let error):
    model.apply(layout: nil, error: error)
}
let runner = ActionRunner(workspace: SystemWorkspace(), pages: { model })
let grid = GridView(model: model, registry: registry, actions: runner.dispatcher(origin: .layout))

// Top-level constants keep the windows and the manager alive while the app runs.
let simulator = SimulatorWindow(content: grid)
simulator.center()
simulator.makeKeyAndOrderFront(nil)

let panel = DashboardPanel(content: grid)
let displayManager = DisplayManager(panel: panel)
displayManager.start()

app.run()
