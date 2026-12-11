/// Decides if a keystroke button can post its key. The key must go to the active app, so no window of the dashboard
/// can have the keyboard: not the typing panel, not an "Open Web Tile" window and not one of its pop-ups.
public enum KeystrokeGate {
    public enum Step: Equatable, Sendable {
        /// Post the key.
        case post
        /// Take the key status from the dashboard window first, then ask again with `afterHandBack`.
        case handBack
        /// A dashboard window still has the keyboard. Do not post.
        case refuse
    }

    public static func step(dashboardWindowIsKey: Bool, afterHandBack: Bool) -> Step {
        guard dashboardWindowIsKey else { return .post }
        return afterHandBack ? .refuse : .handBack
    }
}
