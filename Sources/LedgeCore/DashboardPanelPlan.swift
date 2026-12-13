/// A step of the display manager on the dashboard panel.
public enum PanelStep: Sendable, Equatable {
    /// End typing mode and close each "Open Web Tile" window, so that no dashboard window keeps the keyboard.
    case beforeOff
    /// Order the panel out.
    case detach
    /// Order the panel in on the screen of the target.
    case attach
}

/// The panel steps for the "Dashboard On/Off" item and for a display change (spec 10). While the dashboard is off,
/// no display change orders the panel in.
public enum DashboardPanelPlan {
    /// The steps when the item changes. `hasTarget` is false when no display is the target.
    public static func switched(on: Bool, hasTarget: Bool) -> [PanelStep] {
        if !on { return [.beforeOff, .detach] }
        return hasTarget ? [.attach] : []
    }

    /// The steps at a display refresh. `movedUnlocked` is true when the panel is unlocked and the target changed.
    public static func refresh(dashboardOn: Bool, hasTarget: Bool, movedUnlocked: Bool) -> [PanelStep] {
        guard hasTarget else { return [.detach] }
        guard dashboardOn else { return [] }
        // Unlocked, the attach keeps a shown panel on its Space, which is on the old display. Ordered out, the panel
        // orders in on the current Space of the new display.
        return movedUnlocked ? [.detach, .attach] : [.attach]
    }
}
