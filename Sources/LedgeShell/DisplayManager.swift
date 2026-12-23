import AppKit
import LedgeCore
import LedgeServices

/// Puts the panel on the target display, and follows display changes.
@MainActor final class DisplayManager {
    static let savedDisplayKey = "targetDisplayUUID"
    static let unlockedKey = "unlockEdge"

    private let panel: DashboardPanel
    private let defaults: UserDefaults
    private var observer: (any NSObjectProtocol)?

    private(set) var target: DisplayInfo?
    /// The screen of the target, where the panel is when the dashboard is on. Nil when no display is the target.
    private(set) var screen: NSScreen?
    /// Nil in private mode, and until the app makes the touch input.
    weak var touchInjector: TouchInjector? {
        didSet { touchInjector?.dashboardOn = dashboardOn }
    }
    /// Ends typing mode and closes each "Open Web Tile" window. Off calls it before the panel orders out.
    var beforeDashboardOff: (@MainActor () -> Void)?
    /// Called after each refresh of the target.
    var onTargetChange: (@MainActor () -> Void)?

    init(panel: DashboardPanel, defaults: UserDefaults = .standard) {
        self.panel = panel
        self.defaults = defaults
        defaults.register(defaults: [StatusItemController.dashboardOnKey: true])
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

    /// False when the "Dashboard On/Off" item hides the panel. The touch device stays seized. On by default.
    var dashboardOn: Bool {
        get { defaults.bool(forKey: StatusItemController.dashboardOnKey) }
        set {
            defaults.set(newValue, forKey: StatusItemController.dashboardOnKey)
            LedgeLog.display.info("dashboard on=\(newValue, privacy: .public)")
            touchInjector?.dashboardOn = newValue
            perform(DashboardPanelPlan.switched(on: newValue, hasTarget: screen != nil))
        }
    }

    private func perform(_ steps: [PanelStep]) {
        for step in steps {
            switch step {
            case .beforeOff: beforeDashboardOff?()
            case .detach: panel.detach()
            case .attach: if let screen { panel.attach(to: screen) }
            }
        }
    }

    private func applyUnlocked() {
        let unlocked = self.unlocked
        LedgeLog.display.info("unlocked=\(unlocked, privacy: .public)")
        panel.setJoinsAllSpaces(!unlocked)
    }

    func start() {
        guard observer == nil else { return }
        // Before the first attach, so that an unlocked panel orders in on the current Space only.
        applyUnlocked()
        // `refresh` reads the saved state, so an off dashboard never shows at launch.
        LedgeLog.display.info("dashboard on=\(self.dashboardOn, privacy: .public)")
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
            LedgeLog.display.info(
                "display name=\(display.name, privacy: .public) uuid=\(display.uuid, privacy: .public)")
        }
        let oldUUID = target?.uuid
        target = DisplayPicker.pick(from: present, savedUUID: selectedUUID)
        if let target, let screen = screens.first(where: { Self.info(for: $0)?.uuid == target.uuid }) {
            LedgeLog.display.info("target name=\(target.name, privacy: .public)")
            self.screen = screen
            // Before the panel moves, so that the injector ends a gesture with the old frame. `postEvent` is
            // asynchronous, so the events it queues can still arrive after the move.
            touchInjector?.screenChanged(screen)
            perform(DashboardPanelPlan.refresh(
                dashboardOn: dashboardOn, hasTarget: true, movedUnlocked: unlocked && oldUUID != target.uuid))
        } else {
            target = nil
            screen = nil
            LedgeLog.display.info("no target")
            touchInjector?.screenChanged(nil)
            perform(DashboardPanelPlan.refresh(dashboardOn: dashboardOn, hasTarget: false, movedUnlocked: false))
        }
        onTargetChange?()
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
