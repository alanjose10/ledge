import AppKit
import EdgeCore
import EdgeServices

let mode: LaunchMode
switch LaunchMode.resolve(environment: ProcessInfo.processInfo.environment, defaultHome: EdgePaths.configDirectory) {
case .success(let resolved):
    mode = resolved
case .failure(let error):
    // Never the default folder in its place: a typo must not make a test instance use the owner's files.
    EdgeLog.state.error("EDGE_DASHBOARD_HOME is not usable. The app quits.")
    fputs("EdgeDashboard: \(error.message)\n", stderr)
    exit(2)
}

// A private home that is a file, a symlink or not usable stops the app: it must never run with no socket for a check.
if mode.quitsWhenHomeUnusable {
    do {
        try ConfigFolder.prepare(mode.home)
    } catch {
        EdgeLog.state.error("The private home is not usable. The app quits.")
        fputs("EdgeDashboard: EDGE_DASHBOARD_HOME is not a usable folder\n", stderr)
        exit(2)
    }
}

let app = NSApplication.shared
// `NSApplication.delegate` is weak, so a top-level constant keeps the delegate alive.
let delegate = AppDelegate(mode: mode)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
