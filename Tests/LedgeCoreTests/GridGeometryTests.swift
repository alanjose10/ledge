import Foundation
import Testing
@testable import LedgeCore

@Suite struct GridGeometryTests {
    let grid = GridSize.required

    // At each edge, the menu stays inside the canvas and leaves the timer visible.
    @Test func timerMenuAtEdges() {
        for size in [CGSize(width: 2560, height: 720), CGSize(width: 1280, height: 360), CGSize(width: 1920, height: 1080)] {
            let metrics = GridMetrics(container: size, grid: grid)
            for x in 0...30 {
                for y in 0...7 {
                    let frame = GridFrame(x: x, y: y, w: 2, h: 2)
                    let tile = metrics.rect(for: frame)
                    let menu = metrics.timerMenuRect(beside: frame)
                    #expect(metrics.canvas.contains(menu))
                    #expect(!tile.intersects(menu))
                    #expect(menu.minY <= tile.midY && menu.maxY >= tile.midY)
                    #expect(menu.width >= 280 * metrics.unit)
                    #expect(menu.height >= 360 * metrics.unit)
                }
            }
        }
    }

    // Checks that the native 2560x720 container gives unit 1, square 80 px cells and the inset widget rect.
    @Test func nativeCanvas() {
        let m = GridMetrics(container: CGSize(width: 2560, height: 720), grid: grid)
        #expect(m.canvas == CGRect(x: 0, y: 0, width: 2560, height: 720))
        #expect(m.cell == CGSize(width: 80, height: 80))
        #expect(m.unit == 1)
        #expect(m.rect(for: GridFrame(x: 6, y: 0, w: 10, h: 4)) == CGRect(x: 484, y: 4, width: 792, height: 312))
    }

    // Checks that a half-size simulator container halves unit and cell, and the cell stays square.
    @Test func simulatorCanvas() {
        let m = GridMetrics(container: CGSize(width: 1280, height: 360), grid: grid)
        #expect(m.unit == 0.5)
        #expect(m.cell == CGSize(width: 40, height: 40))
    }

    // Checks that a 16:9 container gets a centered 32:9 canvas with bars above and below.
    @Test func letterboxOn16by9() {
        let m = GridMetrics(container: CGSize(width: 1920, height: 1080), grid: grid)
        #expect(m.canvas == CGRect(x: 0, y: 270, width: 1920, height: 540))
        #expect(m.unit == 0.75)
    }

    // Checks that a tall container gets a full-width canvas centered vertically.
    @Test func pillarboxOnTallContainer() {
        let m = GridMetrics(container: CGSize(width: 720, height: 2560), grid: grid)
        #expect(m.canvas.width == 720)
        #expect(m.canvas.height == 202.5)
        #expect(m.canvas.midY == 1280)
    }

    // Checks that a zero container gives zero metrics without NaN or a trap.
    @Test func zeroContainerGivesZeroMetrics() {
        let m = GridMetrics(container: .zero, grid: grid)
        #expect(m.unit == 0)
        #expect(m.canvas == .zero)
        #expect(m.cell == .zero)
        let r = m.rect(for: GridFrame(x: 1, y: 1, w: 2, h: 2))
        #expect(!r.origin.x.isNaN && !r.origin.y.isNaN && !r.width.isNaN && !r.height.isNaN)
        #expect(!r.isInfinite)
    }

    // Checks that a grid with a zero dimension gives zero cells without NaN or infinity.
    @Test func zeroGridGivesZeroCell() {
        let m = GridMetrics(container: CGSize(width: 2560, height: 720), grid: GridSize(columns: 0, rows: 9))
        #expect(m.cell == .zero)
        let r = m.rect(for: GridFrame(x: 0, y: 0, w: 1, h: 1))
        #expect(!r.width.isNaN && !r.height.isNaN && !r.isInfinite)
    }
}
