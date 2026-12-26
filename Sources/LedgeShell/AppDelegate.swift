import AppKit
import LedgeCore
import LedgeServices
import LedgeWidgets
import Synchronization

/// The problems of the last layout load. The socket handler reads it from its own task.
private final class LayoutProblemBox: Sendable {
    let problems = Mutex([LayoutProblem(code: .notLoaded)])
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let mode: LaunchMode
    /// Nil in private mode: that mode never reads or writes the standard domain.
    private let defaults: UserDefaults?
    private let layoutProblems = LayoutProblemBox()

    // The app keeps these objects alive while it runs.
    private var simulator: SimulatorWindow?
    private var displayManager: DisplayManager?
    private var statusItem: StatusItemController?
    /// Nil in private mode, which never opens the touch device.
    private var touchInjector: TouchInjector?
    /// Nil in private mode, which makes no panel. It gives the keyboard to a web tile in typing mode.
    private var typingHost: TypingWindowHost?
    /// Nil in private mode, which makes no panel. The web views of the panel tiles can move into these windows.
    private var webTileWindows: WebTileWindows?
    private var sessionConditions: SessionConditionsMonitor?
    private var layoutStore: LayoutStore?
    private var stateService: StateService?
    private var socketServer: SocketServer?
    /// Nil in private mode, which makes no network request, and when the app did not start the service.
    private var weather: WeatherService?
    private var weatherStart: Task<Void, Never>?
    /// Each layout change waits for the one before it, so the cities apply in order.
    private var weatherApply: Task<Void, Never>?
    /// Nil in private mode. It starts at the first layout with a volume control.
    private var volume: VolumeService?
    /// The delete of the stale level topics, then the start of the level services. The quit path waits for it.
    private var levelStart: Task<Void, Never>?
    private var volumeStarted = false
    /// Nil in private mode. It starts at the first layout with an Edge brightness control.
    private var brightness: EdgeBrightnessService?
    private var brightnessStarted = false
    private var model: DashboardModel?
    /// Nil in private mode. It starts at the first layout with a calendar tile.
    private var github: Task<Void, Never>?
    private var feedStore: StateStore?
    private var wantsGitHub = false
    private var wantsAttention = false
    private var wantsCalendar = false
    /// Nil in private mode, which makes no panel and is never idle.
    private var idleController: IdleController?
    private var attention: Task<Void, Never>?
    private var calendar: CalendarService?
    /// Runs in both modes. Private mode gives it a notifier that shows no prompt.
    private var timers: TimerService?
    /// Each layout change waits for the one before it, so the timers apply in order.
    private var timerApply: Task<Void, Never>?
    private var wakeObserver: (any NSObjectProtocol)?
    private var clockObserver: (any NSObjectProtocol)?
    private var screenObserver: (any NSObjectProtocol)?
    private var instanceLock: InstanceLock?
    private var signalSources: [any DispatchSourceSignal] = []

    /// Set when another instance holds the instance lock or owns the socket. This instance then quits and touches no shared file.
    private var isSecondInstance = false
    private var isTerminating = false
    private var hasRepliedToTerminate = false

