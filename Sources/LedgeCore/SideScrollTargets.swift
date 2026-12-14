import CoreGraphics
import Foundation

/// The web tiles where a sideways gesture scrolls the page and does not change the dashboard page.
public enum SideScrollTargets {
    /// `point` has a top-left origin in the panel content. Only a `core.web` tile with no placed problem and
    /// `sideScroll: true` counts. LedgeCore cannot decode the full web config, so a tile with another config error
    /// can still count. That tile shows an error and no page, so a sideways gesture on it does nothing.
    public static func contains(_ point: CGPoint, layout: ValidatedLayout?, pageIndex: Int, metrics: GridMetrics) -> Bool {
        guard let layout, layout.pages.indices.contains(pageIndex) else { return false }
        return layout.pages[pageIndex].widgets.contains {
            $0.spec.type == "core.web" && $0.problem == nil && $0.spec.config["sideScroll"] == .bool(true)
                && metrics.rect(for: $0.spec.frame).contains(point)
        }
    }
}
