import Foundation

/// Decides when the menu warns that the panel is on the Edge but the touch device of the Edge is absent.
/// This occurs when the Edge has a video link but no USB data link.
public struct TouchDeviceWatch: Sendable, Equatable {
    /// The display comes up before the USB device, so a short absence at a plug-in is normal.
    public static let grace: TimeInterval = 5

    private var onEdge = false
    /// Nil until the touch input opens. A closed input, as with no Input Monitoring, has its own menu item.
    private var present: Bool?
    /// The start of the current absence, while the panel is on the Edge.
    private var absentSince: Date?

    public init() {}

    public mutating func panelOnEdge(_ value: Bool, now: Date) {
        onEdge = value
        update(now: now)
    }

    public mutating func devicePresent(_ value: Bool, now: Date) {
        present = value
        update(now: now)
    }

    public func warns(now: Date) -> Bool {
        guard let warnTime else { return false }
        return now >= warnTime
    }

    /// The time at which the warning starts, or nil when no warning comes without a new input.
    public var warnTime: Date? {
        absentSince?.addingTimeInterval(Self.grace)
    }

    private mutating func update(now: Date) {
        if onEdge && present == false {
            if absentSince == nil { absentSince = now }
        } else {
            absentSince = nil
        }
    }
}