    init(mode: LaunchMode) {
        self.mode = mode
        defaults = mode.usesSavedSettings ? UserDefaults.standard : nil
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installSignalHandlers()

        let registry = WidgetRegistry()
        registerBuiltIns(registry, loadsWebPages: mode.loadsWebPages)
        let model = DashboardModel()
        self.model = model
        model.onPageChange = { [weak self] in self?.pageChanged($0) }

        let sizeRules = registry.sizeRules
        let directory = mode.home
        if mode.isPrivate {
            LedgeLog.state.info("The app runs in private mode.")
        }
        let layoutStore = LayoutStore(directory: directory) { sizeRules[$0] }
        // The state service loads its file in `init`, so the folder must exist before it.
        // A folder that is a symlink or not a folder could put the state file and the socket elsewhere,
        // so then the app runs with a store in memory only and no socket. The layout store shows the error.
        var folderReady = true
        do {
            try ConfigFolder.prepare(directory)
        } catch {
            LedgeLog.state.error("Cannot make the config folder: \(Self.code(of: error), privacy: .public)")
            folderReady = false
        }

        // The lock comes before the state service, which loads and later writes the state file.
        // `InstanceStart` holds the rule, and the reason why a start with no usable folder takes no lock.
        let start = InstanceStart.decide(folderReady: folderReady, quitsWhenHomeUnusable: mode.quitsWhenHomeUnusable) {
            do {
                instanceLock = try InstanceLock.acquire(directory: directory)
                return .acquired
            } catch InstanceLock.Failure.held {
                return .held
            } catch {
                LedgeLog.state.error("The app runs with no instance lock: \(String(describing: error), privacy: .public)")
                return .failed
            }
        }
        switch start {
        case .quitUnusableHome:
            // `main.swift` checked the folder already; this catches a change in the short time since then.
            LedgeLog.state.error("The private home is not usable. The app quits.")
            exit(2)
        case .quitSecondInstance:
            LedgeLog.state.info("Another instance holds the instance lock. This instance quits.")
            isSecondInstance = true
            NSApp.terminate(nil)
            return
        case .sharedFiles, .memoryOnly:
            break
        }
        let usesSharedFiles = start.usesSharedFiles

        let stateService = usesSharedFiles ? StateService(directory: directory) : nil
        let store = stateService?.store ?? StateStore()
        feedStore = store
        let systemKeys: any KeystrokePosting = mode.mayAskForPermission ? SystemKeystrokes() : PrivateModeKeystrokes()
        let keys: any KeystrokePosting
        if mode.makesPanel {
            let host = TypingWindowHost()
            host.start()
            WebTyping.shared.host = host
            typingHost = host
            // A keystroke button in typing mode first gives the keyboard back to the front app.
            keys = FocusReturningKeystrokes(inner: systemKeys) { try await host.returnFocusForKeystroke() }
        } else {
            keys = systemKeys
        }
        // Private mode makes no system workspace and no command runner, so no action can open an app, a URL or a process.
        let workspace: any WorkspaceOpening = mode.actsOnSession ? SystemWorkspace() : PrivateModeWorkspace()
        let commands: any CommandRunning = mode.actsOnSession ? SystemCommands() : PrivateModeCommands()
        let notifier: any TimerNotifying = mode.sendsNotifications ? UserNotificationTimerNotifier() : SilentTimerNotifier()
        let timers = TimerService(store: store, notifier: notifier)
        self.timers = timers
        var levels: [LevelControl: any LevelControlling] = [:]
        if !mode.isPrivate {
            // The old value of a level topic shows a wrong level until the service publishes. One task deletes the stale
            // topics, and each level service starts after it, so a late delete never removes a first value.
            levelStart = Task {
                _ = await store.delete(LevelControl.volume.topic)
                _ = await store.delete(LevelControl.edgeBrightness.topic)
            }
        }
        if mode.controlsVolume {
            let volume = VolumeService(store: store, output: CoreAudioOutput())
            self.volume = volume
            levels[.volume] = volume
        }
        if mode.controlsEdgeBrightness {
            let brightness = EdgeBrightnessService(store: store, connector: IOAVConnector(), edge: Self.edgeDisplay)
            self.brightness = brightness
            levels[.edgeBrightness] = brightness
        }
        let runner = ActionRunner(
            workspace: workspace, keys: keys, commands: commands, pages: { model }, timers: timers,
            levels: levels, layoutFileURL: layoutStore.fileURL)
        let claude = ClaudeSessionService(store: store)
        let problemBox = layoutProblems
        let handler = LedgeRequestHandler(
            store: store, runner: runner, reload: { layoutStore.reloadNow() }, claude: claude,
            layoutProblems: { problemBox.problems.withLock { $0 } })

        var socketAvailable = false
        if usesSharedFiles {
            let socketPath = LedgePaths.socketPath(home: directory, shortFolder: LedgePaths.userTemporaryFolder)
            let socketServer = SocketServer(path: socketPath, handler: handler)
            do {
                try socketServer.start()
                self.socketServer = socketServer
                socketAvailable = true
            } catch SocketServer.StartError.alreadyRunning {
                LedgeLog.socket.info("Another instance runs. This instance quits.")
                isSecondInstance = true
                NSApp.terminate(nil)
                return
            } catch {
                LedgeLog.socket.error("The app runs with no socket: \(String(describing: error), privacy: .public)")
            }
        } else {
            LedgeLog.socket.error("The app runs with no socket and no state file: the config folder is not usable")
        }
        self.stateService = stateService
        self.layoutStore = layoutStore

        if usesSharedFiles, mode.fetchesWeather {
            let weather = WeatherService(store: store)
            self.weather = weather
            weatherStart = Task { await weather.start() }
        }
        // The topic is private and in memory only, so the service needs no config folder.
        if mode.readsCalendar {
            calendar = CalendarService(store: store)
        }
        // The timers run in each mode, so the observers do too.
        observeWake()
        observeClockChange()
        observeScreenChange()

        if let stateService { Task { await stateService.start() } }
        var layoutStarted = false
        do {
            // The store calls back on a later turn of the main queue, after the menu bar item exists.
            try layoutStore.start { [weak self] snapshot in
                model.apply(layout: snapshot.layout, error: snapshot.error)
                self?.updateLayoutProblems(layout: snapshot.layout, error: snapshot.error, registry: registry)
                self?.applyWeather(cities: WeatherCities.list(snapshot.layout))
                self?.applyTimers(TimerRoster.entries(snapshot.layout))
                self?.updateWantedFeeds(layout: snapshot.layout)
                self?.startLevelServices(wanted: LevelServices.wanted(snapshot.layout))
                self?.statusItem?.refresh()
            }
            layoutStarted = true
        } catch {
            LedgeLog.layout.error("Cannot start the layout store: \(Self.code(of: error), privacy: .public)")
            let fileError = LayoutFileError.unreadable(error.localizedDescription)
            model.apply(layout: nil, error: fileError)
            updateLayoutProblems(layout: nil, error: fileError, registry: registry)
        }

        let actions = runner.dispatcher(origin: .layout)
        // Nil in private mode: a tap on a session row then brings no terminal of the owner to the front.
        let apps: RunningAppActivator? = mode.actsOnSession ? RunningAppActivator() : nil

        // Private mode makes no panel, display manager or menu bar item, so none of them can show or save a setting.
        if mode.makesPanel, let defaults {
            let liveWebTiles = LiveWebTiles()
            let webTileWindows = WebTileWindows(tiles: liveWebTiles)
            self.webTileWindows = webTileWindows
            let panelGrid = GridView(
                model: model, registry: registry, actions: actions, state: store, apps: apps, liveWebTiles: liveWebTiles)
            let panel = DashboardPanel(content: panelGrid)
            let panelPager = PointerPagerHost(window: panel, model: model)
            panel.pointerFilter = { [panelPager] in panelPager.filter($0) }
            let displayManager = DisplayManager(panel: panel, defaults: defaults)
            // `WebTyping` holds the typing state, so the end goes through it and not to the host directly.
            displayManager.beforeDashboardOff = {
                WebTyping.shared.end(.dashboardOff)
                webTileWindows.closeAll()
            }
            if mode.makesStatusItem {
                let statusItem = StatusItemController(model: model, displayManager: displayManager, defaults: defaults,
                    setSimulatorShown: { [weak self] shown in self?.setSimulatorShown(shown) },
                    isSimulatorShown: { [weak self] in self?.simulator?.isVisible ?? false })
                statusItem.layoutStore = layoutStore
                statusItem.canReload = layoutStarted
                statusItem.socketAvailable = socketAvailable
                statusItem.calendar = self.calendar
                statusItem.webTiles = (liveWebTiles, webTileWindows)
                if let bundleID = Bundle.main.bundleIdentifier {
                    let folders = WebStoreDirectory.webKit(
                        bundleID: bundleID, home: FileManager.default.homeDirectoryForCurrentUser)
                    statusItem.unusedWebData = UnusedWebData(folders: folders, remover: WebKitStoreRemover()) {
                        [model] in (model.layout, model.layoutError != nil)
                    }
                }
                self.statusItem = statusItem
            }
            displayManager.start()
            self.displayManager = displayManager

            if mode.usesTouchDevice {
                let touch = HIDTouchInput()
                let conditions = SessionConditionsMonitor()
                let otherApps = OtherAppSink(
                    windows: SystemWindowList(), fronting: SystemAppFronting(), poster: PrivateEventPoster(),
                    ownPID: ProcessInfo.processInfo.processIdentifier)
                let injector = TouchInjector(
                    service: touch, panel: panel, model: model, conditions: conditions, ticker: DisplayLinkTicker(),
                    otherApps: otherApps)
                injector.touchOtherApps = defaults.bool(forKey: StatusItemController.touchOtherAppsKey)
                injector.onTouchDeviceMissing = { [weak self] missing in
                    self?.statusItem?.touchDeviceMissing = missing
                }
                displayManager.touchInjector = injector
                injector.screenChanged(displayManager.screen)
                conditions.start()
                injector.start()
                statusItem?.touchService = touch
                statusItem?.touchInjector = injector
                touchInjector = injector
                sessionConditions = conditions
            }
        }

        let showSimulator: Bool
        switch mode.simulator {
        case .hidden:
            showSimulator = false
        case .shown:
            showSimulator = true
        case .savedSetting:
            guard let defaults else { return }
            defaults.register(defaults: [StatusItemController.showSimulatorKey: true])
            showSimulator = LaunchMode.showsSimulatorAtStart(
                savedSetting: defaults.bool(forKey: StatusItemController.showSimulatorKey),
                hasPanelTarget: displayManager?.target != nil)
        }
        // The normal mode makes the window also when it is hidden: the menu bar item can show it later.
        guard showSimulator || mode.makesStatusItem else { return }
        let simulatorGrid = GridView(model: model, registry: registry, actions: actions, state: store, apps: apps)
        let simulator = SimulatorWindow(content: simulatorGrid)
        simulator.delegate = self
        let simulatorPager = PointerPagerHost(window: simulator, model: model)
        simulator.pointerFilter = { [simulatorPager] in simulatorPager.filter($0) }
        simulator.center()
        self.simulator = simulator
        if showSimulator {
            setSimulatorShown(true)
        }
        // After the simulator, so that an open simulator with no Edge never looks idle at the start.
        startIdleController(model: model)
    }

