/// Where the live web view of a `core.web` tile is: in its tile, or in the "Open Web Tile" window.
/// A web view can be in one superview only, so one owner moves it, and this decides each move.
public struct WebTilePlacement: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case inTile, inWindow
        /// The tile went away or got a new web view. The view never moves again.
        case closed
    }

    /// What the owner must do after an event.
    public enum Step: Sendable, Equatable {
        case moveToWindow, bringWindowToFront, moveToTile
        /// Close the window and do not move the view back.
        case closeWindow
        /// Close the window as the close button does. `windowClosed` then moves the view back.
        case closeWindowForReturn
    }

    public private(set) var state: State = .inTile

    public init() {}

    /// A pick in the "Open Web Tile" menu.
    public mutating func open() -> Step? {
        switch state {
        case .inTile:
            state = .inWindow
            return .moveToWindow
        case .inWindow:
            return .bringWindowToFront
        case .closed:
            return nil
        }
    }

    /// A tap on the tile. While the view is in the window, the tile shows a placeholder.
    /// The state changes when the window closes, so the tap and the close button share one way back.
    public mutating func tapOnTile() -> Step? {
        state == .inWindow ? .closeWindowForReturn : nil
    }

    public mutating func windowClosed() -> Step? {
        guard state == .inWindow else { return nil }
        state = .inTile
        return .moveToTile
    }

    /// A layout change removed the tile or gave it a new web view.
    public mutating func drop() -> Step? {
        let step: Step? = state == .inWindow ? .closeWindow : nil
        state = .closed
        return step
    }
}
