import CoreGraphics
import Foundation
import LedgeCore
import LedgeServices
import LedgeWidgets

/// Gives the state of the displays to `IdleMonitor`, and puts its result in the model.
@MainActor final class IdleController {
    /// Called when the activity changes, after the model has the new value.
    var onChange: ((DashboardActivity) -> Void)?

    /// Called after each direct read, with the corrected state.
    var onDisplaysRead: ((Bool) -> Void)?

    private let model: DashboardModel
    private let hasTarget: () -> Bool
    private let simulatorShown: () -> Bool
    private let webWindowOpen: () -> Bool
    private var monitor = IdleMonitor()
    private var poll: Task<Void, Never>?
    private var started = false

    init(
        model: DashboardModel, hasTarget: @escaping () -> Bool, simulatorShown: @escaping () -> Bool,
        webWindowOpen: @escaping () -> Bool
    ) {
        self.model = model
        self.hasTarget = hasTarget
        self.simulatorShown = simulatorShown
        self.webWindowOpen = webWindowOpen
    }

    func start() {
        started = true
        readDisplays()
        restartPoll()
    }

    func stop() {
        started = false
        poll?.cancel()
        poll = nil
    }

    func displaysChanged(asleep: Bool) {
        monitor.displaysChanged(asleep: asleep)
        refresh()
        // Just after a notification, a display can still read as its old state, so the next read waits the full time.
        if started { restartPoll() }
    }

    func refresh() {
        guard started else { return }
        let activity = monitor.update(
            hasTarget: hasTarget(), simulatorShown: simulatorShown(), webWindowOpen: webWindowOpen(),
            now: ProcessInfo.processInfo.systemUptime)
        guard model.activity != activity else { return }
        model.activity = activity
        LedgeLog.idle.info("activity=\(String(describing: activity), privacy: .public)")
        onChange?(activity)
    }

    private func readDisplays() {
        monitor.displaysRead(asleep: Self.displaysAsleep())
        onDisplaysRead?(monitor.displaysAsleep)
        refresh()
    }

    /// The poll makes the unload happen, and it corrects the state when a sleep or wake notification did not come.
    /// It also runs while active: a missed sleep would else keep the full CPU use for hours.
    private func restartPoll() {
        poll?.cancel()
        poll = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: IdleMonitor.pollInterval) } catch { return }
                guard let self else { return }
                self.readDisplays()
            }
        }
    }

    /// True when all online displays sleep. Nil when the system gives no display.
    private static func displaysAsleep() -> Bool? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success, count > 0 else { return nil }
        return displays.prefix(Int(count)).allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }
}
