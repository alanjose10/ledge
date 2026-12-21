import Foundation

public enum LayoutFileError: Error, Sendable, Equatable {
    case unreadable(String)
    case unparseable(String)
    case unsupportedVersion(Int)
    case invalidGrid
    case noPages
    case duplicateID(String)

    public var message: String {
        switch self {
        case .unreadable(let reason): return "The layout file cannot be read: \(reason)"
        case .unparseable(let reason): return "The layout file is not valid: \(reason)"
        case .unsupportedVersion(let version): return "The layout version \(version) is not supported."
        case .invalidGrid:
            return "The grid must be \(GridSize.required.columns) columns and \(GridSize.required.rows) rows."
        case .noPages: return "The layout has no pages."
        case .duplicateID(let id): return "The widget id \"\(id)\" is used more than once."
        }
    }
}

public enum WidgetProblem: Error, Sendable, Hashable {
    case unknownType(String), outOfBounds, unsupportedSize, overlaps(String), badConfig(String)

    public var message: String {
        switch self {
        case .unknownType("claude.sessions"): return "Replace \"claude.sessions\" with \"core.attention\" for the session inbox."
        case .unknownType(let type) where ["core.clock", "core.text", "core.progress", "core.now-playing"].contains(type):
            return "Remove the \"\(type)\" tile from the layout."
        case .unknownType(let type): return "The widget type \"\(type)\" is unknown."
        case .outOfBounds: return "The widget does not fit in the grid."
        case .unsupportedSize: return "The widget does not support this size."
        case .overlaps(let id): return "The widget overlaps the widget \"\(id)\"."
        case .badConfig(let reason): return "The widget config is not valid: \(reason)"
        }
    }
}

public struct PlacedWidget: Sendable, Hashable {
    public var spec: WidgetSpec
    public var problem: WidgetProblem?

    public init(spec: WidgetSpec, problem: WidgetProblem?) {
        self.spec = spec
        self.problem = problem
    }
}

public struct ValidatedPage: Sendable, Equatable {
    public var name: String
    public var widgets: [PlacedWidget]

    public init(name: String, widgets: [PlacedWidget]) {
        self.name = name
        self.widgets = widgets
    }
}

public struct ValidatedLayout: Sendable, Equatable {
    public var grid: GridSize
    public var pages: [ValidatedPage]

    public init(grid: GridSize, pages: [ValidatedPage]) {
        self.grid = grid
        self.pages = pages
    }
}

extension ValidatedLayout {
    /// True when a widget config on any page holds, at any depth, an object whose `kind` is `kind`.
    public func usesActionKind(_ kind: String) -> Bool {
        pages.contains { page in page.widgets.contains { $0.spec.config.containsObject(ofKind: kind) } }
    }

    public var needsAccessibility: Bool {
        usesActionKind("keystroke")
    }
}

private extension JSONValue {
    var containsRetiredMediaAction: Bool {
        switch self["kind"] {
        case .string("media"): return true
        case .string("multi"):
            guard case .array(let steps) = self["actions"] else { return false }
            return steps.contains(where: \.containsRetiredMediaAction)
        default: return false
        }
    }

    func containsObject(ofKind kind: String) -> Bool {
        switch self {
        case .object(let fields):
            fields["kind"] == .string(kind) || fields.values.contains { $0.containsObject(ofKind: kind) }
        case .array(let elements):
            elements.contains { $0.containsObject(ofKind: kind) }
        case .null, .bool, .number, .string:
            false
        }
    }
}

public enum LayoutLoader {
    /// `sizeRule` returns nil for a type that is not registered.
    /// The most levels of arrays and objects in the file. The decoder recurses once for each level.
    public static let maxDepth = 64

    public static func load(_ data: Data, sizeRule: (String) -> SizeRule?) -> Result<ValidatedLayout, LayoutFileError> {
        // Some editors write a UTF-8 byte order mark. Only this file accepts one: the socket and the state file refuse it.
        let utf8Mark: [UInt8] = [0xEF, 0xBB, 0xBF]
        let data = data.starts(with: utf8Mark) ? Data(data.dropFirst(utf8Mark.count)) : data
        // Before the decode: a deep file overflowed the stack at each launch.
        guard JSONDepth.maximum(in: data) <= maxDepth else {
            return .failure(.unparseable("The file has more than \(maxDepth) levels of arrays and objects, or it is not UTF-8."))
        }
        let file: LayoutFile
        do {
            file = try JSONDecoder().decode(LayoutFile.self, from: data)
        } catch {
            return .failure(.unparseable(describe(error)))
        }
        guard file.version == LayoutFile.currentVersion else {
            return .failure(.unsupportedVersion(file.version))
        }
        let grid = GridSize(columns: file.grid.columns, rows: file.grid.rows)
        guard grid == GridSize.required else { return .failure(.invalidGrid) }
        guard !file.pages.isEmpty else { return .failure(.noPages) }

        var seen = Set<String>()
        for widget in file.pages.flatMap(\.widgets) where !seen.insert(widget.id).inserted {
            return .failure(.duplicateID(widget.id))
        }

        let pages = file.pages.map { page in
            ValidatedPage(name: page.name, widgets: place(page.widgets, in: grid, sizeRule: sizeRule))
        }
        return .success(ValidatedLayout(grid: grid, pages: pages))
    }

    private static func place(_ specs: [WidgetSpec], in grid: GridSize, sizeRule: (String) -> SizeRule?) -> [PlacedWidget] {
        // Only widgets inside the grid can be overlapped, so frames here have no overflow risk.
        var inBounds: [WidgetSpec] = []
        return specs.map { spec in
            let fits = isInside(spec.frame, grid)
            defer { if fits { inBounds.append(spec) } }
            guard let rule = sizeRule(spec.type) else {
                return PlacedWidget(spec: spec, problem: .unknownType(spec.type))
            }
            guard fits else { return PlacedWidget(spec: spec, problem: .outOfBounds) }
            guard rule.allows(spec.frame.size) else {
                return PlacedWidget(spec: spec, problem: .unsupportedSize)
            }
            if let other = inBounds.first(where: { intersects($0.frame, spec.frame) }) {
                return PlacedWidget(spec: spec, problem: .overlaps(other.id))
            }
            // Reject the whole button before an old multi action can run only some of its steps.
            if spec.type == "core.button",
               spec.config["action"]?.containsRetiredMediaAction == true
                || spec.config["holdAction"]?.containsRetiredMediaAction == true {
                return PlacedWidget(spec: spec, problem: .badConfig("Remove the \"media\" action."))
            }
            return PlacedWidget(spec: spec, problem: nil)
        }
    }

    private static func isInside(_ f: GridFrame, _ grid: GridSize) -> Bool {
        guard f.w >= 1, f.h >= 1, f.x >= 0, f.y >= 0 else { return false }
        let (right, rightOverflow) = f.x.addingReportingOverflow(f.w)
        let (bottom, bottomOverflow) = f.y.addingReportingOverflow(f.h)
        return !rightOverflow && !bottomOverflow && right <= grid.columns && bottom <= grid.rows
    }

    private static func intersects(_ a: GridFrame, _ b: GridFrame) -> Bool {
        a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }

    private static func describe(_ error: any Error) -> String {
        (error as? DecodingError)?.summary ?? "The JSON is not valid."
    }
}

extension DecodingError {
    /// The coding path and the debug description, as `path: description`.
    public var summary: String {
        let context: Context
        switch self {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c):
            context = c
        @unknown default:
            return "The JSON has the wrong shape."
        }
        let path = context.codingPath.map(\.stringValue).joined(separator: ".")
        return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
    }
}
