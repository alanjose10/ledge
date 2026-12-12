import Foundation
import LedgeCore

public struct LayoutSnapshot: Sendable {
    /// The last good layout. It is nil only before the first good load.
    public var layout: ValidatedLayout?
    /// The error of the most recent load, if it failed.
    public var error: LayoutFileError?

    public init(layout: ValidatedLayout?, error: LayoutFileError?) {
        self.layout = layout
        self.error = error
    }
}

/// Loads `layout.json` and loads it again after each change to it.
public final class LayoutStore: @unchecked Sendable {
    public static var defaultDirectory: URL { LedgePaths.configDirectory }

    public let fileURL: URL
    private let directory: URL
    private let debounce: DispatchTimeInterval
    private let sizeRule: @Sendable (String) -> SizeRule?
    private let queue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.layout-store")

    // All mutable state below is read and written only on `queue`.
    private var onChange: (@MainActor @Sendable (LayoutSnapshot) -> Void)?
    private var folderSource: (any DispatchSourceFileSystemObject)?
    private var fileSource: (any DispatchSourceFileSystemObject)?
    private var timer: (any DispatchSourceTimer)?
    private var lastGood: ValidatedLayout?
    /// The file as the last load saw it. Nil before the first load.
    private var loadedStamp: FileStamp?

    /// The folder also holds `state.json` and `ledge.sock`, and their changes wake the folder watch.
    /// A stamp that did not change means that the load can be skipped.
    /// The times are in nanoseconds. The change time also catches a chmod, which leaves the other fields.
    private enum FileStamp: Equatable {
        case absent
        case present(inode: UInt64, size: Int64, modified: Int, changed: Int)
    }

    public init(directory: URL, debounce: Duration = .milliseconds(200),
                sizeRule: @escaping @Sendable (String) -> SizeRule?) {
        self.directory = directory
        self.fileURL = directory.appending(path: "layout.json", directoryHint: .notDirectory)
        let (seconds, attoseconds) = debounce.components
        self.debounce = .nanoseconds(Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000))
        self.sizeRule = sizeRule
    }

    /// Makes the folder or sets its mode to 0700, writes the default file if no file exists, loads, then watches.
    /// Calls `onChange` on the main actor after the first load and after each later load.
    public func start(onChange: @escaping @MainActor @Sendable (LayoutSnapshot) -> Void) throws {
        try queue.sync {
            guard self.onChange == nil else { return }
            try ConfigFolder.prepare(directory)
            writeDefaultIfAbsent()
            self.onChange = onChange

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.loadIfChanged() }
            timer.schedule(deadline: .distantFuture)
            timer.resume()
            self.timer = timer

            watchFolder()
            watchFile()
            load()
        }
    }

    public func reloadNow() {
        queue.async { [weak self] in self?.load() }
    }

    public func stop() {
        queue.sync {
            folderSource?.cancel()
            fileSource?.cancel()
            timer?.cancel()
            folderSource = nil
            fileSource = nil
            timer = nil
            onChange = nil
        }
    }

    // MARK: - Folder and file

    private func writeDefaultIfAbsent() {
        let path = fileURL.path(percentEncoded: false)
        guard !FileManager.default.fileExists(atPath: path) else { return }
        do {
            try Data(DefaultLayout.json.utf8).write(to: fileURL, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            LedgeLog.layout.info("Wrote the default layout file.")
        } catch {
            LedgeLog.layout.error("Cannot write the default layout file: \(Self.code(of: error), privacy: .public)")
        }
    }

    // MARK: - Watching

    /// An atomic save is a create and a rename in the folder, so only the folder sees it.
    private func watchFolder() {
        let descriptor = open(directory.path(percentEncoded: false), O_EVTONLY)
        guard descriptor >= 0 else {
            LedgeLog.layout.error("Cannot watch the layout folder: errno \(errno, privacy: .public)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: queue)
        source.setEventHandler { [weak self] in
            // An atomic save replaces the inode, so the file watch must follow the new file.
            self?.watchFile()
            self?.scheduleLoad()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        folderSource = source
    }

    /// A save in place changes the file but not the folder, so only a watch on the file sees it.
    private func watchFile() {
        fileSource?.cancel()
        fileSource = nil
        // No file is a normal state after a delete. The folder watch sees the file when it comes back.
        let descriptor = open(fileURL.path(percentEncoded: false), O_EVTONLY)
        guard descriptor >= 0 else { return }
        // A save in place that truncates the file to 0 bytes gives only `.attrib`, with no `.write`.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .attrib, .delete, .rename], queue: queue)
        source.setEventHandler { [weak self] in self?.scheduleLoad() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        fileSource = source
    }

    /// Each event moves the deadline, so a burst of events gives one load.
    private func scheduleLoad() {
        timer?.schedule(deadline: .now() + debounce)
    }

    // MARK: - Loading

    private func loadIfChanged() {
        guard currentStamp() != loadedStamp else { return }
        load()
    }

    /// The stamp is read before the file, so a change during the read gives a new stamp and one more load.
    private func load() {
        guard let onChange else { return }
        loadedStamp = currentStamp()
        let snapshot: LayoutSnapshot
        switch read() {
        case .success(let layout):
            lastGood = layout
            snapshot = LayoutSnapshot(layout: layout, error: nil)
            LedgeLog.layout.info("Loaded the layout: \(layout.pages.count, privacy: .public) pages.")
        case .failure(let error):
            snapshot = LayoutSnapshot(layout: lastGood, error: error)
            LedgeLog.layout.error("Cannot load the layout: \(Self.cause(of: error), privacy: .public)")
            LedgeLog.layout.debug("Cannot load the layout: \(error.message, privacy: .private)")
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { onChange(snapshot) }
        }
    }

    private func currentStamp() -> FileStamp {
        var info = stat()
        guard stat(fileURL.path(percentEncoded: false), &info) == 0 else { return .absent }
        func nanoseconds(_ time: timespec) -> Int { time.tv_sec * 1_000_000_000 + time.tv_nsec }
        return .present(inode: info.st_ino, size: info.st_size,
                        modified: nanoseconds(info.st_mtimespec), changed: nanoseconds(info.st_ctimespec))
    }

    private func read() -> Result<ValidatedLayout, LayoutFileError> {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
        return LayoutLoader.load(data, sizeRule: sizeRule)
    }

    /// Names the cause without text from the file. Decoder messages can quote the file.
    private static func cause(of error: LayoutFileError) -> String {
        switch error {
        case .unreadable: "the file is unreadable"
        case .unparseable: "the file is not valid"
        case .unsupportedVersion(let version): "the version \(version) is not supported"
        case .invalidGrid: "the grid is not valid"
        case .noPages: "the layout has no pages"
        case .duplicateID(let id): "the widget id \(id) is used more than once"
        }
    }

    private static func code(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}
