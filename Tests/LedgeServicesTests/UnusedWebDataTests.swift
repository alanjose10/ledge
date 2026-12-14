import Foundation
import Testing
import LedgeCore
@testable import LedgeServices

/// The store folder on disk, with a size for each folder.
@MainActor private final class FakeFolders: WebStoreFolders {
    var names: [String] = []
    var sizes: [String: UInt64] = [:]
    private(set) var sized: [String] = []

    func folderNames() -> [String] { names }

    func byteSize(ofFolder name: String) -> UInt64 {
        sized.append(name)
        return sizes[name] ?? 0
    }
}

private struct RemoveFailed: Error {}

/// WebKit. A store in `inUse` fails, as WebKit fails for a store that a web view uses.
@MainActor private final class FakeRemover: WebStoreRemoving {
    var inUse: Set<UUID> = []
    private(set) var calls: [UUID] = []
    /// When true, each removal waits until `release()`.
    var holds = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var isWaiting: Bool { !waiting.isEmpty }

    func removeStore(_ id: UUID) async throws {
        calls.append(id)
        if holds { await withCheckedContinuation { waiting.append($0) } }
        if inUse.contains(id) { throw RemoveFailed() }
    }

    func release() {
        holds = false
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume() }
    }
}

@MainActor @Suite struct UnusedWebDataTests {
    private let folders = FakeFolders()
    private let remover = FakeRemover()

    private func id(_ widgetID: String) -> UUID { WebStores.storeUUID(widgetID: widgetID) }
    private func name(_ widgetID: String) -> String { id(widgetID).uuidString }

    private static func layout(keepData ids: [String]) -> ValidatedLayout {
        let widgets = ids.map {
            PlacedWidget(
                spec: WidgetSpec(
                    id: $0, type: "core.web", frame: GridFrame(x: 0, y: 0, w: 4, h: 2),
                    config: .object(["url": .string("https://a.b"), "keepData": .bool(true)])),
                problem: nil)
        }
        return ValidatedLayout(grid: GridSize(columns: 16, rows: 4), pages: [ValidatedPage(name: "a", widgets: widgets)])
    }

    /// The service reads the layout through a box, so that a test can change the layout after the scan.
    @MainActor private final class LayoutBox {
        var layout: ValidatedLayout?
        var hasError = false
        init(_ layout: ValidatedLayout?) { self.layout = layout }
    }

    private func service(_ box: LayoutBox) -> UnusedWebData {
        UnusedWebData(folders: folders, remover: remover) { (box.layout, box.hasError) }
    }

    // The scan counts the unused stores and adds their sizes; it sizes no store in use.
    @Test func scanCountsAndSizesOnlyUnused() {
        folders.names = [name("music"), name("old"), name("older"), "Default"]
        folders.sizes = [name("music"): 9_000_000, name("old"): 2_000_000, name("older"): 1_600_000]
        let scan = service(LayoutBox(Self.layout(keepData: ["music"]))).scan()
        #expect(scan.summary == .stores(count: 2, bytes: 3_600_000))
        #expect(scan.summary.infoLine == "2 old tile stores, 4 MB")
        #expect(Set(scan.stores.map(\.id)) == [id("old"), id("older")])
        #expect(Set(folders.sized) == [name("old"), name("older")])
    }

    // With no store folder, the scan finds no unused web data.
    @Test func scanWithNoFolders() {
        let scan = service(LayoutBox(Self.layout(keepData: ["music"]))).scan()
        #expect(scan.summary.infoLine == "No unused web data")
        #expect(scan.stores.isEmpty)
    }

    // With a layout file error or no layout, the scan asks to fix the layout and sizes nothing.
    @Test func scanWithLayoutProblem() {
        folders.names = [name("old")]
        let broken = LayoutBox(Self.layout(keepData: []))
        broken.hasError = true
        #expect(service(broken).scan() == UnusedWebData.Scan(summary: .fixLayoutFirst, stores: []))
        #expect(service(LayoutBox(nil)).scan().summary == .fixLayoutFirst)
        #expect(folders.sized.isEmpty)
    }

    // The removal removes each shown store and gives the counts.
    @Test func removesShownStores() async {
        folders.names = [name("old"), name("older")]
        let unused = service(LayoutBox(Self.layout(keepData: [])))
        let result = await unused.remove(shown: unused.scan().stores)
        #expect(result == UnusedWebData.Removal(removed: 2, failed: 0, skipped: 0))
        #expect(Set(remover.calls) == [id("old"), id("older")])
    }

    // A tile that the layout gets between the menu open and the click keeps its store.
    @Test func layoutChangeBeforeClickKeepsStore() async {
        folders.names = [name("old"), name("back")]
        let box = LayoutBox(Self.layout(keepData: []))
        let unused = service(box)
        let shown = unused.scan().stores
        box.layout = Self.layout(keepData: ["back"])
        let result = await unused.remove(shown: shown)
        #expect(remover.calls == [id("old")])
        #expect(result == UnusedWebData.Removal(removed: 1, failed: 0, skipped: 1))
    }

