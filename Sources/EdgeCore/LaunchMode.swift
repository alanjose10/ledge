import Foundation

/// What the app starts. Private mode (`EDGE_DASHBOARD_HOME` is set) is for an isolated instance for a check:
/// it shows nothing on the screen by default, and it touches nothing outside its home folder.
public struct LaunchMode: Sendable, Equatable {
    /// `1` shows the simulator window in private mode. The normal mode ignores it.
    public static let simulatorEnvironmentKey = "EDGE_DASHBOARD_SIMULATOR"

    public enum SimulatorStart: Sendable, Equatable {
        /// The saved setting of the menu item decides.
        case savedSetting
        case shown
        case hidden
    }

    public let home: URL
    public let isPrivate: Bool
    public let simulator: SimulatorStart

    /// The panel can cover the only display, so private mode never makes it.
    public var makesPanel: Bool { !isPrivate }
    /// The menu bar item is also the only place that changes the login item.
    public var makesStatusItem: Bool { !isPrivate }
    public var managesLoginItem: Bool { makesStatusItem }
    /// Private mode never reads or writes the `UserDefaults` standard domain.
    public var usesSavedSettings: Bool { !isPrivate }
    /// Private mode never shows the Accessibility or the Automation prompt.
    public var mayAskForPermission: Bool { !isPrivate }
    /// The poll runs AppleScript against Chrome. Its check before the script cannot rule out a prompt in all
    /// cases, and a bare binary gets the permissions of the process that started it, so private mode skips it.
    public var pollsNowPlaying: Bool { !isPrivate }
    /// Private mode makes no network request, so the weather service does not run.
    public var fetchesWeather: Bool { !isPrivate }
    /// Calendar data is personal, and EventKit shows a prompt, so private mode does not start the calendar service.
    public var readsCalendar: Bool { !isPrivate }
    /// Private mode shows no notification prompt and no banner. The timers still run.
    public var sendsNotifications: Bool { !isPrivate }
    /// The `shell`, `shortcut`, `open-app` and `open-url` actions, and a tap that brings a terminal to the front,
    /// act on the owner's session, so private mode refuses them. `page` still runs.
    public var actsOnSession: Bool { !isPrivate }
    /// The web widget shows a tile with a fixed text in private mode, and loads no page.
    public var loadsWebPages: Bool { !isPrivate }
    /// Private mode never opens the touch device, so it never asks for the Input Monitoring permission.
    public var usesTouchDevice: Bool { !isPrivate }
    /// Private mode has no volume service, so the `level` action fails there.
    public var controlsVolume: Bool { !isPrivate }
    /// Private mode never writes DDC/CI to the Edge.
    public var controlsEdgeBrightness: Bool { !isPrivate }
    /// A private home that is a file, a symlink or not usable stops the app. The normal mode runs on with no socket.
    public var quitsWhenHomeUnusable: Bool { isPrivate }

    /// With the Edge connected, an open simulator at start is noise, so the saved setting only counts with no target.
    public static func showsSimulatorAtStart(savedSetting: Bool, hasPanelTarget: Bool) -> Bool {
        savedSetting && !hasPanelTarget
    }

    public init(home: URL, isPrivate: Bool, simulator: SimulatorStart) {
        self.home = home
        self.isPrivate = isPrivate
        self.simulator = simulator
    }

    public static func resolve(
        environment: [String: String], defaultHome: URL, lookup: EdgePaths.FileLookup = .system
    ) -> Result<LaunchMode, EdgePaths.HomeError> {
        EdgePaths.home(environment: environment, defaultDirectory: defaultHome, lookup: lookup).map { home in
            guard home.isPrivate else { return LaunchMode(home: home.directory, isPrivate: false, simulator: .savedSetting) }
            let simulator: SimulatorStart = environment[simulatorEnvironmentKey] == "1" ? .shown : .hidden
            return LaunchMode(home: home.directory, isPrivate: true, simulator: simulator)
        }
    }
}
