public enum SlideDirection: Sendable, Equatable {
    case forward, backward

    /// The offset where a new page starts, in canvas widths: +1 (right) for forward, −1 (left) for backward.
    public var entrySide: Double {
        switch self {
        case .forward: 1
        case .backward: -1
        }
    }
}

public struct PageSlide: Sendable, Equatable {
    /// Nil when no slide is necessary: the same index, or a change with no direction.
    public static func direction(from: Int, to: Int, target: PageTarget) -> SlideDirection? {
        guard from != to else { return nil }
        switch target {
        case .next: return .forward
        case .previous: return .backward
        case .index, .name: return to > from ? .forward : .backward
        }
    }

    public private(set) var current: Int
    /// The page that goes out, until the slide ends.
    public private(set) var leaving: Int?
    /// The end offset of each page that shows: 0 for `current`, −entrySide for `leaving`.
    public private(set) var targets: [Int: Double]
    /// A new value for each change. `end(token:)` with an older value does nothing.
    public private(set) var token: Int

    public init(current: Int) {
        self.current = current
        leaving = nil
        targets = [current: 0]
        token = 0
    }

    /// Starts a slide to `page`. Returns the offsets to set with no animation before the animation to `targets`.
    /// With a nil direction, the change is at once: `leaving` becomes nil and the result is empty.
    public mutating func change(to page: Int, direction: SlideDirection?) -> [Int: Double] {
        guard page != current else { return [:] }
        token += 1
        guard let direction else {
            current = page
            leaving = nil
            targets = [page: 0]
            return [:]
        }
        let side = direction.entrySide
        // The page that comes back keeps its place when it already moves to the entry side.
        let continues = page == leaving && (targets[page] ?? 0) * side > 0
        let old = current
        current = page
        leaving = old
        targets = [page: 0, old: -side]
        return continues ? [:] : [page: side]
    }

    public mutating func end(token: Int) {
        guard token == self.token else { return }
        if let leaving { targets[leaving] = nil }
        leaving = nil
    }
}
