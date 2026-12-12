import AppKit
import EdgeCore
import EdgeServices
import EdgeWidgets

/// The menu bar item (§6.5). It builds its menu again each time the menu opens.
@MainActor final class StatusItemController: NSObject, NSMenuDelegate {
    static let showSimulatorKey = "showSimulator"
    static let touchOtherAppsKey = "touchOtherApps"
    /// `DisplayManager` reads and writes it, and registers its default.
    static let dashboardOnKey = "dashboardOn"

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let model: DashboardModel
    private let displayManager: DisplayManager
    private let defaults: UserDefaults
    private let loginItem: any LoginItemControlling
    private let setSimulatorShown: @MainActor (Bool) -> Void
    private let isSimulatorShown: @MainActor () -> Bool
    /// Set when a register call threw. The item then stays unavailable until the next start.
    private var loginItemFailed = false

    /// Nil until the app makes the store. The layout items are disabled until then.
    var layoutStore: LayoutStore?
    /// False until the store starts. A reload of a store that did not start does nothing.
    var canReload = false
    /// False when the socket server did not start. The app then runs with no local API.
    var socketAvailable = true
    /// Nil in private mode, which never uses the touch device.
    var touchService: (any TouchService)?
    /// True when the panel is on the Edge but the Edge has no touch device, as with a video-only link.
    var touchDeviceMissing = false {
        didSet { if touchDeviceMissing != oldValue { refresh() } }
    }
    /// Nil in private mode. The "Experimental: Touch Other Apps" item sets its switch.
    var touchInjector: TouchInjector?
    /// Nil in private mode, or before the app makes the service.
    var calendar: CalendarService?
    /// The live web views of the panel tiles, and their windows. Nil when the app makes no panel.
    var webTiles: (tiles: LiveWebTiles, windows: WebTileWindows)?

    init(
        model: DashboardModel, displayManager: DisplayManager, defaults: UserDefaults = .standard,
        loginItem: any LoginItemControlling = SystemLoginItem(),
        setSimulatorShown: @escaping @MainActor (Bool) -> Void,
        isSimulatorShown: @escaping @MainActor () -> Bool
    ) {
        self.model = model
        self.displayManager = displayManager
        self.defaults = defaults
        self.loginItem = loginItem
        self.setSimulatorShown = setSimulatorShown
        self.isSimulatorShown = isSimulatorShown
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        refresh()
    }

    static let touchDeviceMissingText = "Edge touch not connected: connect the USB-C cable again"

