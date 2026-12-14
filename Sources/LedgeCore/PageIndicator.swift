import Foundation

/// What the page pill shows. `LedgeCore` holds the rules, so tests can reach them.
public struct PageIndicatorContent: Sendable, Equatable {
    public enum Marks: Sendable, Equatable {
        case dots(count: Int, current: Int)
        /// The text for many pages, such as "3 / 12".
        case count(String)
    }
    public let marks: Marks
    public let name: String

    public init(marks: Marks, name: String) {
        self.marks = marks
        self.name = name
    }
}

public enum PageIndicator {
    public static let shownSeconds: TimeInterval = 1.5
    public static let maxDots = 10
    public static let nameLimit = 40

    /// Nil when there are fewer than 2 pages, or `current` is not a page index.
    public static func content(pageNames: [String], current: Int) -> PageIndicatorContent? {
        guard pageNames.count >= 2, pageNames.indices.contains(current) else { return nil }
        let marks: PageIndicatorContent.Marks =
            pageNames.count <= maxDots
            ? .dots(count: pageNames.count, current: current)
            : .count("\(current + 1) / \(pageNames.count)")
        // The layout gives the name, so it is untrusted.
        return PageIndicatorContent(marks: marks, name: BoundedText.cut(pageNames[current], max: nameLimit))
    }
}
