import Foundation
import Testing
@testable import LedgeCore

@Suite struct WebStoresTests {
    /// The store UUID of the id "music". Existing installs keep their data in the folder with this name.
    private let music = "5F8E0510-3A55-5616-B087-5B4DD8346F16"

    private func tile(
        _ id: String, _ json: String = #"{"url":"https://a.b","keepData":true}"#, type: String = "core.web",
        problem: WidgetProblem? = nil
    ) throws -> PlacedWidget {
        PlacedWidget(
            spec: WidgetSpec(
                id: id, type: type, frame: GridFrame(x: 0, y: 0, w: 4, h: 2),
                config: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))),
            problem: problem)
    }

    private func layout(_ pages: [PlacedWidget]...) -> ValidatedLayout {
        ValidatedLayout(
            grid: GridSize(columns: 16, rows: 4),
            pages: pages.enumerated().map { ValidatedPage(name: "p\($0.offset)", widgets: $0.element) })
    }

    private func name(_ id: String) -> String { WebStores.storeUUID(widgetID: id).uuidString }

    private func unusedNames(_ folders: [String], _ layout: ValidatedLayout?, error: Bool = false) -> [String]? {
        switch WebStores.unused(folderNames: folders, layout: layout, layoutHasError: error) {
        case .fixLayoutFirst: nil
        case .found(let stores): stores.map(\.folderName)
        }
    }

    // The name-based UUID matches the version 5 example of RFC 4122 for the DNS namespace.
    @Test func nameBasedUUIDMatchesRFCVector() {
        let dns = UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8")!
        #expect(WebStores.nameBasedUUID(namespace: dns, name: "www.example.com")
            == UUID(uuidString: "2ed6657d-e927-568b-95e1-2665a8aea6a2"))
    }

    // The id "music" gives the store UUID that existing installs already use on disk.
    @Test func storeUUIDKeepsKnownValue() {
        #expect(WebStores.storeUUID(widgetID: "music").uuidString == music)
    }

    // The same widget id gives the same store UUID; different ids give different ones.
    @Test func storeUUIDIsStablePerID() {
        #expect(WebStores.storeUUID(widgetID: "music") == WebStores.storeUUID(widgetID: "music"))
        #expect(WebStores.storeUUID(widgetID: "music") != WebStores.storeUUID(widgetID: "Music"))
        #expect(WebStores.storeUUID(widgetID: "music") != WebStores.storeUUID(widgetID: "status-page"))
        #expect(WebStores.storeUUID(widgetID: "") != WebStores.storeUUID(widgetID: "music"))
    }

    // A store UUID has version 5 and the RFC 4122 variant, also for an empty or long id.
    @Test func storeUUIDIsVersion5() {
        for id in ["music", "", String(repeating: "é", count: 500)] {
            let bytes = WebStores.storeUUID(widgetID: id).uuid
            #expect(bytes.6 >> 4 == 5, "\(id)")
            #expect(bytes.8 >> 6 == 0b10, "\(id)")
        }
    }

    // The store of a keepData tile is in use; the stores of a removed tile and of a renamed tile are unused.
    @Test func storeOfKeepDataTileIsUsed() throws {
        let folders = [music, name("old-news"), name("before-rename")]
        let result = unusedNames(folders, layout([try tile("music"), try tile("after-rename")]))
        #expect(result == [name("before-rename"), name("old-news")].sorted())
    }

    // A keepData tile on any page protects its store, not only a tile on the first page.
    @Test func allPagesCount() throws {
        let folders = [name("first"), name("third")]
        #expect(unusedNames(folders, layout([try tile("first")], [], [try tile("third")])) == [])
    }

    // A tile with a size, overlap or config problem still protects its store.
    @Test(arguments: [
        WidgetProblem.unsupportedSize, .outOfBounds, .overlaps("x"), .badConfig("zoom must be from 0.25 to 4"),
    ])
    func tileWithProblemCounts(problem: WidgetProblem) throws {
        #expect(unusedNames([name("w")], layout([try tile("w", problem: problem)])) == [])
    }

    // Only keepData set to the JSON value true protects a store; false, absent and wrong types do not.
    @Test(arguments: [
        #"{"url":"https://a.b","keepData":false}"#, #"{"url":"https://a.b"}"#,
        #"{"url":"https://a.b","keepData":"true"}"#, #"{"url":"https://a.b","keepData":1}"#, "[true]", "null",
    ])
    func onlyKeepDataTrueProtects(json: String) throws {
        #expect(unusedNames([name("w")], layout([try tile("w", json)])) == [name("w")])
    }

    // A widget of another type with keepData true does not protect a store.
    @Test func otherTypeDoesNotProtect() throws {
        #expect(unusedNames([name("w")], layout([try tile("w", type: "core.button")])) == [name("w")])
    }

    // A folder name that is not a UUID is never in the result.
    @Test func nonUUIDNamesAreNeverUnused() throws {
        let folders = [
            "Default", ".DS_Store", "", String(music.dropLast()), music + "0", "{\(music)}", " \(music)",
            "../\(music)", String(repeating: "A", count: 10_000),
        ]
        #expect(unusedNames(folders, layout([])) == [])
    }

    // A lowercase folder name of a store in use stays; two names of one UUID give one entry.
    @Test func caseOfFolderNameDoesNotMatter() throws {
        #expect(unusedNames([music.lowercased()], layout([try tile("music")])) == [])
        let other = name("other")
        guard case .found(let stores) = WebStores.unused(
            folderNames: [other.lowercased(), other], layout: layout([]), layoutHasError: false)
        else { Issue.record("Expected stores"); return }
        #expect(stores.count == 1)
        #expect(stores.first?.id == WebStores.storeUUID(widgetID: "other"))
    }

    // With no layout, or with a layout file error, the result asks to fix the layout first.
    @Test func noLayoutOrErrorAsksForFix() throws {
        #expect(unusedNames([name("w")], nil) == nil)
        #expect(unusedNames([name("w")], layout([]), error: true) == nil)
        #expect(unusedNames([], nil, error: true) == nil)
    }

    // The information line for each state, with the singular for 1 store.
    @Test func infoLineText() {
        #expect(UnusedWebDataSummary.fixLayoutFirst.infoLine == "Fix the layout first")
        #expect(UnusedWebDataSummary.stores(count: 0, bytes: 0).infoLine == "No unused web data")
        #expect(UnusedWebDataSummary.stores(count: 1, bytes: 3_000_000).infoLine == "1 old tile store, 3 MB")
        #expect(UnusedWebDataSummary.stores(count: 3, bytes: 41_600_000).infoLine == "3 old tile stores, 42 MB")
    }

    // The size rounds to the nearest MB of 1,000,000 bytes, and below 1 MB it shows "<1 MB".
    @Test(arguments: [
        (UInt64(0), "<1 MB"), (999_999, "<1 MB"), (1_000_000, "1 MB"), (1_499_999, "1 MB"), (1_500_000, "2 MB"),
        (UInt64.max, "18446744073710 MB"),
    ])
    func sizeRounding(bytes: UInt64, text: String) {
        #expect(UnusedWebDataSummary.stores(count: 2, bytes: bytes).infoLine == "2 old tile stores, \(text)")
    }

    // Only a summary with at least 1 store lets the owner remove.
    @Test func canRemoveOnlyWithStores() {
        #expect(!UnusedWebDataSummary.fixLayoutFirst.canRemove)
        #expect(!UnusedWebDataSummary.stores(count: 0, bytes: 0).canRemove)
        #expect(UnusedWebDataSummary.stores(count: 1, bytes: 0).canRemove)
    }
}