    /// Sets the button image from the layout error of the model and the touch device.
    func refresh() {
        let image = if model.layoutError != nil {
            NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Layout error")
        } else if touchDeviceMissing {
            NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Edge touch not connected")
        } else {
            NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Edge Dashboard")
        }
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let errors = [
            model.layoutError,
            socketAvailable ? nil : "Socket not available",
            touchDeviceMissing ? Self.touchDeviceMissingText : nil,
        ].compactMap { $0 }
        for error in errors {
            let item = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if !errors.isEmpty { menu.addItem(.separator()) }

        if let touchService {
            // A retry: the input starts after a grant, and the start returns at once while the input runs.
            touchService.start()
            if InputMonitoringPermission.status != .granted {
                menu.addItem(item("Grant Input Monitoring Permission…", #selector(openInputMonitoringSettings)))
                menu.addItem(.separator())
            }
        }

        // Checked each time the menu opens, so the item goes away after a grant in System Settings.
        if CalendarPermission.status != .fullAccess, CalendarToday.isWanted(by: model.layout) {
            menu.addItem(item("Grant Calendar Access…", #selector(openCalendarSettings)))
            menu.addItem(.separator())
        }

        // Checked each time the menu opens, so the item goes away after the user grants the permission.
        // Touch for other apps posts its events with `postToPid`, which needs the permission.
        let touchOtherApps = defaults.bool(forKey: Self.touchOtherAppsKey)
        if !AccessibilityPermission.isGranted, model.layout?.needsAccessibility == true || touchOtherApps {
            menu.addItem(item("Grant Accessibility Permission…", #selector(openAccessibilitySettings)))
            menu.addItem(.separator())
        }

        let dashboard = NSMenuItem()
        dashboard.view = MenuSwitchRow(title: "Dashboard", isOn: displayManager.dashboardOn) { [displayManager] isOn in
            displayManager.dashboardOn = isOn
        }
        menu.addItem(dashboard)
        menu.addItem(.separator())

        let hasStore = layoutStore != nil
        menu.addItem(item("Reload Layout", #selector(reloadLayout), enabled: hasStore && canReload))
        menu.addItem(item("Open Layout File", #selector(openLayoutFile), enabled: hasStore))
        menu.addItem(item("Reveal Config Folder", #selector(revealConfigFolder), enabled: hasStore))

        let pages = NSMenuItem(title: "Page", action: nil, keyEquivalent: "")
        pages.submenu = pageMenu()
        pages.isEnabled = model.layout != nil
        menu.addItem(pages)

        // Read each time the menu opens, so the list follows a reload of the layout and the load of each tile.
        if let webTiles {
            let entries = OpenWebTile.entries(in: model.layout, loaded: webTiles.tiles.loadedIDs)
            if !entries.isEmpty {
                let open = NSMenuItem(title: "Open Web Tile", action: nil, keyEquivalent: "")
                open.submenu = openWebTileMenu(entries)
                menu.addItem(open)
            }
        }

        let displays = NSMenuItem(title: "Display", action: nil, keyEquivalent: "")
        displays.submenu = displayMenu()
        menu.addItem(displays)

        // Off and on again is the recovery from a wrong Space: `setJoinsAllSpaces` orders the panel out and in.
        let unlock = item("Unlock Edge", #selector(toggleUnlocked))
        unlock.state = displayManager.unlocked ? .on : .off
        unlock.toolTip = "Unlock: the dashboard stays on the Edge desktop shown now, and the other Edge desktops are free for apps. "
            + "Lock: the dashboard covers every Edge desktop."
        menu.addItem(unlock)

        let otherApps = item("Experimental: Touch Other Apps", #selector(toggleTouchOtherApps))
        otherApps.state = touchOtherApps ? .on : .off
        otherApps.toolTip = "Experimental: a tap or a scroll on an Edge desktop without the dashboard goes to the app under "
            + "the finger. It acts only while Unlock Edge is on, or while the dashboard is off."
        menu.addItem(otherApps)

        let simulator = item("Show Simulator", #selector(toggleSimulator))
        simulator.state = isSimulatorShown() ? .on : .off
        menu.addItem(simulator)

        // Read each time the menu opens, so an approval in System Settings shows at once.
        let loginState = LoginItemMenu.state(of: loginItem, registerFailed: loginItemFailed)
        let login = item(
            LoginItemMenu.title(for: loginState), #selector(toggleLoginItem),
            enabled: LoginItemMenu.isAvailable(loginState))
        login.state = LoginItemMenu.isChecked(loginState) ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit Edge Dashboard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    // MARK: - Submenus

    private func pageMenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (index, name) in model.pageNames.enumerated() {
            let entry = item(name, #selector(selectPage(_:)))
            entry.tag = index
            entry.state = index == model.pageIndex ? .on : .off
            submenu.addItem(entry)
        }
        return submenu
    }

    private func openWebTileMenu(_ entries: [OpenWebTileEntry]) -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for entry in entries {
            let item = item(entry.title, #selector(openWebTile(_:)), enabled: entry.isLoaded)
            item.representedObject = WebTileEntryBox(entry)
            submenu.addItem(item)
        }
        return submenu
    }

    private func displayMenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let selected = displayManager.selectedUUID

        let automatic = item("Automatic", #selector(selectDisplay(_:)))
        automatic.state = selected == nil ? .on : .off
        submenu.addItem(automatic)

        for display in displayManager.displays {
            let name = display.name.isEmpty ? "Display \(display.uuid.prefix(8))" : display.name
            let entry = item(name, #selector(selectDisplay(_:)))
            entry.representedObject = display.uuid
            entry.state = display.uuid == selected ? .on : .off
            if display.isMain {
                // The panel sits above the menu bar. On the main display it would cover this item
                // and leave no way to move it.
                entry.title = name + " (main display)"
                entry.isEnabled = false
            }
            submenu.addItem(entry)
        }
        return submenu
    }

    private func item(_ title: String, _ action: Selector, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    // MARK: - Actions

    @objc private func reloadLayout() {
        layoutStore?.reloadNow()
    }

    @objc private func openLayoutFile() {
        guard let layoutStore else { return }
        NSWorkspace.shared.open(layoutStore.fileURL)
    }

    @objc private func revealConfigFolder() {
        guard let layoutStore else { return }
        NSWorkspace.shared.activateFileViewerSelecting([layoutStore.fileURL])
    }

    @objc private func openAccessibilitySettings() {
        NSWorkspace.shared.open(AccessibilityPermission.settingsURL)
    }

    @objc private func openInputMonitoringSettings() {
        NSWorkspace.shared.open(InputMonitoringPermission.settingsURL)
    }

    @objc private func openCalendarSettings() {
        // Before a decision the app is not in the Calendars pane, so the settings page would lead nowhere.
        if CalendarPermission.status == .notDetermined {
            Task { [calendar] in
                _ = await CalendarPermission.request()
                await calendar?.refresh()
            }
        } else {
            NSWorkspace.shared.open(CalendarPermission.settingsURL)
        }
    }

    @objc private func selectPage(_ sender: NSMenuItem) {
        // A page from this menu always exists, so the only failure is a reload in between.
        try? model.switchPage(.index(sender.tag))
    }

    @objc private func openWebTile(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? WebTileEntryBox else { return }
        webTiles?.windows.open(box.entry)
    }

    @objc private func selectDisplay(_ sender: NSMenuItem) {
        displayManager.selectedUUID = sender.representedObject as? String
    }

    @objc private func toggleUnlocked() {
        displayManager.unlocked.toggle()
    }

    @objc private func toggleTouchOtherApps() {
        let on = !defaults.bool(forKey: Self.touchOtherAppsKey)
        defaults.set(on, forKey: Self.touchOtherAppsKey)
        touchInjector?.touchOtherApps = on
    }

    @objc private func toggleLoginItem() {
        let shown = LoginItemMenu.state(of: loginItem, registerFailed: loginItemFailed)
        if LoginItemMenu.click(loginItem, shown: shown) { loginItemFailed = true }
    }

    @objc private func toggleSimulator() {
        let shown = !isSimulatorShown()
        defaults.set(shown, forKey: Self.showSimulatorKey)
        setSimulatorShown(shown)
    }
}

/// `representedObject` needs an object, and the entry is a struct.
private final class WebTileEntryBox: NSObject {
    let entry: OpenWebTileEntry
    init(_ entry: OpenWebTileEntry) { self.entry = entry }
}