    private func startIdleController(model: DashboardModel) {
        guard let displayManager, let sessionConditions, let webTileWindows else { return }
        let idle = IdleController(
            model: model, hasTarget: { [weak displayManager] in displayManager?.screen != nil },
            simulatorShown: { [weak self] in self?.simulator?.isVisible ?? false },
            webWindowOpen: { [weak webTileWindows] in webTileWindows?.hasOpenWindow ?? false })
        idleController = idle
        idle.onChange = { [weak self] activity in self?.activityChanged(activity) }
        idle.onDisplaysRead = { [weak sessionConditions] in sessionConditions?.correctDisplaysAsleep($0) }
        displayManager.onTargetChange = { [weak idle] in idle?.refresh() }
        sessionConditions.onDisplaysAsleep = { [weak idle] in idle?.displaysChanged(asleep: $0) }
        idle.start()
    }

    private func activityChanged(_ activity: DashboardActivity) {
        updateFeeds()
        setWeatherRuns(activity == .active)
    }

    private func updateWantedFeeds(layout: ValidatedLayout?) {
        wantsGitHub = layout?.widgets(ofType: GitHubWidget.type).contains { $0.problem == nil } ?? false
        wantsAttention = layout?.widgets(ofType: AttentionWidget.type).contains { $0.problem == nil } ?? false
        // With no new layout the old one stays on the screen, also its calendar tile.
        if let layout { wantsCalendar = CalendarToday.isWanted(by: layout) }
        updateFeeds()
    }

