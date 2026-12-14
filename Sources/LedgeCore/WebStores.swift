import CryptoKit
import Foundation

/// The WebKit stores of web tiles with `keepData`. Each store is a folder with a UUID name.
public enum WebStores {
    /// Never change this value: each change gives each `keepData` tile a new, empty store.
    static let namespace = UUID(uuidString: "d0c4ac09-b3c8-4c76-99e1-f5a39680c30e")!

    /// A version 5 UUID (RFC 4122): SHA-1 of the namespace bytes and the UTF-8 name.
    static func nameBasedUUID(namespace: UUID, name: String) -> UUID {
        var hash = Insecure.SHA1()
        withUnsafeBytes(of: namespace.uuid) { hash.update(bufferPointer: $0) }
        hash.update(data: Data(name.utf8))
        var bytes = Array(hash.finalize().prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// The same widget id gives the same store after a restart, and two ids never share a store.
    public static func storeUUID(widgetID: String) -> UUID {
        nameBasedUUID(namespace: namespace, name: widgetID)
    }

    /// The stores that no `core.web` tile with `keepData: true` uses, on any page. A tile with a problem still
    /// uses its store. A folder name that is not a UUID is never in the result. The result is in name order.
    public static func unused(folderNames: [String], layout: ValidatedLayout?, layoutHasError: Bool) -> UnusedWebStores {
        guard let layout, !layoutHasError else { return .fixLayoutFirst }
        var taken = Set(
            layout.widgets(ofType: "core.web").filter { $0.spec.config["keepData"] == .bool(true) }
                .map { storeUUID(widgetID: $0.spec.id) })
        var stores: [UnusedWebStore] = []
        for name in folderNames.sorted() {
            // The length check keeps a long name from disk away from the parse.
            guard name.utf8.count == 36, let id = UUID(uuidString: name), taken.insert(id).inserted else { continue }
            stores.append(UnusedWebStore(folderName: name, id: id))
        }
        return .found(stores)
    }
}

public struct UnusedWebStore: Sendable, Equatable {
    public var folderName: String
    public var id: UUID

    public init(folderName: String, id: UUID) {
        self.folderName = folderName
        self.id = id
    }
}

public enum UnusedWebStores: Sendable, Equatable {
    case fixLayoutFirst
    case found([UnusedWebStore])
}

/// The information line of the "Unused Web Data" menu.
public enum UnusedWebDataSummary: Sendable, Equatable {
    case fixLayoutFirst
    case stores(count: Int, bytes: UInt64)

    public var infoLine: String {
        switch self {
        case .fixLayoutFirst: "Fix the layout first"
        case .stores(let count, _) where count <= 0: "No unused web data"
        case .stores(let count, let bytes):
            "\(count) old tile \(count == 1 ? "store" : "stores"), \(Self.megabytes(bytes))"
        }
    }

    public var canRemove: Bool {
        if case .stores(let count, _) = self { count > 0 } else { false }
    }

    /// Decimal megabytes, as the Finder shows them, rounded to the nearest whole number.
    static func megabytes(_ bytes: UInt64) -> String {
        let unit: UInt64 = 1_000_000
        guard bytes >= unit else { return "<1 MB" }
        return "\(bytes / unit + (bytes % unit >= unit / 2 ? 1 : 0)) MB"
    }
}
