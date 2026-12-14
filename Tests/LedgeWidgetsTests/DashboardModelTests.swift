import Testing
import LedgeCore
@testable import LedgeWidgets

private func layout(pages names: [String]) -> ValidatedLayout {
    ValidatedLayout(
        grid: GridSize(columns: 16, rows: 4),
        pages: names.map { ValidatedPage(name: $0, widgets: []) })
}

private func throwsFailed(_ body: () throws -> Void) -> Bool {
    do {
        try body()
        return false
    } catch ActionError.failed {
        return true
    } catch {
        return false
    }
}

@MainActor @Suite struct DashboardModelTests {
    // Next and previous wrap around at both ends.
    @Test func nextAndPreviousWrap() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        #expect(model.pageIndex == 0)
        try model.switchPage(.next)
        #expect(model.pageIndex == 1)
        try model.switchPage(.next)
        #expect(model.pageIndex == 2)
        try model.switchPage(.next)
        #expect(model.pageIndex == 0)
        try model.switchPage(.previous)
        #expect(model.pageIndex == 2)
    }

    // A name and an index each select the matching page.
    @Test func selectsByNameAndIndex() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.name("C"))
        #expect(model.pageIndex == 2)
        try model.switchPage(.index(1))
        #expect(model.pageIndex == 1)
    }

    // An unknown name or an index out of range throws failed and keeps the page.
    @Test func unknownPageThrows() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.index(1))
        #expect(throwsFailed { try model.switchPage(.name("Z")) })
        #expect(model.pageIndex == 1)
        #expect(throwsFailed { try model.switchPage(.index(9)) })
        #expect(model.pageIndex == 1)
        #expect(throwsFailed { try model.switchPage(.index(-1)) })
        #expect(model.pageIndex == 1)
    }

    // With two pages of the same name, the name selects the first one, and a reload keeps the current one.
    @Test func duplicateNamesSelectFirst() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "B"]), error: nil)
        try model.switchPage(.name("B"))
        #expect(model.pageIndex == 1)
        try model.switchPage(.index(2))
        model.apply(layout: layout(pages: ["A", "B", "B"]), error: nil)
        #expect(model.pageIndex == 2)
    }

    // A reload keeps the current page by name when the page moves.
    @Test func reloadKeepsPageByName() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.name("B"))
        model.apply(layout: layout(pages: ["B", "A"]), error: nil)
        #expect(model.pageIndex == 0)
        #expect(model.pageNames[model.pageIndex] == "B")
    }

    // A reload selects page 0 when the current page name is gone.
    @Test func reloadFallsBackToFirstPage() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.name("C"))
        model.apply(layout: layout(pages: ["A", "B"]), error: nil)
        #expect(model.pageIndex == 0)
    }

    // An error keeps the last good layout and sets the error message.
    @Test func errorKeepsLayout() {
        let model = DashboardModel()
        let good = layout(pages: ["A", "B"])
        model.apply(layout: good, error: nil)
        #expect(model.layoutError == nil)
        model.apply(layout: good, error: .noPages)
        #expect(model.layout == good)
        #expect(model.layoutError == LayoutFileError.noPages.message)
        model.apply(layout: nil, error: .invalidGrid)
        #expect(model.layout == good)
        #expect(model.layoutError == LayoutFileError.invalidGrid.message)
        #expect(model.pageNames == ["A", "B"])
    }

    // A nil layout with no error clears the layout and selects page 0.
    @Test func clearLayoutResetsPage() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.index(2))
        model.apply(layout: nil, error: nil)
        #expect(model.pageIndex == 0)
        #expect(model.layout == nil)
    }

    // With no layout, a page switch throws failed.
    @Test func noLayoutThrowsOnSwitch() {
        let model = DashboardModel()
        #expect(model.layout == nil)
        #expect(model.pageIndex == 0)
        #expect(model.pageNames.isEmpty)
        #expect(throwsFailed { try model.switchPage(.next) })
        #expect(throwsFailed { try model.switchPage(.previous) })
        #expect(throwsFailed { try model.switchPage(.name("A")) })
        #expect(throwsFailed { try model.switchPage(.index(0)) })
    }
    // A switch to a different page calls the page callback with the new index; a switch to the same page does not.
    @Test func pageChangeCallback() throws {
        let model = DashboardModel()
        var calls: [Int] = []
        model.onPageChange = { calls.append($0) }
        model.apply(layout: layout(pages: ["A", "B"]), error: nil)
        try model.switchPage(.next)
        #expect(calls == [1])
        let single = DashboardModel()
        var singleCalls: [Int] = []
        single.onPageChange = { singleCalls.append($0) }
        single.apply(layout: layout(pages: ["A"]), error: nil)
        try single.switchPage(.next)
        #expect(singleCalls.isEmpty)
    }

    // A reload that moves the page to the first page calls the page callback.
    @Test func reloadPageChangeCallback() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.name("C"))
        var calls: [Int] = []
        model.onPageChange = { calls.append($0) }
        model.apply(layout: layout(pages: ["A", "B"]), error: nil)
        #expect(calls == [0])
        model.apply(layout: layout(pages: ["A", "B"]), error: nil)
        #expect(calls == [0])
    }

    // Each switch records the direction of its target, also at the wrap.
    @Test func switchRecordsTheDirection() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.next)
        #expect(model.slideDirection == .forward)
        try model.switchPage(.index(0))
        #expect(model.slideDirection == .backward)
        try model.switchPage(.previous)
        #expect(model.pageIndex == 2)
        #expect(model.slideDirection == .backward)
        try model.switchPage(.next)
        #expect(model.pageIndex == 0)
        #expect(model.slideDirection == .forward)
        try model.switchPage(.name("C"))
        #expect(model.slideDirection == .forward)
    }

    // The direction is set before `pageIndex` changes, so the page callback reads the new direction.
    @Test func directionIsSetBeforeThePageCallback() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.next)
        #expect(model.slideDirection == .forward)
        var seen: [SlideDirection?] = []
        model.onPageChange = { _ in seen.append(model.slideDirection) }
        try model.switchPage(.previous)
        #expect(seen == [.backward])
    }

    // A reload that changes the page records no direction.
    @Test func reloadRecordsNoDirection() throws {
        let model = DashboardModel()
        model.apply(layout: layout(pages: ["A", "B", "C"]), error: nil)
        try model.switchPage(.next)
        #expect(model.slideDirection == .forward)
        model.apply(layout: layout(pages: ["X", "Y"]), error: nil)
        #expect(model.pageIndex == 0)
        #expect(model.slideDirection == nil)
    }
}