    /// Runs each feed only while the layout wants it and somebody can see the dashboard.
    private func updateFeeds() {
        guard !isTerminating, let store = feedStore else { return }
        let active = model?.activity == .active
        if !mode.isPrivate {
            if active, wantsGitHub {
                if github == nil { github = Task { await GitHubService.monitor(store: store) } }
            } else {
                github?.cancel()
                github = nil
            }
            if active, wantsAttention {
                if attention == nil { attention = Task { await AttentionReader.monitor(store: store) } }
            } else {
                attention?.cancel()
                attention = nil
            }
        }
        // The start asks for access only here, so the prompt shows only for a layout with a calendar tile.
        if !active {
            calendar?.stop()
        } else if wantsCalendar {
            calendar?.start()
        }
    }

    /// On the chain of the layout changes, so the last change of the activity wins.
    private func setWeatherRuns(_ runs: Bool) {
        guard let weather else { return }
        let previous = weatherApply
        let firstStart = weatherStart
        weatherApply = Task { [weak self] in
            await firstStart?.value
            await previous?.value
            // The quit stops the service without this chain, so a late start must not run it again.
            guard self?.isTerminating == false else { return }
            if runs { await weather.start() } else { await weather.stop() }
        }
    }

    private func applyWeather(cities: [WeatherCity]?) {
        guard let weather else { return }
        let previous = weatherApply
        weatherApply = Task {
            await previous?.value
            await weather.apply(cities: cities)
        }
    }

