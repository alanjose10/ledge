import Foundation

/// One problem of the layout, for `edgectl layout problems`. It holds a fixed code and, for a widget, the widget id
/// from the layout file and the page index. It holds no other text from the file.
public struct LayoutProblem: Sendable, Equatable {
    public enum Code: String, Sendable, CaseIterable {
        case unknownType = "unknown-type"
        case outOfBounds = "out-of-bounds"
        case unsupportedSize = "unsupported-size"
        case overlap = "overlap"
        case badConfig = "bad-config"
        case fileUnreadable = "file-unreadable"
        case fileNotValid = "file-not-valid"
        case fileUnsupportedVersion = "file-unsupported-version"
        case fileInvalidGrid = "file-invalid-grid"
        case fileNoPages = "file-no-pages"
        case fileDuplicateID = "file-duplicate-id"
        /// The app did not load the layout yet.
        case notLoaded = "not-loaded"
    }

    public var code: Code
    public var widgetID: String?
    /// The index of the page, from 0, as the `page` action counts.
    public var page: Int?

    public init(code: Code, widgetID: String? = nil, page: Int? = nil) {
        self.code = code
        self.widgetID = widgetID
        self.page = page
    }

    public static func code(of problem: WidgetProblem) -> Code {
        switch problem {
        case .unknownType: .unknownType
        case .outOfBounds: .outOfBounds
        case .unsupportedSize: .unsupportedSize
        case .overlaps: .overlap
        case .badConfig: .badConfig
        }
    }

    public static func problem(for error: LayoutFileError) -> LayoutProblem {
        switch error {
        case .unreadable: LayoutProblem(code: .fileUnreadable)
        case .unparseable: LayoutProblem(code: .fileNotValid)
        case .unsupportedVersion: LayoutProblem(code: .fileUnsupportedVersion)
        case .invalidGrid: LayoutProblem(code: .fileInvalidGrid)
        case .noPages: LayoutProblem(code: .fileNoPages)
        case .duplicateID(let id): LayoutProblem(code: .fileDuplicateID, widgetID: id)
        }
    }

    /// The problems of the last load. A file error is the only problem: the widgets of an older layout would mislead.
    /// `widgetProblem` is the source of the error tile, so the list and the screen agree.
    public static func list(
        layout: ValidatedLayout?, error: LayoutFileError?, widgetProblem: (PlacedWidget) -> WidgetProblem?
    ) -> [LayoutProblem] {
        if let error { return [problem(for: error)] }
        guard let layout else { return [LayoutProblem(code: .notLoaded)] }
        return layout.pages.enumerated().flatMap { index, page in
            page.widgets.compactMap { widget in
                widgetProblem(widget).map { LayoutProblem(code: code(of: $0), widgetID: widget.spec.id, page: index) }
            }
        }
    }

    /// The `edgectl` line: widget id, page and code, with tabs between them, and `-` for a field that is absent.
    /// A control character in the id becomes `?`, so an id cannot add a line or a field.
    public var line: String {
        let id = widgetID.map { id in
            String(String.UnicodeScalarView(id.unicodeScalars.map {
                $0.properties.generalCategory == .control ? "?" : $0
            }))
        } ?? "-"
        return "\(id)\t\(page.map(String.init) ?? "-")\t\(code.rawValue)"
    }
}
