import AppKit

let app = NSApplication.shared
// `NSApplication.delegate` is weak, so a top-level constant keeps the delegate alive.
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