    private func startLevelServices(wanted: Set<LevelControl>) {
        if wanted.contains(.volume), !volumeStarted, let volume, let previous = levelStart {
            volumeStarted = true
            levelStart = Task {
                await previous.value
                await volume.start()
            }
        }
        if wanted.contains(.edgeBrightness), !brightnessStarted, let brightness, let previous = levelStart {
            brightnessStarted = true
            levelStart = Task {
                await previous.value
                await brightness.start()
            }
        }
    }

    /// The display ID, the vendor and the model number of the screen of the Edge. Nil when no Edge screen is connected.
    @MainActor private static func edgeDisplay() -> EdgeDisplay? {
        guard let screen = NSScreen.screens.first(where: { $0.localizedName.contains(TouchInjector.edgeName) }),
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        let display = CGDirectDisplayID(number.uint32Value)
        return EdgeDisplay(
            displayID: display,
            ids: DisplayIDs(vendor: CGDisplayVendorNumber(display), product: CGDisplayModelNumber(display)))
    }

    /// The touch gesture ends, so no momentum or drag goes to a view of the old page.
    /// The Edge buttons can change the brightness, so a page with a brightness slider reads it again when it shows.
    private func pageChanged(_ index: Int) {
        touchInjector?.pageChanged()
        guard brightnessStarted, let brightness,
              LevelServices.sliders(onPage: index, of: model?.layout).contains(.edgeBrightness)
        else { return }
        Task { await brightness.refresh() }
    }

