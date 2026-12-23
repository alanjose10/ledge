/// The view identity of a widget instance: an instance keeps its view state while these stay the same (§7.4).
public struct WidgetViewIdentity: Hashable, Sendable {
    public let id: String
    public let type: String
    public let config: JSONValue
}

extension PlacedWidget {
    public var viewIdentity: WidgetViewIdentity {
        WidgetViewIdentity(id: spec.id, type: spec.type, config: spec.config)
    }
}

/// A widget that the grid puts in the view tree. A widget with `shown` false stays loaded but does not show.
public struct RenderedWidget: Sendable, Equatable {
    public var widget: PlacedWidget
    /// The index of the page that holds the widget.
    public var page: Int
    public var shown: Bool

    public init(widget: PlacedWidget, page: Int, shown: Bool) {
        self.widget = widget
        self.page = page
        self.shown = shown
    }
}

extension ValidatedLayout {
    /// All widgets of the current page, and the widgets of other pages whose type `keepsLoaded`, in layout order.
    /// A web page keeps its media and its state only while its view lives, so a page change must not remove it.
    /// A widget with a problem shows only an error tile, so it stays loaded only on its own page.
    /// `leavingPageIndex` is the page that goes out in a slide. All its widgets show until the slide ends.
    /// A value out of range, or equal to `pageIndex`, is ignored.
    /// While `activity` is paused, only the kept widgets stay, and none shows. Unloaded, no widget stays.
    public func renderedWidgets(
        pageIndex: Int, leavingPageIndex: Int? = nil, activity: DashboardActivity = .active,
        keepsLoaded: (String) -> Bool
    ) -> [RenderedWidget] {
        guard pages.indices.contains(pageIndex), activity != .unloaded else { return [] }
        let leaving = leavingPageIndex.flatMap { $0 != pageIndex && pages.indices.contains($0) ? $0 : nil }
        return pages.indices.flatMap { index in
            pages[index].widgets.compactMap { widget -> RenderedWidget? in
                if activity == .active, index == pageIndex || index == leaving {
                    return RenderedWidget(widget: widget, page: index, shown: true)
                }
                guard widget.problem == nil, keepsLoaded(widget.spec.type) else { return nil }
                return RenderedWidget(widget: widget, page: index, shown: false)
            }
        }
    }
}