    // A layout file error between the menu open and the click stops the removal.
    @Test func layoutErrorBeforeClickRemovesNothing() async {
        folders.names = [name("old")]
        let box = LayoutBox(Self.layout(keepData: []))
        let unused = service(box)
        let shown = unused.scan().stores
        box.hasError = true
        let result = await unused.remove(shown: shown)
        #expect(remover.calls.isEmpty)
        #expect(result == UnusedWebData.Removal(removed: 0, failed: 0, skipped: 1))
    }

    // A store that was not on the information line stays, also when it is unused at the click.
    @Test func storeNotShownStays() async {
        folders.names = [name("old")]
        let box = LayoutBox(Self.layout(keepData: ["new"]))
        let unused = service(box)
        let shown = unused.scan().stores
        folders.names.append(name("new"))
        box.layout = Self.layout(keepData: [])
        _ = await unused.remove(shown: shown)
        #expect(remover.calls == [id("old")])
    }

    // A store that is gone from the disk at the click is skipped.
    @Test func goneStoreIsSkipped() async {
        folders.names = [name("old"), name("older")]
        let unused = service(LayoutBox(Self.layout(keepData: [])))
        let shown = unused.scan().stores
        folders.names = [name("older")]
        let result = await unused.remove(shown: shown)
        #expect(remover.calls == [id("older")])
        #expect(result == UnusedWebData.Removal(removed: 1, failed: 0, skipped: 1))
    }

    // A store that WebKit cannot remove stays, and the removal goes on with the next store.
    @Test func failedStoreIsCountedAndSkipped() async {
        folders.names = [name("a"), name("b"), name("c")]
        remover.inUse = [id("b")]
        let unused = service(LayoutBox(Self.layout(keepData: [])))
        let result = await unused.remove(shown: unused.scan().stores)
        #expect(result == UnusedWebData.Removal(removed: 2, failed: 1, skipped: 0))
        #expect(Set(remover.calls) == [id("a"), id("b"), id("c")])
    }

    // A second click during a removal removes nothing more, and the flag shows the removal.
    @Test func secondClickDuringRemovalDoesNothing() async throws {
        folders.names = [name("old")]
        remover.holds = true
        let unused = service(LayoutBox(Self.layout(keepData: [])))
        let shown = unused.scan().stores
        let first = Task { await unused.remove(shown: shown) }
        let started = await waitUntil { remover.isWaiting }
        try #require(started, "The first removal did not start in 2 s.")
        #expect(unused.isRemoving)
        #expect(await unused.remove(shown: shown) == UnusedWebData.Removal(removed: 0, failed: 0, skipped: 0))
        remover.release()
        #expect(await first.value == UnusedWebData.Removal(removed: 1, failed: 0, skipped: 0))
        #expect(!unused.isRemoving)
        #expect(remover.calls == [id("old")])
    }
}

@MainActor @Suite struct WebStoreDirectoryTests {
    private func makeTemp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "ledge-webstore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    // The WebKit store folder of a bundle id is in Library/WebKit of the home folder.
    @Test func webKitPath() {
        let directory = WebStoreDirectory.webKit(bundleID: "io.example.App", home: URL(filePath: "/Users/x"))
        #expect(directory.url.path(percentEncoded: false) == "/Users/x/Library/WebKit/io.example.App/WebsiteDataStore/")
    }

    // A missing store folder gives no names.
    @Test func missingFolderGivesNoNames() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(WebStoreDirectory(url: root.appending(path: "absent")).folderNames().isEmpty)
    }

    // Only folders are names; a file and a link to a folder are not.
    @Test func onlyFoldersAreNames() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "A"), withIntermediateDirectories: true)
        try write(1, to: root.appending(path: "file"))
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: root.appending(path: "A"))
        #expect(WebStoreDirectory(url: root).folderNames() == ["A"])
    }

    // The size adds the files at all depths, and a link to a file outside does not count.
    @Test func sizeAddsNestedFiles() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(1000, to: root.appending(path: "S/a"))
        try write(2500, to: root.appending(path: "S/deep/er/b"))
        try write(9999, to: root.appending(path: "outside"))
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "S/link"), withDestinationURL: root.appending(path: "outside"))
        #expect(WebStoreDirectory(url: root).byteSize(ofFolder: "S") == 3500)
        #expect(WebStoreDirectory(url: root).byteSize(ofFolder: "absent") == 0)
    }

    // The size stops after the entry limit, so a store with very many files cannot hold the menu.
    @Test func sizeStopsAtEntryLimit() throws {
        let root = try makeTemp()
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<5 { try write(100, to: root.appending(path: "S/f\(index)")) }
        #expect(WebStoreDirectory(url: root, entryLimit: 3).byteSize(ofFolder: "S") == 300)
    }
}
