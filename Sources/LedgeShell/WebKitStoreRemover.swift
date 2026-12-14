import Foundation
import LedgeServices
import WebKit

/// Removes one WebKit store of a web tile. WebKit fails for a store that a web view uses, so a live tile keeps its data.
@MainActor struct WebKitStoreRemover: WebStoreRemoving {
    func removeStore(_ id: UUID) async throws {
        try await WKWebsiteDataStore.remove(forIdentifier: id)
    }
}
