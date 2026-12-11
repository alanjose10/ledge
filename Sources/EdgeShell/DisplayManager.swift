import AppKit
import EdgeCore
import EdgeServices

/// Puts the panel on the target display, and follows display changes.
@MainActor final class DisplayManager {
    static let savedDisplayKey = "targetDisplayUUID"
    static let unlockedKey = "unlockEdge"

    private let panel: DashboardPanel
    private let defaults: UserDefaults
    private var observer: (any NSObjectProtocol)?

    private(set) var target: DisplayInfo?
    /// The screen of the target, where the panel is. Nil when the panel is not shown.
    private(set) var screen: NSScreen?
    /// Nil in private mode, and until the app makes the touch input.
    weak var touchInjector: TouchInjector?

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

    /// True when the panel is on one Space of the Edge only ("Unlock Edge"). Off by default.
    var unlocked: Bool {
        get { defaults.bool(forKey: Self.unlockedKey) }
        set {
            defaults.set(newValue, forKey: Self.unlockedKey)
            applyUnlocked()
        }
    }

    private func applyUnlocked() {
        let unlocked = self.unlocked
        EdgeLog.display.info("unlocked=\(unlocked, privacy: .public)")
        panel.setJoinsAllSpaces(!unlocked)
    }

    func start() {
        guard observer == nil else { return }
        // Before the first attach, so that an unlocked panel orders in on the current Space only.
        applyUnlocked()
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
        let oldUUID = target?.uuid
        target = DisplayPicker.pick(from: present, savedUUID: selectedUUID)
        if let target, let screen = screens.first(where: { Self.info(for: $0)?.uuid == target.uuid }) {
            EdgeLog.display.info("target name=\(target.name, privacy: .public)")
            self.screen = screen
            // Before the panel moves, so that the injector ends a gesture with the old frame. `postEvent` is
            // asynchronous, so the events it queues can still arrive after the move.
            touchInjector?.screenChanged(screen)
            if unlocked, oldUUID != target.uuid {
                // Unlocked, the attach keeps a shown panel on its Space, which is on the old display. Ordered out,
                // the panel orders in on the current Space of the new display.
                panel.detach()
            }
            panel.attach(to: screen)
        } else {
            target = nil
            screen = nil
            EdgeLog.display.info("no target")
            touchInjector?.screenChanged(nil)
            panel.detach()
        }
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
