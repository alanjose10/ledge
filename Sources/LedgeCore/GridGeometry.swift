import CoreGraphics
import Foundation

public struct GridMetrics: Sendable, Equatable {
    /// The 32:9 canvas inside the container, origin top left.
    public let canvas: CGRect
    public let cell: CGSize
    /// `canvas.height / 720`. All widget sizes are multiples of it.
    public let unit: CGFloat
    public let grid: GridSize

    public init(container: CGSize, grid: GridSize) {
        self.grid = grid
        // A non-positive container gives scale 0, so the canvas, the unit and the cell are all zero.
        let scale = max(0, min(container.width / 32, container.height / 9))
        let size = CGSize(width: 32 * scale, height: 9 * scale)
        canvas = CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height)
        unit = size.height / 720
        if grid.columns > 0, grid.rows > 0 {
            cell = CGSize(
                width: size.width / CGFloat(grid.columns),
                height: size.height / CGFloat(grid.rows))
        } else {
            cell = .zero
        }
    }

    /// The widget rectangle in container coordinates, inset by 4 × unit on each side.
    public func rect(for frame: GridFrame) -> CGRect {
        let inset = 4 * unit
        return CGRect(
            x: canvas.minX + CGFloat(frame.x) * cell.width + inset,
            y: canvas.minY + CGFloat(frame.y) * cell.height + inset,
            width: CGFloat(frame.w) * cell.width - 2 * inset,
            height: CGFloat(frame.h) * cell.height - 2 * inset)
    }

    // Keep the menu clear of the finger, even at the four corners of the Edge.
    public func timerMenuRect(beside frame: GridFrame) -> CGRect {
        let tile = rect(for: frame)
        let gap = 12 * unit
        let width = 312 * unit
        let height = 404 * unit
        let right = tile.maxX + gap
        let x = right + width <= canvas.maxX - gap ? right : tile.minX - gap - width
        let y = min(max(tile.midY - height / 2, canvas.minY + gap), canvas.maxY - gap - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
