import CoreGraphics
import Foundation

public struct TouchSample: Sendable, Equatable {
    public var down: Bool
    /// Fraction from 0 to 1, left to right.
    public var x: Double
    /// Fraction from 0 to 1, top to bottom.
    public var y: Double
    /// System uptime in seconds.
    public var time: TimeInterval

    public init(down: Bool, x: Double, y: Double, time: TimeInterval) {
        self.down = down
        self.x = x
        self.y = y
        self.time = time
    }
}

public enum TouchReport {
    public static let reportID: UInt8 = 0x07
    static let length = 7
    static let maxX = 16383.0
    static let maxY = 9599.0

    public static func parse(_ bytes: [UInt8], time: TimeInterval) -> TouchSample? {
        guard bytes.count >= length, bytes[0] == reportID else { return nil }
        let rawX = Double(UInt16(bytes[2]) | UInt16(bytes[3]) << 8)
        let rawY = Double(UInt16(bytes[4]) | UInt16(bytes[5]) << 8)
        // The device can report a value just above its logical maximum (the spike saw Y = 9600).
        return TouchSample(
            down: bytes[1] & 0x01 != 0,
            x: min(rawX / maxX, 1),
            y: min(rawY / maxY, 1),
            time: time)
    }
}

public enum TouchMapping {
    public static func point(_ sample: TouchSample, screenSize: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(sample.x * screenSize.width, 0), max(screenSize.width - 1, 0)),
            y: min(max(sample.y * screenSize.height, 0), max(screenSize.height - 1, 0)))
    }

    /// Turns a point with a top-left origin into window coordinates, which have a bottom-left origin.
    public static func windowPoint(_ point: CGPoint, height: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: height - point.y)
    }

    /// Turns a point on a screen, with a top-left origin, into a global Quartz point.
    /// `screenFrame` is in AppKit global coordinates, and `primaryHeight` is the height of the primary display.
    public static func quartzPoint(_ point: CGPoint, screenFrame: CGRect, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: screenFrame.minX + point.x, y: primaryHeight - screenFrame.maxY + point.y)
    }
}
