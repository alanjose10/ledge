import EdgeCore
import SwiftUI

/// Fills its container. The area outside the canvas is black.
public struct GridView: View {
    private let model: DashboardModel
    private let registry: WidgetRegistry
    private let actions: any ActionDispatching
    private let state: StateStore
    private let apps: (any AppActivating)?

    public init(
        model: DashboardModel, registry: WidgetRegistry, actions: any ActionDispatching, state: StateStore,
        apps: (any AppActivating)? = nil
    ) {
        self.model = model
        self.registry = registry
        self.actions = actions
        self.state = state
        self.apps = apps
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.black
                content(container: proxy.size)
            }
        }
    }

    @ViewBuilder private func content(container: CGSize) -> some View {
        let grid = model.layout?.grid ?? GridSize(columns: 1, rows: 1)
        let metrics = GridMetrics(container: container, grid: grid)
        // A font size of 0 means the system default size, so draw nothing on an empty canvas.
        if metrics.unit > 0 {
            if let layout = model.layout, layout.pages.indices.contains(model.pageIndex) {
                ForEach(layout.pages[model.pageIndex].widgets, id: \.identity) { widget in
                    widgetView(widget, metrics: metrics)
                        .placed(in: metrics.rect(for: widget.spec.frame))
                }
            } else if let error = model.layoutError {
                Text(error)
                    .font(.system(size: 28 * metrics.unit))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .placed(in: metrics.canvas.insetBy(dx: 80 * metrics.unit, dy: 80 * metrics.unit))
            }
        }
    }

    @ViewBuilder private func widgetView(_ widget: PlacedWidget, metrics: GridMetrics) -> some View {
        switch registry.makeView(for: widget, metrics: metrics, actions: actions, state: state, apps: apps) {
        case .success(let view):
            view
        case .failure(let problem):
            ErrorTile(id: widget.spec.id, message: problem.message, unit: metrics.unit)
        }
    }
}

/// The view identity of a widget instance: an instance keeps its view state while these stay the same (§7.4).
private struct WidgetIdentity: Hashable {
    let id: String
    let type: String
    let config: JSONValue
}

extension PlacedWidget {
    fileprivate var identity: WidgetIdentity {
        WidgetIdentity(id: spec.id, type: spec.type, config: spec.config)
    }
}

extension View {
    /// Small containers give rectangles with a negative size, and a negative frame size is not valid.
    fileprivate func placed(in rect: CGRect) -> some View {
        frame(width: max(0, rect.width), height: max(0, rect.height))
            .position(x: rect.midX, y: rect.midY)
    }
}

struct ErrorTile: View {
    let id: String
    let message: String
    let unit: CGFloat

    var body: some View {
        VStack(spacing: 6 * unit) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28 * unit))
            Text(id)
                .font(.system(size: 18 * unit, weight: .semibold))
                .lineLimit(1)
            Text(message)
                .font(.system(size: 16 * unit))
                .lineLimit(2)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.5)
        .padding(10 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16 * unit)
                .fill(Color(red: 0.4, green: 0.06, blue: 0.06)))
        .clipShape(RoundedRectangle(cornerRadius: 16 * unit))
    }
}
