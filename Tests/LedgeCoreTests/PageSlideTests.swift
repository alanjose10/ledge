import Testing
@testable import LedgeCore

@Suite struct PageSlideTests {
    private func afterForward() -> PageSlide {
        var s = PageSlide(current: 0)
        _ = s.change(to: 1, direction: .forward)
        return s
    }

    // .next and .previous give their direction, also at the wrap.
    @Test func nextAndPreviousGiveTheirDirection() {
        #expect(PageSlide.direction(from: 0, to: 1, target: .next) == .forward)
        #expect(PageSlide.direction(from: 2, to: 0, target: .next) == .forward)
        #expect(PageSlide.direction(from: 0, to: 2, target: .previous) == .backward)
        #expect(PageSlide.direction(from: 1, to: 0, target: .previous) == .backward)
    }

    // .index and .name use the page order.
    @Test func indexAndNameUsePageOrder() {
        #expect(PageSlide.direction(from: 0, to: 2, target: .index(2)) == .forward)
        #expect(PageSlide.direction(from: 2, to: 0, target: .index(0)) == .backward)
        #expect(PageSlide.direction(from: 2, to: 1, target: .name("B")) == .backward)
    }

    // The same index gives no slide, also for .next on a one-page layout.
    @Test func sameIndexGivesNoDirection() {
        #expect(PageSlide.direction(from: 0, to: 0, target: .next) == nil)
    }

    // A forward slide puts the new page at the right edge and sends the old page to the left.
    @Test func forwardSlide() {
        var s = PageSlide(current: 0)
        #expect(s.targets == [0: 0])
        #expect(s.change(to: 1, direction: .forward) == [1: 1])
        #expect(s.current == 1)
        #expect(s.leaving == 0)
        #expect(s.targets == [1: 0, 0: -1])
    }

    // The end of the slide removes the old page.
    @Test func endRemovesTheOldPage() {
        var s = afterForward()
        s.end(token: s.token)
        #expect(s.leaving == nil)
        #expect(s.targets == [1: 0])
    }

    // A late end from an earlier slide does nothing.
    @Test func staleEndIsIgnored() {
        var s = afterForward()
        let first = s.token
        _ = s.change(to: 2, direction: .forward)
        s.end(token: first)
        #expect(s.leaving == 1)
        #expect(s.targets == [2: 0, 1: -1])
    }

    // A second forward change sends the page that came in out, and the first old page goes away.
    @Test func secondForwardChange() {
        var s = afterForward()
        #expect(s.change(to: 2, direction: .forward) == [2: 1])
        #expect(s.leaving == 1)
        #expect(s.targets == [2: 0, 1: -1])
    }

    // A reversed change brings the old page back from where it is, with no jump.
    @Test func reversedChangeContinues() {
        var s = afterForward()
        #expect(s.change(to: 0, direction: .backward) == [:])
        #expect(s.current == 0)
        #expect(s.leaving == 1)
        #expect(s.targets == [0: 0, 1: 1])
    }

    // Two .next changes on two pages make the first page jump to the right edge.
    @Test func doubleNextOnTwoPagesJumps() {
        var s = afterForward()
        #expect(s.change(to: 0, direction: .forward) == [0: 1])
        #expect(s.leaving == 1)
        #expect(s.targets == [0: 0, 1: -1])
    }

    // A change with no direction ends the slide at once.
    @Test func reloadDuringSlideEndsIt() {
        var s = afterForward()
        #expect(s.change(to: 2, direction: nil) == [:])
        #expect(s.current == 2)
        #expect(s.leaving == nil)
        #expect(s.targets == [2: 0])
    }

    // A change to the page that shows now does nothing.
    @Test func changeToCurrentPageDoesNothing() {
        var s = afterForward()
        let before = s
        #expect(s.change(to: 1, direction: .forward) == [:])
        #expect(s == before)
    }

    // A third change in a row to the first page starts a new entry, because that page is not in the slide.
    @Test func thirdChangeBackToFirstPageEntersFromTheSide() {
        var s = PageSlide(current: 0)
        _ = s.change(to: 1, direction: .forward)
        _ = s.change(to: 2, direction: .forward)
        #expect(s.change(to: 0, direction: .forward) == [0: 1])
        #expect(s.current == 0)
        #expect(s.leaving == 2)
        #expect(s.targets == [0: 0, 2: -1])
    }
}
