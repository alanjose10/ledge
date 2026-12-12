import Testing
@testable import LedgeCore

@Suite struct WebTilePlacementTests {
    private func inWindow() -> WebTilePlacement {
        var placement = WebTilePlacement()
        _ = placement.open()
        return placement
    }

    // Checks that a new placement has the web view in the tile.
    @Test func startsInTile() {
        #expect(WebTilePlacement().state == .inTile)
    }

    // Checks that the first open moves the web view from the tile into the window.
    @Test func openFromTileMovesToWindow() {
        var placement = WebTilePlacement()
        #expect(placement.open() == .moveToWindow)
        #expect(placement.state == .inWindow)
    }

    // Checks that a second open of the same tile only brings its window to the front.
    @Test func secondOpenBringsWindowToFront() {
        var placement = inWindow()
        #expect(placement.open() == .bringWindowToFront)
        #expect(placement.state == .inWindow)
    }

    // Checks that a tap on the placeholder asks for the window close, the close then gives the in-tile state, and a tap on a tile with its view does nothing.
    @Test func tapOnTileReturnsTheViewOnlyWhenMoved() {
        var moved = inWindow()
        #expect(moved.tapOnTile() == .closeWindowForReturn)
        #expect(moved.windowClosed() == .moveToTile)
        #expect(moved.state == .inTile)
        var home = WebTilePlacement()
        #expect(home.tapOnTile() == nil)
        #expect(home.state == .inTile)
    }

    // Checks that the close of the window moves the same web view back into the tile.
    @Test func windowCloseMovesBackToTile() {
        var placement = inWindow()
        #expect(placement.windowClosed() == .moveToTile)
        #expect(placement.state == .inTile)
        #expect(placement.open() == .moveToWindow)
    }

    // Checks that a window close with no open window, or a second close, moves nothing.
    @Test func closeWithoutWindowDoesNothing() {
        var placement = WebTilePlacement()
        #expect(placement.windowClosed() == nil)
        var moved = inWindow()
        _ = moved.windowClosed()
        #expect(moved.windowClosed() == nil)
        #expect(moved.state == .inTile)
    }

    // Checks that a drop of a moved view closes the window, and the close then does not move the view back.
    @Test func dropWhileMovedClosesWindowWithoutMoveBack() {
        var placement = inWindow()
        #expect(placement.drop() == .closeWindow)
        #expect(placement.state == .closed)
        #expect(placement.windowClosed() == nil)
        #expect(placement.state == .closed)
    }

    // Checks that a drop of a view in its tile closes no window.
    @Test func dropInTileHasNoWindowToClose() {
        var placement = WebTilePlacement()
        #expect(placement.drop() == nil)
        #expect(placement.state == .closed)
    }

    // Checks that a dropped placement refuses each later event, so a dropped view never moves again.
    @Test func droppedPlacementRefusesEveryEvent() {
        var placement = inWindow()
        _ = placement.drop()
        #expect(placement.open() == nil)
        #expect(placement.tapOnTile() == nil)
        #expect(placement.drop() == nil)
        #expect(placement.state == .closed)
    }
}
