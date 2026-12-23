import LedgeCore
import Observation

@MainActor @Observable public final class DashboardModel: PageSwitching {
    public private(set) var layout: ValidatedLayout?
    /// The `LayoutFileError.message` of the last load, or nil.
    public private(set) var layoutError: String?
    public private(set) var pageIndex: Int = 0 {
        didSet { if pageIndex != oldValue { onPageChange?(pageIndex) } }
    }
    /// The grid removes its tiles while this is not `active`. The app sets it from the state of the displays.
    public var activity: DashboardActivity = .active
    /// The direction of the last change of `pageIndex`. Nil after a layout reload that changes the page.
    public private(set) var slideDirection: SlideDirection?
    /// Called when `pageIndex` gets a different value, with the new index.
    @ObservationIgnored public var onPageChange: (@MainActor (Int) -> Void)?

    public var pageNames: [String] { layout?.pages.map(\.name) ?? [] }

    public init() {}

    /// A nil `layout` together with an error keeps the existing layout.
    public func apply(layout newLayout: ValidatedLayout?, error: LayoutFileError?) {
        layoutError = error?.message
        if newLayout == nil, error != nil { return }
        let names = newLayout?.pages.map(\.name) ?? []
        let currentName = pageNames.indices.contains(pageIndex) ? pageNames[pageIndex] : nil
        layout = newLayout
        if let currentName, names.indices.contains(pageIndex), names[pageIndex] == currentName {
            // Keep the index, so that a reload does not jump between pages with the same name.
            return
        }
        slideDirection = nil
        pageIndex = currentName.flatMap { names.firstIndex(of: $0) } ?? 0
    }

    public func switchPage(_ target: PageTarget) throws {
        let count = pageNames.count
        guard count > 0 else { throw ActionError.failed("No layout is loaded.") }
        let index: Int
        switch target {
        case .name(let name):
            guard let found = pageNames.firstIndex(of: name) else {
                throw ActionError.failed("The page \"\(name)\" does not exist.")
            }
            index = found
        case .index(let requested):
            guard pageNames.indices.contains(requested) else {
                throw ActionError.failed("The page index \(requested) is out of range.")
            }
            index = requested
        case .next:
            index = (pageIndex + 1) % count
        case .previous:
            index = (pageIndex - 1 + count) % count
        }
        // Set the direction first, so that an observer of `pageIndex` reads the new value.
        slideDirection = PageSlide.direction(from: pageIndex, to: index, target: target)
        pageIndex = index
    }
}
