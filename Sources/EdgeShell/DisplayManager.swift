import AppKit
import EdgeCore
import EdgeServices

/// Puts the panel on the target display, and follows display changes.
@MainActor final class DisplayManager {
    static let savedDisplayKey = "targetDisplayUUID"

    private let panel: DashboardPanel
    private let defaults: UserDefaults
    private var observer: (any NSObjectProtocol)?

    private(set) var target: DisplayInfo?
    var onChange: (() -> Void)?

    init(panel: DashboardPanel, defaults: UserDefaults = .standard) {
        self.panel = panel
        self.defaults = defaults
    }

    var displays: [DisplayInfo] {
        NSScreen.screens.compactMap(Self.info(for:))
    }

    /// Nil means automatic choice.
    var selectedUUID: String? {
        get { defaults.string(forKey: Self.savedDisplayKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Self.savedDisplayKey)
            } else {
                defaults.removeObject(forKey: Self.savedDisplayKey)
            }
            refresh()
        }
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        let screens = NSScreen.screens
        let present = screens.compactMap(Self.info(for:))
        for display in present {
            EdgeLog.display.info(
                "display name=\(display.name, privacy: .public) uuid=\(display.uuid, privacy: .public)")
        }
        target = DisplayPicker.pick(from: present, savedUUID: selectedUUID)
        if let target, let screen = screens.first(where: { Self.info(for: $0)?.uuid == target.uuid }) {
            EdgeLog.display.info("target name=\(target.name, privacy: .public)")
            panel.attach(to: screen)
        } else {
            target = nil
            EdgeLog.display.info("no target")
            panel.detach()
        }
        onChange?()
    }

    private static func info(for screen: NSScreen) -> DisplayInfo? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
        let id = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        // CGDisplayPixelsWide gives points in a HiDPI mode, so read the pixel size from the mode.
        let mode = CGDisplayCopyDisplayMode(id)
        return DisplayInfo(
            uuid: CFUUIDCreateString(nil, uuid) as String,
            name: screen.localizedName,
            pixelSize: CGSize(width: mode?.pixelWidth ?? 0, height: mode?.pixelHeight ?? 0),
            isMain: CGDisplayIsMain(id) != 0)
    }
}