    /// A change of the screens can move the Edge to a different display service.
    /// The notification also comes for each different display, so the service decides if it connects again.
    private func observeScreenChange() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.brightnessStarted, let brightness = self.brightness else { return }
                Task { await brightness.displayChanged() }
            }
        }
    }

    private func applyTimers(_ entries: [String: TimerEntry]?) {
        guard let timers else { return }
        let previous = timerApply
        timerApply = Task {
            await previous?.value
            await timers.apply(timers: entries)
        }
    }

    /// The one observer of the system wake. A service that needs a refresh after a wake joins `systemDidWake`.
    private func observeWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        }
    }

    /// A clock change can move a timer end into the past, so the timers check at once and set their alarm again.
    private func observeClockChange() {
        clockObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let timers = self?.timers else { return }
                Task { await timers.check() }
            }
        }
    }

    private func systemDidWake() {
        if let weather { Task { await weather.didWake() } }
        if let calendar { Task { await calendar.didWake() } }
        // A timer can end during the sleep, and the clock can change.
        if let timers { Task { await timers.check() } }
        // The Edge can lose its brightness setting or its DDC service during the sleep.
        if brightnessStarted, let brightness { Task { await brightness.didWake() } }
    }

    /// Keeps the list for the socket, and logs the count. The widget ids go to the debug log only.
    private func updateLayoutProblems(layout: ValidatedLayout?, error: LayoutFileError?, registry: WidgetRegistry) {
        let problems = LayoutProblem.list(layout: layout, error: error) { registry.problem(for: $0) }
        layoutProblems.problems.withLock { $0 = problems }
        guard !problems.isEmpty else { return }
        LedgeLog.layout.info("The layout has \(problems.count, privacy: .public) problems.")
        for problem in problems {
            LedgeLog.layout.debug("Layout problem: \(problem.line, privacy: .private)")
        }
    }

    /// Keep the instance lock until all services stop and the state file is complete.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isSecondInstance, let stateService else {
            releaseInstanceLock()
            return .terminateNow
        }
        // The first request already waits for its reply, and that reply ends the app.
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        idleController?.stop()

        // `stop` blocks until the connections close, so it runs here and not in a task.
        socketServer?.stop()
        socketServer = nil
        let volume = self.volume
        let levelStartTask = levelStart
        self.volume = nil
        levelStart = nil
        let weather = self.weather
        let weatherStartTask = weatherStart
        self.weather = nil
        weatherStart = nil
        weatherApply = nil
        timerApply = nil
        github?.cancel()
        attention?.cancel()
        calendar?.stop()
        calendar = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }
        clockObserver = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        brightness = nil
        Task {
            await levelStartTask?.value
            await volume?.stop()
            await weatherStartTask?.value
            await weather?.stop()
            await stateService.stop()
            replyToTerminate()
        }
        // A save that hangs must not keep the app from quitting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.replyToTerminate() }
        }
        return .terminateLater
    }

    // A second `open` of the running app ends here. Without a target display, the simulator is the only surface.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let defaults, let displayManager, displayManager.target == nil {
            defaults.set(true, forKey: StatusItemController.showSimulatorKey)
            setSimulatorShown(true)
        }
        return true
    }

    // Only the close button sends this, never `close()` or the app quit, so a quit keeps the setting.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === simulator {
            defaults?.set(false, forKey: StatusItemController.showSimulatorKey)
            // The window is still visible here, so the idle check waits for the next turn.
            Task { [weak self] in self?.idleController?.refresh() }
        }
        return true
    }

    private func replyToTerminate() {
        guard !hasRepliedToTerminate else { return }
        hasRepliedToTerminate = true
        releaseInstanceLock()
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    private func releaseInstanceLock() {
        instanceLock?.release()
        instanceLock = nil
    }

    /// `make stop` and Ctrl-C send a signal. The normal quit path then saves the state and removes the socket file.
    private func installSignalHandlers() {
        for number in [SIGTERM, SIGINT] {
            // The default action ends the process at once, before the source can run.
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                // `terminate` waits in a nested run loop for the reply. Called from this handler, it would
                // hold the main queue, and the reply, which comes through the main queue, would never run.
                // The common modes include the menu tracking mode, so an open menu does not delay the quit.
                let mainLoop = CFRunLoopGetMain()
                CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.commonModes.rawValue) {
                    MainActor.assumeIsolated {
                        guard self?.isTerminating == false else { return }
                        NSApp.terminate(nil)
                    }
                }
                CFRunLoopWakeUp(mainLoop)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func setSimulatorShown(_ shown: Bool) {
        guard let simulator else { return }
        if shown {
            // The panel never activates the app, and an accessory app is rarely active,
            // so a plain order front puts it behind the windows of the active app.
            simulator.orderFrontRegardless()
        } else {
            simulator.close()
        }
        idleController?.refresh()
    }

    private static func code(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}
