import Testing
@testable import LedgeCore

@Suite struct PageIndicatorTests {
    private func names(_ count: Int) -> [String] { (1...count).map { "Page \($0)" } }

    // Checks that one page or no page shows no pill.
    @Test func nilForOnePage() {
        #expect(PageIndicator.content(pageNames: ["A"], current: 0) == nil)
        #expect(PageIndicator.content(pageNames: [], current: 0) == nil)
    }

    // Checks that an index outside the pages shows no pill.
    @Test func nilForBadIndex() {
        #expect(PageIndicator.content(pageNames: ["A", "B"], current: 2) == nil)
        #expect(PageIndicator.content(pageNames: ["A", "B"], current: -1) == nil)
    }

    // Checks that two pages give two dots and the name of the current page.
    @Test func dotsForTwoPages() {
        let content = PageIndicator.content(pageNames: ["Work", "Home"], current: 1)
        #expect(content == PageIndicatorContent(marks: .dots(count: 2, current: 1), name: "Home"))
    }

    // Checks that 10 pages still give dots.
    @Test func dotsUpToTen() {
        #expect(PageIndicator.content(pageNames: names(10), current: 9)?.marks == .dots(count: 10, current: 9))
    }

    // Checks that 11 or more pages give the text "3 / 12" in place of dots.
    @Test func countAboveTen() {
        #expect(PageIndicator.content(pageNames: names(12), current: 2)?.marks == .count("3 / 12"))
        #expect(PageIndicator.content(pageNames: names(11), current: 10)?.marks == .count("11 / 11"))
    }

    // Checks that a name of 60 characters is cut to the first 40 characters.
    @Test func nameIsCut() {
        let long = String(repeating: "abcdef", count: 10)
        let content = PageIndicator.content(pageNames: [long, "B"], current: 0)
        #expect(content?.name == String(long.prefix(40)))
    }
}
