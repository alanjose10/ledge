import Foundation
import LedgeCore

/// The folder where WebKit keeps the stores of the app, one folder for each store.
@MainActor public protocol WebStoreFolders {
    /// The names of the folders in the store folder. A missing or unreadable store folder gives no names.
    func folderNames() -> [String]
    /// The bytes of the files in one store folder, at all depths.
    func byteSize(ofFolder name: String) -> UInt64
}

/// WebKit, which removes a store. It fails for a store that a web view uses.
@MainActor public protocol WebStoreRemoving {
    func removeStore(_ id: UUID) async throws
}

public struct WebStoreDirectory: WebStoreFolders {
    public let url: URL
    /// The most entries that one size reads, so that a store with very many files cannot hold the menu.
    let entryLimit: Int

    public init(url: URL, entryLimit: Int = 100_000) {
        self.url = url
        self.entryLimit = entryLimit
    }

    public static func webKit(bundleID: String, home: URL) -> WebStoreDirectory {
        WebStoreDirectory(
            url: home.appending(path: "Library/WebKit", directoryHint: .isDirectory)
                .appending(path: bundleID, directoryHint: .isDirectory)
                .appending(path: "WebsiteDataStore", directoryHint: .isDirectory))
    }

    public func folderNames() -> [String] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        else { return [] }
        // A link is not a folder here, so the scan never follows a link to another place.
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
    }

    public func byteSize(ofFolder name: String) -> UInt64 {
        let folder = url.appending(path: name, directoryHint: .isDirectory)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let entries = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true })
        else { return 0 }
        var total: UInt64 = 0
        var count = 0
        while let entry = entries.nextObject() as? URL, count < entryLimit {
            count += 1
            guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                let size = values.fileSize, size > 0
            else { continue }
            let (sum, overflow) = total.addingReportingOverflow(UInt64(size))
            total = overflow ? .max : sum
        }
        return total
    }
}

/// The "Unused Web Data" menu: the scan when the menu opens, and the removal after a click.
@MainActor public final class UnusedWebData {
    public struct Scan: Sendable, Equatable {
        public var summary: UnusedWebDataSummary
        public var stores: [UnusedWebStore]

        public init(summary: UnusedWebDataSummary, stores: [UnusedWebStore]) {
            self.summary = summary
            self.stores = stores
        }
    }

    public struct Removal: Sendable, Equatable {
        public var removed: Int
        public var failed: Int
        /// The shown stores that the removal did not try: now in use, gone from the disk, or a layout error.
        public var skipped: Int

        public init(removed: Int, failed: Int, skipped: Int) {
            self.removed = removed
            self.failed = failed
            self.skipped = skipped
        }
    }

    public typealias LayoutState = @MainActor () -> (layout: ValidatedLayout?, hasError: Bool)

    /// True while a removal runs. The menu then disables the remove item.
    public private(set) var isRemoving = false

    private let folders: any WebStoreFolders
    private let remover: any WebStoreRemoving
    private let layout: LayoutState

    public init(folders: any WebStoreFolders, remover: any WebStoreRemoving, layout: @escaping LayoutState) {
        self.folders = folders
        self.remover = remover
        self.layout = layout
    }

    /// Reads the folders and the layout now. Only the unused stores get a size.
    public func scan() -> Scan {
        switch unusedNow() {
        case .fixLayoutFirst:
            return Scan(summary: .fixLayoutFirst, stores: [])
        case .found(let stores):
            let bytes = stores.reduce(UInt64(0)) { total, store in
                let (sum, overflow) = total.addingReportingOverflow(folders.byteSize(ofFolder: store.folderName))
                return overflow ? .max : sum
            }
            return Scan(summary: .stores(count: stores.count, bytes: bytes), stores: stores)
        }
    }

    /// Removes the shown stores that are still unused. The layout and the folders are read again first,
    /// so a tile that the layout got after the scan keeps its store.
    public func remove(shown: [UnusedWebStore]) async -> Removal {
        guard !isRemoving else { return Removal(removed: 0, failed: 0, skipped: 0) }
        isRemoving = true
        defer { isRemoving = false }

        let stillUnused: Set<UUID> =
            switch unusedNow() {
            case .fixLayoutFirst: []
            case .found(let stores): Set(stores.map(\.id))
            }
        let shownIDs = Set(shown.map(\.id))
        let targets = shownIDs.intersection(stillUnused).sorted { $0.uuidString < $1.uuidString }
        var result = Removal(removed: 0, failed: 0, skipped: shownIDs.count - targets.count)
        for id in targets {
            do {
                try await remover.removeStore(id)
                result.removed += 1
            } catch {
                result.failed += 1
            }
        }
        LedgeLog.layout.info(
            """
            Unused web data: \(result.removed, privacy: .public) stores removed, \(result.failed, privacy: .public) \
            failed, \(result.skipped, privacy: .public) skipped.
            """)
        return result
    }

    private func unusedNow() -> UnusedWebStores {
        let state = layout()
        return WebStores.unused(folderNames: folders.folderNames(), layout: state.layout, layoutHasError: state.hasError)
    }
}
