import LedgeCore
import SwiftUI

/// Fills its container. The area outside the canvas is black.
public struct GridView: View {
    private let model: DashboardModel
    private let registry: WidgetRegistry
    private let actions: any ActionDispatching
    private let state: StateStore
    private let apps: (any AppActivating)?
    private let liveWebTiles: LiveWebTiles?
    @State private var pill: PageIndicatorContent?
    /// Each page change gets a new token, so the hide task of the old change ends and the time starts again.
    @State private var pillToken = 0

    /// `liveWebTiles` is for the panel grid only: its web views can move into the "Open Web Tile" window.
    public init(
        model: DashboardModel, registry: WidgetRegistry, actions: any ActionDispatching, state: StateStore,
        apps: (any AppActivating)? = nil, liveWebTiles: LiveWebTiles? = nil
    ) {
        self.model = model
        self.registry = registry
        self.actions = actions
        self.state = state
        self.apps = apps
        self.liveWebTiles = liveWebTiles
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.black
                content(container: proxy.size)
                pillOverlay(container: proxy.size)
            }
        }
        .onChange(of: model.pageIndex) {
            let next = PageIndicator.content(pageNames: model.pageNames, current: model.pageIndex)
            withAnimation(.easeOut(duration: 0.15)) { pill = next }
            pillToken += 1
        }
        .task(id: pillToken) {
            guard pill != nil else { return }
            try? await Task.sleep(for: .seconds(PageIndicator.shownSeconds))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { pill = nil } }
        }
    }

    @ViewBuilder private func pillOverlay(container: CGSize) -> some View {
        let metrics = GridMetrics(container: container, grid: model.layout?.grid ?? GridSize(columns: 1, rows: 1))
        if metrics.unit > 0, let pill {
            PageIndicatorView(content: pill, unit: metrics.unit)
                .position(x: metrics.canvas.midX, y: metrics.canvas.maxY - 40 * metrics.unit)
                .transition(.opacity)
        }
    }

    @ViewBuilder private func content(container: CGSize) -> some View {
        let grid = model.layout?.grid ?? GridSize(columns: 1, rows: 1)
        let metrics = GridMetrics(container: container, grid: grid)
        // A font size of 0 means the system default size, so draw nothing on an empty canvas.
        if metrics.unit > 0 {
            if let layout = model.layout, layout.pages.indices.contains(model.pageIndex) {
                let widgets = layout.pages[model.pageIndex].widgets
                ForEach(GridView.emptyCells(grid: grid, frames: widgets.map(\.spec.frame)), id: \.self) { cell in
                    EmptyCell(unit: metrics.unit)
                        .placed(in: metrics.rect(for: cell))
                }
                // One flat list keyed by identity: a page change only flips `shown`, so a kept view is never rebuilt.
                ForEach(layout.renderedWidgets(pageIndex: model.pageIndex, leavingPageIndex: nil, keepsLoaded: registry.keepsLoaded(type:)),
                    id: \.widget.viewIdentity
                ) { entry in
                    widgetView(entry.widget, metrics: metrics)
                        .placed(in: metrics.rect(for: entry.widget.spec.frame))
                        .opacity(entry.shown ? 1 : 0)
                        .allowsHitTesting(entry.shown)
                        .accessibilityHidden(!entry.shown)
                        .environment(\.tileIsShown, entry.shown)
                        .environment(\.liveWebTiles, liveWebTiles)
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

    /// The 1×1 frames of the grid that no widget frame covers, row by row.
    static func emptyCells(grid: GridSize, frames: [GridFrame]) -> [GridFrame] {
        guard grid.columns > 0, grid.rows > 0, grid.columns <= 64, grid.rows <= 64 else { return [] }
        var taken = Set<Int>()
        for frame in frames {
            // A frame with a problem can be outside the grid or very large, so each value gets a bound first.
            let x0 = min(max(frame.x, 0), grid.columns), y0 = min(max(frame.y, 0), grid.rows)
            let x1 = min(x0 + min(max(frame.w, 0), grid.columns), grid.columns)
            let y1 = min(y0 + min(max(frame.h, 0), grid.rows), grid.rows)
            for y in y0..<y1 {
                for x in x0..<x1 { taken.insert(y * grid.columns + x) }
            }
        }
        return (0..<grid.rows * grid.columns).filter { !taken.contains($0) }.map {
            GridFrame(x: $0 % grid.columns, y: $0 / grid.columns, w: 1, h: 1)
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

extension EnvironmentValues {
    /// False for a tile that stays loaded on a page that does not show.
    @Entry var tileIsShown: Bool = true
    /// Nil outside the panel grid.
    @Entry var liveWebTiles: LiveWebTiles? = nil
}

extension View {
    /// Small containers give rectangles with a negative size, and a negative frame size is not valid.
    fileprivate func placed(in rect: CGRect) -> some View {
        frame(width: max(0, rect.width), height: max(0, rect.height))
            .position(x: rect.midX, y: rect.midY)
    }
}

/// The faint square of a grid cell with no widget. It has the shape of a 1×1 button and takes no touch.
struct EmptyCell: View {
    let unit: CGFloat

    var body: some View {
        WidgetTheme.tileShape(unit: unit)
            .fill(.white.opacity(0.035))
            .overlay { WidgetTheme.tileShape(unit: unit).strokeBorder(.white.opacity(0.04), lineWidth: max(1, unit)) }
            .aspectRatio(1, contentMode: .fit)
            .allowsHitTesting(false)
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
        .tileBackground(Color(red: 0.36, green: 0.07, blue: 0.06), unit: unit)
        .clipShape(WidgetTheme.tileShape(unit: unit))
    }
}
