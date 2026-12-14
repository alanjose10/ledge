import CoreGraphics
import Foundation
import Testing
@testable import LedgeCore

@Suite struct PointerPagerTests {
    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    // Checks that a drag inside the slop is dropped and the mouse-up passes as a click.
    @Test func shortDragDropsAndUpPasses() {
        var pager = PointerPager()
        #expect(pager.mouseDown(at: pt(100, 100), unit: 1, onDragTarget: false, time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(105, 100), time: 0) == .drop)
        #expect(pager.mouseUp(at: pt(105, 100)) == .pass)
    }

    // Checks that a horizontal drag past the slop cancels the press and drops the next drag events.
    @Test func horizontalDragCancelsAndDrops() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        let first = pager.mouseDragged(to: pt(489, 100), time: 0)
        #expect(first.forward == false)
        #expect(first.cancelPress == true)
        #expect(pager.mouseDragged(to: pt(300, 100), time: 0) == .drop)
    }

    // Checks that a long drag to the left gives the next page and drops the mouse-up.
    @Test func leftSwipeGivesNext() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        _ = pager.mouseDragged(to: pt(489, 100), time: 0)
        let up = pager.mouseUp(at: pt(380, 100))
        #expect(up.forward == false)
        #expect(up.page == .next)
    }

    // Checks that a long drag to the right gives the previous page.
    @Test func rightSwipeGivesPrevious() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(100, 100), unit: 1, onDragTarget: false, time: 0)
        _ = pager.mouseDragged(to: pt(111, 100), time: 0)
        let up = pager.mouseUp(at: pt(220, 100))
        #expect(up.forward == false)
        #expect(up.page == .previous)
    }

    // Checks that a drag of 119 points changes no page, and the mouse-up is still dropped.
    @Test func shortSwipeChangesNothing() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        _ = pager.mouseDragged(to: pt(489, 100), time: 0)
        let up = pager.mouseUp(at: pt(381, 100))
        #expect(up.forward == false)
        #expect(up.page == nil)
    }

    // Checks that a vertical drag passes each event, also when it later moves far sideways.
    @Test func verticalDragPasses() {
        var pager = PointerPager()
        #expect(pager.mouseDown(at: pt(100, 100), unit: 1, onDragTarget: false, time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(100, 120), time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(300, 125), time: 0) == .pass)
        #expect(pager.mouseUp(at: pt(300, 125)) == .pass)
    }

    // Checks that a drag past the slop at 0.49 s still swipes, and at 0.5 s it passes with no page.
    @Test func holdLocksTheDrag() {
        var early = PointerPager()
        _ = early.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 10)
        #expect(early.mouseDragged(to: pt(489, 100), time: 10.49).cancelPress == true)
        #expect(early.mouseUp(at: pt(380, 100)).page == .next)

        var held = PointerPager()
        _ = held.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 10)
        #expect(held.mouseDragged(to: pt(489, 100), time: 10.5) == .pass)
        #expect(held.mouseDragged(to: pt(300, 100), time: 10.6) == .pass)
        #expect(held.mouseUp(at: pt(300, 100)) == .pass)
    }

    // Checks that a drag of exactly 10 points does not decide the axis, and its mouse-up passes.
    @Test func slopBoundaryDoesNotDecide() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        #expect(pager.mouseDragged(to: pt(490, 100), time: 0) == .drop)
        #expect(pager.mouseUp(at: pt(490, 100)) == .pass)
    }

    // Checks that a drag to (15, 10) from the start is horizontal, because 15 is 1.5 times 10.
    @Test func exactAxisRatioIsHorizontal() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        let d = pager.mouseDragged(to: pt(485, 110), time: 0)
        #expect(d.forward == false)
        #expect(d.cancelPress == true)
    }

    // Checks that a scroll with dx equal to 1.5 times dy is horizontal.
    @Test func exactScrollRatioIsHorizontal() {
        var pager = PointerPager()
        let d = pager.scroll(ScrollSample(dx: -15, dy: 10, precise: true, phase: .changed, momentum: false, time: 0))
        #expect(d.forward == false)
    }

    // Checks that a slow line wheel with a fraction delta of -0.1 gives the next page.
    @Test func fractionalLineWheelPages() {
        var pager = PointerPager()
        #expect(pager.scroll(wheel(-0.1, at: 0)).page == .next)
    }

    // Checks that a diagonal drag under the axis ratio counts as vertical.
    @Test func diagonalUnderRatioIsVertical() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(100, 100), unit: 1, onDragTarget: false, time: 0)
        #expect(pager.mouseDragged(to: pt(114, 110), time: 0) == .pass)
    }

    // Checks that a drag that starts on a drag target, such as a slider, always passes.
    @Test func sliderDragPasses() {
        var pager = PointerPager()
        #expect(pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: true, time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(300, 100), time: 0) == .pass)
        #expect(pager.mouseUp(at: pt(300, 100)) == .pass)
    }

    // Checks that a fast flick with no drag sample gives the cancel and the page at the mouse-up.
    @Test func fastFlickWithNoDragSample() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        let up = pager.mouseUp(at: pt(370, 100))
        #expect(up.forward == false)
        #expect(up.cancelPress == true)
        #expect(up.page == .next)
    }

    // Checks that the slop and the distance scale with the unit.
    @Test func distanceScalesWithUnit() {
        var half = PointerPager()
        _ = half.mouseDown(at: pt(500, 100), unit: 0.5, onDragTarget: false, time: 0)
        #expect(half.mouseDragged(to: pt(494, 100), time: 0).cancelPress == true)
        #expect(half.mouseUp(at: pt(439, 100)).page == .next)

        var whole = PointerPager()
        _ = whole.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        #expect(whole.mouseDragged(to: pt(494, 100), time: 0) == .drop)
        let up = whole.mouseUp(at: pt(439, 100))
        #expect(up.forward == false)
        #expect(up.cancelPress == true)
        #expect(up.page == nil)
    }

    // Checks that a new mouse-down clears the state of an earlier swipe.
    @Test func newDownResetsState() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        _ = pager.mouseDragged(to: pt(489, 100), time: 0)
        _ = pager.mouseDown(at: pt(200, 200), unit: 1, onDragTarget: false, time: 0)
        #expect(pager.mouseUp(at: pt(200, 200)) == .pass)
    }

    // Checks that only event numbers at or above the base count as touch events.
    @Test func touchEventNumbersPass() {
        #expect(TouchEventNumbers.isTouch(TouchEventNumbers.base))
        #expect(TouchEventNumbers.isTouch(TouchEventNumbers.base + 5))
        #expect(!TouchEventNumbers.isTouch(TouchEventNumbers.base - 1))
        #expect(!TouchEventNumbers.isTouch(0))
    }

    private func trackpad(_ dx: CGFloat, _ dy: CGFloat = 0, _ phase: ScrollGesturePhase, momentum: Bool = false, time: TimeInterval = 0) -> ScrollSample {
        ScrollSample(dx: dx, dy: dy, precise: true, phase: phase, momentum: momentum, time: time)
    }

    private func wheel(_ dx: CGFloat, at time: TimeInterval, precise: Bool = false) -> ScrollSample {
        ScrollSample(dx: dx, dy: 0, precise: precise, phase: .none, momentum: false, time: time)
    }

    // Checks that a trackpad swipe to the left gives one next page, at the 6th changed event.
    @Test func trackpadSwipeChangesOnePage() {
        var pager = PointerPager()
        #expect(pager.scroll(trackpad(0, 0, .began)) == .pass)
        var pages: [Int: PageTarget] = [:]
        for i in 1...10 {
            let d = pager.scroll(trackpad(-10, 0, .changed))
            #expect(d.forward == false)
            if let page = d.page { pages[i] = page }
        }
        #expect(pages == [6: .next])
        #expect(pager.scroll(trackpad(0, 0, .ended)) == .pass)
    }

    // Checks that a trackpad swipe to the right gives the previous page at the 6th changed event.
    @Test func trackpadRightGivesPrevious() {
        var pager = PointerPager()
        _ = pager.scroll(trackpad(0, 0, .began))
        var pages: [Int: PageTarget] = [:]
        for i in 1...7 {
            if let page = pager.scroll(trackpad(10, 0, .changed)).page { pages[i] = page }
        }
        #expect(pages == [6: .previous])
    }

    // Checks that momentum events after a swipe are dropped and give no page.
    @Test func momentumAfterSwipeDropsWithNoPage() {
        var pager = PointerPager()
        _ = pager.scroll(trackpad(0, 0, .began))
        for _ in 1...10 { _ = pager.scroll(trackpad(-10, 0, .changed)) }
        _ = pager.scroll(trackpad(0, 0, .ended))
        for _ in 1...5 {
            #expect(pager.scroll(trackpad(-20, 0, .none, momentum: true)) == .drop)
        }
    }

    // Checks that a vertical scroll with small sideways drift passes each event and gives no page.
    @Test func verticalScrollPasses() {
        var pager = PointerPager()
        #expect(pager.scroll(trackpad(0, 0, .began)) == .pass)
        for _ in 1...5 { #expect(pager.scroll(trackpad(2, -15, .changed)) == .pass) }
        #expect(pager.scroll(trackpad(0, 0, .ended)) == .pass)
    }

    // Checks that a delta of (4, 3) is below the axis ratio and passes.
    @Test func noisyVerticalGesturePasses() {
        var pager = PointerPager()
        #expect(pager.scroll(trackpad(4, 3, .changed)) == .pass)
    }

    // Checks that one wheel step to the left gives the next page and is dropped.
    @Test func wheelStepChangesPage() {
        var pager = PointerPager()
        let d = pager.scroll(wheel(-1, at: 0))
        #expect(d.forward == false)
        #expect(d.page == .next)
    }

    // Checks that a fast wheel burst gives only one page.
    @Test func wheelBurstChangesOnePage() {
        var pager = PointerPager()
        var count = 0
        for i in 0..<20 {
            if pager.scroll(wheel(-1, at: Double(i) * 0.1)).page != nil { count += 1 }
        }
        #expect(count == 1)
    }

    // Checks that a pause over 0.3 s starts a new wheel gesture, and a pause of 0.29 s does not.
    @Test func wheelPauseStartsNewGesture() {
        var pager = PointerPager()
        #expect(pager.scroll(wheel(-1, at: 0)).page == .next)
        #expect(pager.scroll(wheel(-1, at: 0.31)).page == .next)
        var other = PointerPager()
        #expect(other.scroll(wheel(-1, at: 0)).page == .next)
        #expect(other.scroll(wheel(-1, at: 0.29)).page == nil)
    }

    // Checks that a smooth wheel with precise deltas needs 60 points before it pages.
    @Test func smoothWheelUsesPreciseLimit() {
        var pager = PointerPager()
        #expect(pager.scroll(wheel(-20, at: 0, precise: true)).page == nil)
        #expect(pager.scroll(wheel(-20, at: 0.05, precise: true)).page == nil)
        #expect(pager.scroll(wheel(-20, at: 0.10, precise: true)).page == .next)
    }

    // Checks that a wheel step to the right gives the previous page.
    @Test func wheelRightGivesPrevious() {
        var pager = PointerPager()
        #expect(pager.scroll(wheel(1, at: 0)).page == .previous)
    }

    // Checks that a changed event with no began event still opens a gesture and pages once.
    @Test func lostBeganStillPagesOnce() {
        var pager = PointerPager()
        var count = 0
        for _ in 0..<10 where pager.scroll(trackpad(-10, 0, .changed)).page != nil { count += 1 }
        #expect(count == 1)
    }

    // Checks that a scroll does not change a drag in progress.
    @Test func scrollKeepsDragState() {
        var pager = PointerPager()
        _ = pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, time: 0)
        _ = pager.mouseDragged(to: pt(489, 100), time: 0)
        _ = pager.scroll(wheel(-1, at: 0))
        #expect(pager.mouseUp(at: pt(380, 100)).page == .next)
    }

    // MARK: Side-scroll targets

    // Checks that a long horizontal drag that starts on a side-scroll target passes each event and gives no page.
    @Test func sideScrollDragPasses() {
        var pager = PointerPager()
        #expect(pager.mouseDown(at: pt(500, 100), unit: 1, onDragTarget: false, onSideScrollTarget: true, time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(505, 100), time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(489, 100), time: 0) == .pass)
        #expect(pager.mouseDragged(to: pt(300, 100), time: 0) == .pass)
        #expect(pager.mouseUp(at: pt(300, 100)) == .pass)
    }

    private func over(_ sample: ScrollSample) -> ScrollSample {
        var sample = sample
        sample.overSideScroll = true
        return sample
    }

    // Checks that a trackpad swipe that starts over a side-scroll target passes, with its momentum, and gives no page.
    @Test func trackpadStartedOverSideScrollPasses() {
        var pager = PointerPager()
        #expect(pager.scroll(over(trackpad(0, 0, .began))) == .pass)
        // The pointer leaves the tile: the decision of the start stays.
        for _ in 1...10 { #expect(pager.scroll(trackpad(-10, 0, .changed)) == .pass) }
        #expect(pager.scroll(trackpad(0, 0, .ended)) == .pass)
        for _ in 1...5 { #expect(pager.scroll(trackpad(-20, 0, .none, momentum: true)) == .pass) }
    }

    // Checks that a trackpad swipe that starts outside a side-scroll target pages once, also when it moves over the tile.
    @Test func trackpadStartedOutsideStillPages() {
        var pager = PointerPager()
        _ = pager.scroll(trackpad(0, 0, .began))
        var pages: [Int: PageTarget] = [:]
        for i in 1...10 {
            let d = pager.scroll(over(trackpad(-10, 0, .changed)))
            #expect(d.forward == false)
            if let page = d.page { pages[i] = page }
        }
        #expect(pages == [6: .next])
        _ = pager.scroll(over(trackpad(0, 0, .ended)))
        #expect(pager.scroll(over(trackpad(-20, 0, .none, momentum: true))) == .drop)
    }

    // Checks that the next gesture decides again: a swipe outside the tile after a swipe on it pages.
    @Test func nextGestureDecidesAgain() {
        var pager = PointerPager()
        _ = pager.scroll(over(trackpad(0, 0, .began)))
        for _ in 1...10 { _ = pager.scroll(trackpad(-10, 0, .changed)) }
        _ = pager.scroll(trackpad(0, 0, .ended))
        _ = pager.scroll(trackpad(0, 0, .began))
        var pages: [PageTarget] = []
        for _ in 1...10 { if let page = pager.scroll(trackpad(-10, 0, .changed)).page { pages.append(page) } }
        #expect(pages == [.next])
    }

    // Checks that a wheel burst that starts over a side-scroll target passes, and a burst after a 0.31 s pause outside pages.
    @Test func wheelStartedOverSideScrollPasses() {
        var pager = PointerPager()
        #expect(pager.scroll(over(wheel(-1, at: 0))) == .pass)
        #expect(pager.scroll(wheel(-1, at: 0.29)) == .pass)
        let outside = pager.scroll(wheel(-1, at: 0.6))
        #expect(outside.forward == false)
        #expect(outside.page == .next)
    }
}
