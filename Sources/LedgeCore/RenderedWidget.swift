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
    public var shown: Bool

    public init(widget: PlacedWidget, shown: Bool) {
        self.widget = widget
        self.shown = shown
    }
}

extension ValidatedLayout {
    /// All widgets of the current page, and the widgets of other pages whose type `keepsLoaded`, in layout order.
    /// A web page keeps its media and its state only while its view lives, so a page change must not remove it.
    /// A widget with a problem shows only an error tile, so it stays loaded only on its own page.
    public func renderedWidgets(pageIndex: Int, keepsLoaded: (String) -> Bool) -> [RenderedWidget] {
        guard pages.indices.contains(pageIndex) else { return [] }
        return pages.indices.flatMap { index in
            pages[index].widgets.compactMap { widget -> RenderedWidget? in
                if index == pageIndex { return RenderedWidget(widget: widget, shown: true) }
                guard widget.problem == nil, keepsLoaded(widget.spec.type) else { return nil }
                return RenderedWidget(widget: widget, shown: false)
            }
        }
    }
}
