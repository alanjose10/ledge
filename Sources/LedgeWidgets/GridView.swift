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
    @State private var timerMenu: TimerMenuRequest?
    /// Each page change gets a new token, so the hide task of the old change ends and the time starts again.
    @State private var pillToken = 0
    /// The grid draws `slide.current`, not `model.pageIndex`. The first view update after a page change comes
    /// before `onChange`, and with `model.pageIndex` it removes the old page for one update.
    @State private var slide: PageSlide
    /// The x offset of each page in the slide, in canvas widths. The views animate to these values.
    @State private var offsets: [Int: Double] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        _slide = State(initialValue: PageSlide(current: model.pageIndex))
    }

    public var body: some View {
        GeometryReader { proxy in
            let metrics = GridMetrics(container: proxy.size, grid: model.layout?.grid ?? .required)
            ZStack(alignment: .topLeading) {
                Color.black
                content(metrics: metrics)
                    .environment(\.timerMenu, $timerMenu)
                    .allowsHitTesting(timerMenu == nil)
                    .accessibilityHidden(timerMenu != nil)
                pillOverlay(metrics: metrics)
                if metrics.unit > 0, let menu = timerMenu, let layout = model.layout, layout.pages.indices.contains(model.pageIndex),
                   let timer = layout.pages[model.pageIndex].widgets.first(where: { $0.spec.id == menu.id }) {
                    TimerMenu(request: menu, unit: metrics.unit, rect: metrics.timerMenuRect(beside: timer.spec.frame)) {
                        timerMenu = nil
                    }
                }
            }
        }
        // A reset of the token can let the completion of an old slide end a new slide, so reset only when necessary.
        .onAppear {
            guard slide.current != model.pageIndex else { return }
            _ = slide.change(to: model.pageIndex, direction: nil)
            withoutAnimation { offsets = slide.targets }
        }
        .onChange(of: model.pageIndex) {
            timerMenu = nil
            startSlide()
            let next = PageIndicator.content(pageNames: model.pageNames, current: model.pageIndex)
            withAnimation(.easeOut(duration: 0.15)) { pill = next }
            pillToken += 1
        }
        .task(id: pillToken) {
            guard pill != nil else { return }
            try? await Task.sleep(for: .seconds(PageIndicator.shownSeconds))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { pill = nil } }
        }
        // A reload ends the slide at once. `change(to:)` alone does nothing when the page index stays the same.
        .onChange(of: model.layout) {
            timerMenu = nil
            slide.end(token: slide.token)
            _ = slide.change(to: model.pageIndex, direction: nil)
            withoutAnimation { offsets = slide.targets }
        }
        .onChange(of: model.activity) { timerMenu = nil }
        .onDisappear { timerMenu = nil }
        // The animation completion does not always come, for example while the panel is not on screen.
        .task(id: slide.token) {
            let token = slide.token
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            endSlide(token)
        }
    }

    private func startSlide() {
        let direction = reduceMotion ? nil : model.slideDirection
        let before = slide.token
        let jumps = slide.change(to: model.pageIndex, direction: direction)
        guard slide.token != before else { return }
        withoutAnimation {
            offsets = offsets.filter { slide.targets[$0.key] != nil }.merging(jumps) { _, jump in jump }
        }
        guard direction != nil else {
            withoutAnimation { offsets = slide.targets }
            return
        }
        let token = slide.token
        // The next main-actor turn lets the start offsets draw first. Else the animation starts from the old values.
        Task { @MainActor in
            guard slide.token == token else { return }
            withAnimation(.spring(duration: 0.3, bounce: 0), completionCriteria: .logicallyComplete) {
                offsets = slide.targets
            } completion: {
                endSlide(token)
            }
        }
    }

    /// A token of an older slide does nothing. Else the offsets of a newer slide go to their end values at once.
    private func endSlide(_ token: Int) {
        guard token == slide.token else { return }
        slide.end(token: token)
        withoutAnimation { offsets = slide.targets }
    }

    private func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    @ViewBuilder private func pillOverlay(metrics: GridMetrics) -> some View {
        if metrics.unit > 0, let pill {
            PageIndicatorView(content: pill, unit: metrics.unit)
                .position(x: metrics.canvas.midX, y: metrics.canvas.maxY - 40 * metrics.unit)
                .transition(.opacity)
        }
    }

    @ViewBuilder private func content(metrics: GridMetrics) -> some View {
        // A font size of 0 means the system default size, so draw nothing on an empty canvas.
        if metrics.unit > 0 {
            let current = model.layout.map { $0.pages.indices.contains(slide.current) } == true
                ? slide.current : model.pageIndex
            if let layout = model.layout, layout.pages.indices.contains(current) {
                let pages = [current] + [slide.leaving].compactMap { $0 }.filter {
                    $0 != current && layout.pages.indices.contains($0)
                }
                ZStack(alignment: .topLeading) {
                    ForEach(model.activity != .active ? [] : pages.flatMap { page in
                        GridView.emptyCells(grid: metrics.grid, frames: layout.pages[page].widgets.map(\.spec.frame))
                            .map { PageCell(page: page, frame: $0) }
                    }, id: \.self) { cell in
                        EmptyCell(unit: metrics.unit)
                            .placed(in: metrics.rect(for: cell.frame))
                            .offset(x: CGFloat(offsets[cell.page] ?? 0) * metrics.canvas.width)
                    }
                    // One flat list keyed by identity: a page change only flips `shown`, so a kept view is never rebuilt.
                    // The idle state goes through the same list. An `if` around it would load each web page again.
                    ForEach(layout.renderedWidgets(
                        pageIndex: current, leavingPageIndex: slide.leaving, activity: model.activity,
                        keepsLoaded: registry.keepsLoaded(type:)),
                        id: \.widget.viewIdentity
                    ) { entry in
                        // A widget body can be a `Group`. Its content then changes as a new view and does not slide.
                        ZStack { widgetView(entry.widget, metrics: metrics) }
                            .placed(in: metrics.rect(for: entry.widget.spec.frame))
                            // Each tile moves as one unit. Else content that changes during a slide goes to its end position at once.
                            .geometryGroup()
                            .offset(x: CGFloat(offsets[entry.page] ?? 0) * metrics.canvas.width)
                            .opacity(entry.shown ? 1 : 0)
                            // The page that goes out takes no input.
                            .allowsHitTesting(entry.shown && entry.page == current)
                            .accessibilityHidden(!entry.shown)
                            .environment(\.tileIsShown, entry.shown)
                            .environment(\.liveWebTiles, liveWebTiles)
                    }
                }
                // The pages in a slide must not show in the black bars outside the canvas.
                .clipShape(Path(metrics.canvas))
            } else if model.activity == .active, let error = model.layoutError {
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

/// The page index keeps the cells of the two pages in a slide apart.
private struct PageCell: Hashable {
    let page: Int
    let frame: GridFrame
}

/// The faint square of a grid cell with no widget. It takes no touch.
/// A cell is about half the side of the smallest tile, so the smaller inner corner keeps the shape of a tile.
struct EmptyCell: View {
    let unit: CGFloat

    var body: some View {
        WidgetTheme.innerShape(unit: unit)
            .fill(.white.opacity(0.035))
            .overlay { WidgetTheme.innerShape(unit: unit).strokeBorder(.white.opacity(0.04), lineWidth: max(1, unit)) }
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
