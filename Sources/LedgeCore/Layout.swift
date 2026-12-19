import Foundation

public struct GridSize: Sendable, Hashable {
    public var columns: Int
    public var rows: Int

    /// The one grid that a layout can use. On a 32:9 canvas, each cell is a square.
    public static let required = GridSize(columns: 32, rows: 9)

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}

/// JSON form: `[x, y, w, h]`.
public struct GridFrame: Sendable, Hashable, Codable {
    public var x: Int, y: Int, w: Int, h: Int

    public init(x: Int, y: Int, w: Int, h: Int) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    public var size: GridSize { GridSize(columns: w, rows: h) }

    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var values: [Int] = []
        while !container.isAtEnd {
            values.append(try container.decode(Int.self))
        }
        guard values.count == 4 else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "A frame needs exactly 4 integers [x, y, w, h], got \(values.count)."))
        }
        self.init(x: values[0], y: values[1], w: values[2], h: values[3])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        for value in [x, y, w, h] { try container.encode(value) }
    }
}

public enum SizeRule: Sendable {
    case any
    case fixed([GridSize])
    case atLeast(GridSize)
    /// Accept any minimum or an exact size from the fixed list.
    case atLeastOneOf([GridSize], fixed: [GridSize] = [])

    public func allows(_ size: GridSize) -> Bool {
        switch self {
        case .any:
            return true
        case .fixed(let sizes):
            return sizes.contains(size)
        case .atLeast(let minimum):
            return size.columns >= minimum.columns && size.rows >= minimum.rows
        case .atLeastOneOf(let minimums, let fixed):
            return fixed.contains(size) || minimums.contains { SizeRule.atLeast($0).allows(size) }
        }
    }
}

public struct WidgetSpec: Sendable, Hashable, Codable {
    public var id: String
    public var type: String
    public var frame: GridFrame
    public var config: JSONValue

    public init(id: String, type: String, frame: GridFrame, config: JSONValue = .emptyObject) {
        self.id = id
        self.type = type
        self.frame = frame
        self.config = config
    }

    private enum CodingKeys: String, CodingKey { case id, type, frame, config }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            type: try container.decode(String.self, forKey: .type),
            frame: try container.decode(GridFrame.self, forKey: .frame),
            config: try container.decodeIfPresent(JSONValue.self, forKey: .config) ?? .emptyObject)
    }
}

public struct PageSpec: Sendable, Hashable, Codable {
    public var name: String
    public var widgets: [WidgetSpec]

    public init(name: String, widgets: [WidgetSpec]) {
        self.name = name
        self.widgets = widgets
    }
}

public struct GridSpec: Sendable, Hashable, Codable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}

public struct LayoutFile: Sendable, Hashable, Codable {
    public var version: Int
    public var grid: GridSpec
    public var pages: [PageSpec]

    public static let currentVersion = 1

    public init(version: Int, grid: GridSpec, pages: [PageSpec]) {
        self.version = version
        self.grid = grid
        self.pages = pages
    }
}
