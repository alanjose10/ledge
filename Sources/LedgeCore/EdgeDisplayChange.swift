/// The Edge as the system shows it now: the display ID of the system, and the vendor and product IDs.
public struct EdgeDisplay: Sendable, Hashable {
    public var displayID: UInt32
    public var ids: DisplayIDs

    public init(displayID: UInt32, ids: DisplayIDs) {
        self.displayID = displayID
        self.ids = ids
    }
}

/// The decision of the brightness service at a change of the screen parameters.
public enum EdgeDisplayChange {
    public enum Step: Sendable, Equatable {
        /// No Edge was there, and no Edge is there.
        case keep
        /// The same Edge is there, with a connection. The service makes sure that the connection still answers.
        case check
        /// The Edge is new, is gone, has a different display ID or has no connection.
        case reconnect
    }

    /// `known` is the Edge at the last connect. `current` is the Edge now. Nil means that no Edge screen is there.
    public static func step(known: EdgeDisplay?, current: EdgeDisplay?, connected: Bool) -> Step {
        guard known == current else { return .reconnect }
        guard current != nil else { return connected ? .reconnect : .keep }
        return connected ? .check : .reconnect
    }
}
