/// What one instance does at start with the files that a second instance of the same config folder also uses:
/// `instance.lock`, `state.json`, the socket and the weather topics.
public enum InstanceStart: Sendable, Equatable {
    /// The result of one try to take the instance lock.
    public enum Lock: Sendable, Equatable { case acquired, held, failed }

    /// A private home that is not usable stops the app.
    case quitUnusableHome
    /// Another instance holds the lock of the folder.
    case quitSecondInstance
    /// `locked` is false after a system error of the lock. The socket probe is then the only check.
    case sharedFiles(locked: Bool)
    /// The config folder is not usable: no lock, no state file, no socket and no weather service.
    case memoryOnly

    public var usesSharedFiles: Bool {
        if case .sharedFiles = self { true } else { false }
    }

    /// `takeLock` runs only for a usable folder. A start with `memoryOnly` has no one-instance check, and needs none:
    /// it reads and writes no file of the config folder, so two such instances cannot damage data.
    /// A lock file in a folder that is a symlink could also go to another place.
    public static func decide(folderReady: Bool, quitsWhenHomeUnusable: Bool, takeLock: () -> Lock) -> InstanceStart {
        guard folderReady else { return quitsWhenHomeUnusable ? .quitUnusableHome : .memoryOnly }
        switch takeLock() {
        case .acquired: return .sharedFiles(locked: true)
        case .held: return .quitSecondInstance
        case .failed: return .sharedFiles(locked: false)
        }
    }
}
