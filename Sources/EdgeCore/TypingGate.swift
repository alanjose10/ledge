import Foundation

/// Decides when the dashboard takes the keyboard for a web tile ("typing mode"), and when it gives it back.
/// Only a focus that comes soon after a real tap on the same opted-in tile starts typing mode, so a page that
/// focuses a field on its own gets nothing. Times are seconds of a monotonic clock that the caller gives.
public struct TypingGate<Tile: Hashable & Sendable>: Sendable {
    /// The longest time from a tap to the focus message that the tap causes.
    public static var tapWindow: TimeInterval { 1 }
    /// Typing mode ends after this time with no key press.
    public static var idleLimit: TimeInterval { 60 }

    public enum Key: Sendable {
        case escape, `return`, other

        /// The virtual key code of a key press: 53 is Esc, 36 is Return and 76 is Enter on the keypad.
        public init(keyCode: UInt16) {
            self =
                switch keyCode {
                case 53: .escape
                case 36, 76: .return
                default: .other
                }
        }
    }

    public enum EndReason: Sendable, Equatable {
        case focusOut, escape, returnKey, tapOutside, pageChange, sessionLocked, tileRemoved, idle, keystrokeButton
        /// The "Dashboard On/Off" item hid the panel.
        case dashboardOff
        /// The window of the tile is not the key window, or the app stopped being active.
        case keyLost
    }

    public enum Change: Sendable, Equatable {
        case started(Tile)
        case ended(Tile, EndReason)
    }

    public private(set) var activeTile: Tile?
    private var optedIn: Set<Tile> = []
    /// The last tap on each tile that no focus used yet.
    private var lastTap: [Tile: TimeInterval] = [:]
    private var lastKey: TimeInterval = 0

    public init() {}

    public mutating func setOptIn(_ tile: Tile, _ on: Bool) -> Change? {
        if on {
            optedIn.insert(tile)
            return nil
        }
        optedIn.remove(tile)
        lastTap[tile] = nil
        return tile == activeTile ? end(.tileRemoved) : nil
    }

    public mutating func remove(_ tile: Tile) -> Change? {
        setOptIn(tile, false)
    }

    /// `tile` is nil for a tap outside each web tile: on another tile, on another window or on another display.
    public mutating func tap(on tile: Tile?, at time: TimeInterval) -> Change? {
        if let tile { lastTap[tile] = time }
        guard let activeTile, tile != activeTile else { return nil }
        return end(.tapOutside)
    }

    public mutating func focusIn(_ tile: Tile, at time: TimeInterval) -> Change? {
        guard activeTile == nil, optedIn.contains(tile), let tap = lastTap[tile] else { return nil }
        let delay = time - tap
        guard delay >= 0, delay <= Self.tapWindow else { return nil }
        // One tap starts typing mode once only, so a page cannot focus a field again after the end.
        lastTap[tile] = nil
        activeTile = tile
        lastKey = time
        return .started(tile)
    }

    public mutating func focusOut(_ tile: Tile) -> Change? {
        tile == activeTile ? end(.focusOut) : nil
    }

    /// The caller gives Esc and Return to the page first, and applies the end after that.
    public mutating func key(_ key: Key, at time: TimeInterval) -> Change? {
        guard activeTile != nil else { return nil }
        switch key {
        case .escape: return end(.escape)
        case .return: return end(.returnKey)
        case .other:
            lastKey = max(lastKey, time)
            return nil
        }
    }

    public mutating func tileHidden(_ tile: Tile) -> Change? {
        tile == activeTile ? end(.pageChange) : nil
    }

    public mutating func tick(now: TimeInterval) -> Change? {
        guard activeTile != nil, now - lastKey >= Self.idleLimit else { return nil }
        return end(.idle)
    }

    public mutating func end(_ reason: EndReason) -> Change? {
        guard let tile = activeTile else { return nil }
        activeTile = nil
        return .ended(tile, reason)
    }
}
