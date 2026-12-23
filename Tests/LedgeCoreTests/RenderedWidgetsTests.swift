import Testing
@testable import LedgeCore

@Suite struct RenderedWidgetsTests {
    private static let web = "core.web"

    private func placed(
        _ id: String, _ type: String, url: String = "https://music.youtube.com/", problem: WidgetProblem? = nil
    ) -> PlacedWidget {
        let config: JSONValue = type == Self.web ? .object(["url": .string(url), "autoplay": .bool(true)]) : .emptyObject
        return PlacedWidget(
            spec: WidgetSpec(id: id, type: type, frame: GridFrame(x: 0, y: 0, w: 4, h: 2), config: config),
            problem: problem)
    }

    private func layout(_ pages: [[PlacedWidget]]) -> ValidatedLayout {
        ValidatedLayout(
            grid: GridSize.required,
            pages: pages.enumerated().map { ValidatedPage(name: "p\($0.offset)", widgets: $0.element) })
    }

    private func keepsWeb(_ type: String) -> Bool { type == Self.web }

    // The current page shows all its widgets; another page gives only its kept widgets, and they do not show.
    @Test func otherPagesGiveOnlyKeptWidgetsHidden() {
        let main = [placed("music", Self.web), placed("pet", "claude.pet")]
        let other = [placed("docs", Self.web), placed("timer", "core.timer")]
        let rendered = layout([main, other]).renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb)
        #expect(rendered.map(\.widget.spec.id) == ["music", "docs", "timer"])
        #expect(rendered.map(\.shown) == [false, true, true])
        #expect(rendered.map(\.page) == [0, 1, 1])
    }

    // During a slide, each widget of the old page shows, also a widget that is not kept.
    @Test func oldPageShowsDuringSlide() {
        let pages = layout([[placed("music", Self.web), placed("pet", "claude.pet")], [placed("timer", "core.timer")]])
        let rendered = pages.renderedWidgets(pageIndex: 1, leavingPageIndex: 0, keepsLoaded: keepsWeb)
        #expect(rendered.map(\.widget.spec.id) == ["music", "pet", "timer"])
        #expect(rendered.map(\.shown) == [true, true, true])
        #expect(rendered.map(\.page) == [0, 0, 1])
    }

    // A kept web tile on a page that is not in the slide stays hidden.
    @Test func keptTileOnThirdPageStaysHidden() {
        let pages = layout([[placed("pet", "claude.pet")], [placed("timer", "core.timer")], [placed("docs", Self.web)]])
        let rendered = pages.renderedWidgets(pageIndex: 1, leavingPageIndex: 0, keepsLoaded: keepsWeb)
        let docs = rendered.first { $0.widget.spec.id == "docs" }
        #expect(docs?.shown == false)
        #expect(docs?.page == 2)
    }

    // A leaving page out of range, or equal to the current page, is ignored.
    @Test func leavingPageOutOfRangeIsIgnored() {
        let pages = layout([[placed("pet", "claude.pet")], [placed("timer", "core.timer")]])
        let expected = pages.renderedWidgets(pageIndex: 1, leavingPageIndex: nil, keepsLoaded: keepsWeb)
        for leaving in [5, -1, 1] {
            #expect(pages.renderedWidgets(pageIndex: 1, leavingPageIndex: leaving, keepsLoaded: keepsWeb) == expected)
        }
    }

    // A page change keeps a kept widget in the list with the same identity, so its view stays.
    @Test func pageChangeKeepsTheIdentityOfAKeptWidget() {
        let pages = layout([[placed("music", Self.web)], [placed("pet", "claude.pet")]])
        let onMain = pages.renderedWidgets(pageIndex: 0, keepsLoaded: keepsWeb)
        let onOther = pages.renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb)
        let music = { (list: [RenderedWidget]) in list.first { $0.widget.spec.id == "music" } }
        #expect(music(onMain)?.shown == true)
        #expect(music(onOther)?.shown == false)
        #expect(music(onMain)?.widget.viewIdentity == music(onOther)?.widget.viewIdentity)
    }

    // A widget that is not kept leaves the list when its page does not show, as before.
    @Test func widgetThatIsNotKeptIsNotLoadedOffPage() {
        let rendered = layout([[placed("pet", "claude.pet")], []]).renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb)
        #expect(rendered.isEmpty)
    }

    // A kept type with a problem shows only an error tile, so another page does not keep it.
    @Test func keptTypeWithAProblemIsNotLoadedOffPage() {
        let broken = placed("music", Self.web, problem: .overlaps("pet"))
        let pages = layout([[broken], []])
        #expect(pages.renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb).isEmpty)
        #expect(pages.renderedWidgets(pageIndex: 0, keepsLoaded: keepsWeb).map(\.shown) == [true])
    }

    // A page index out of range gives nothing, also for kept widgets.
    @Test func pageIndexOutOfRangeGivesNothing() {
        let pages = layout([[placed("music", Self.web)]])
        #expect(pages.renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb).isEmpty)
        #expect(pages.renderedWidgets(pageIndex: -1, keepsLoaded: keepsWeb).isEmpty)
    }

    // A layout reload removes a deleted tile, gives a new identity to a changed url, and keeps an unchanged tile.
    @Test func layoutReloadChangesOnlyTheIdentityOfChangedTiles() {
        let before = layout([[placed("music", Self.web), placed("radio", Self.web)], [placed("news", Self.web)]])
        let after = layout([[placed("music", Self.web)], [placed("news", Self.web, url: "https://example.com/")]])
        let old = Dictionary(uniqueKeysWithValues: before.renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb)
            .map { ($0.widget.spec.id, $0.widget.viewIdentity) })
        let new = Dictionary(uniqueKeysWithValues: after.renderedWidgets(pageIndex: 1, keepsLoaded: keepsWeb)
            .map { ($0.widget.spec.id, $0.widget.viewIdentity) })
        #expect(new["radio"] == nil)
        #expect(new["music"] != nil && new["music"] == old["music"])
        #expect(new["news"] != nil && new["news"] != old["news"])
    }

    // A change of the type or of any config value, for example autoplay, gives a new identity.
    @Test func identityFollowsTypeAndConfig() {
        let base = placed("music", Self.web)
        var noAutoplay = base
        noAutoplay.spec.config = .object(["url": .string("https://music.youtube.com/"), "autoplay": .bool(false)])
        var otherType = base
        otherType.spec.type = "claude.pet"
        #expect(base.viewIdentity == placed("music", Self.web).viewIdentity)
        #expect(base.viewIdentity != noAutoplay.viewIdentity)
        #expect(base.viewIdentity != otherType.viewIdentity)
        #expect(base.viewIdentity != placed("radio", Self.web).viewIdentity)
    }

    // A paused dashboard keeps only its web tiles, hidden, with the same identity. An unloaded one keeps nothing.
    @Test func idleKeepsOnlyHiddenWebTilesThenNothing() {
        let pages = layout([
            [placed("music", Self.web), placed("pet", "claude.pet"), placed("bad", Self.web, problem: .outOfBounds)],
            [placed("docs", Self.web), placed("timer", "core.timer")],
        ])
        let active = pages.renderedWidgets(pageIndex: 0, keepsLoaded: keepsWeb)
        let paused = pages.renderedWidgets(pageIndex: 0, leavingPageIndex: 1, activity: .paused, keepsLoaded: keepsWeb)
        #expect(paused.map(\.widget.spec.id) == ["music", "docs"])
        #expect(paused.allSatisfy { !$0.shown })
        #expect(paused.first?.widget.viewIdentity == active.first?.widget.viewIdentity)
        #expect(pages.renderedWidgets(pageIndex: 0, activity: .unloaded, keepsLoaded: keepsWeb).isEmpty)
    }
}
