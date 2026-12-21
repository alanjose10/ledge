import Foundation
import Testing
@testable import LedgeCore

private func layout(_ widgets: String, grid: String = #"{"columns":32,"rows":9}"#) -> Data {
    Data(#"{"version":1,"grid":\#(grid),"pages":[{"name":"p","widgets":[\#(widgets)]}]}"#.utf8)
}

private func rules(_ type: String) -> SizeRule? {
    switch type {
    case "t.any": return .any
    case "t.one": return .fixed([GridSize(columns: 1, rows: 1)])
    default: return nil
    }
}

private func widget(_ id: String, _ type: String, _ frame: String) -> String {
    #"{"id":"\#(id)","type":"\#(type)","frame":\#(frame)}"#
}

private func fileError(_ text: String) -> LayoutFileError? {
    fileError(Data(text.utf8))
}

private func fileError(_ data: Data) -> LayoutFileError? {
    if case .failure(let error) = LayoutLoader.load(data, sizeRule: rules) { return error }
    return nil
}

private func problems(_ widgets: String) throws -> [WidgetProblem?] {
    let validated = try LayoutLoader.load(layout(widgets), sizeRule: rules).get()
    return validated.pages[0].widgets.map(\.problem)
}

@Suite struct LayoutValidatorTests {
    // Checks each file-level error: parse, version, grid, pages and duplicate id.
    @Test func fileErrors() {
        if case .unparseable = fileError("not json") {} else { Issue.record("expected .unparseable") }
        #expect(fileError(#"{"version":2,"grid":{"columns":32,"rows":9},"pages":[{"name":"a","widgets":[]}]}"#) == .unsupportedVersion(2))
        #expect(fileError(#"{"version":1,"grid":{"columns":0,"rows":4},"pages":[{"name":"a","widgets":[]}]}"#) == .invalidGrid)
        #expect(fileError(#"{"version":1,"grid":{"columns":32,"rows":9},"pages":[]}"#) == .noPages)
        let dup = #"{"version":1,"grid":{"columns":32,"rows":9},"pages":["#
            + #"{"name":"a","widgets":[\#(widget("a", "t.any", "[0,0,1,1]"))]},"#
            + #"{"name":"b","widgets":[\#(widget("a", "t.any", "[0,0,1,1]"))]}]}"#
        #expect(fileError(dup) == .duplicateID("a"))
    }

    // Checks that only a 32x9 grid loads: the old 16x4 grid and each near miss give .invalidGrid.
    @Test func gridMustBe32By9() throws {
        let text = { (columns: Int, rows: Int) in
            #"{"version":1,"grid":{"columns":\#(columns),"rows":\#(rows)},"pages":[{"name":"a","widgets":[]}]}"#
        }
        #expect(try LayoutLoader.load(Data(text(32, 9).utf8), sizeRule: rules).get().grid == GridSize(columns: 32, rows: 9))
        for (columns, rows) in [(16, 4), (32, 8), (32, 10), (31, 9), (33, 9), (64, 18), (9, 32), (0, 0), (-32, -9)] {
            #expect(fileError(text(columns, rows)) == .invalidGrid, "grid \(columns)x\(rows)")
        }
    }

    // Checks that the invalid-grid message names the one allowed grid.
    @Test func invalidGridMessage() {
        #expect(LayoutFileError.invalidGrid.message == "The grid must be 32 columns and 9 rows.")
    }

    // Checks the depth limit of the layout file: 64 levels load, 65 and 400 give .unparseable with no crash.
    @Test func deepFileIsUnparseable() throws {
        func text(_ depth: Int) -> String {
            // The outer object is one level, so the extra field holds depth - 1 levels.
            let extra = String(repeating: "[", count: depth - 1) + String(repeating: "]", count: depth - 1)
            return #"{"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"P","widgets":[]}],"extra":"# + extra + "}"
        }
        #expect(JSONDepth.maximum(in: Data(text(64).utf8)) == 64)
        #expect(try LayoutLoader.load(Data(text(64).utf8), sizeRule: rules).get().pages.count == 1)
        for depth in [65, 400] {
            try #require(JSONDepth.maximum(in: Data(text(depth).utf8)) == depth)
            if case .unparseable = fileError(Data(text(depth).utf8)) {} else { Issue.record("expected .unparseable at \(depth)") }
        }
    }

    // Checks that a layout with one UTF-8 byte order mark loads.
    @Test func utf8ByteOrderMarkLoads() throws {
        let loaded = try LayoutLoader.load(Data([0xEF, 0xBB, 0xBF]) + layout(""), sizeRule: rules).get()
        #expect(loaded.pages.count == 1)
        #expect(loaded.grid == GridSize(columns: 32, rows: 9))
    }

    // Checks that a UTF-16 mark, a mark with no JSON, two marks, and a mark before deep JSON give .unparseable with no crash.
    @Test func otherByteOrderMarksAreRefused() throws {
        let utf8Mark = Data([0xEF, 0xBB, 0xBF])
        let text = String(decoding: layout(""), as: UTF8.self)
        let utf16 = try #require(text.data(using: .utf16))
        try #require(utf16.starts(with: [0xFF, 0xFE]) || utf16.starts(with: [0xFE, 0xFF]))
        let deep = Data((String(repeating: "[", count: 400) + String(repeating: "]", count: 400)).utf8)
        let cases: [(String, Data)] = [
            ("UTF-16 big-endian mark", Data([0xFE, 0xFF]) + layout("")),
            ("UTF-16 little-endian mark", Data([0xFF, 0xFE]) + layout("")),
            ("UTF-16 text", utf16),
            ("mark only", utf8Mark),
            ("two marks", utf8Mark + utf8Mark + layout("")),
            ("mark and deep JSON", utf8Mark + deep),
        ]
        for (name, data) in cases {
            if case .unparseable = fileError(data) {} else { Issue.record("expected .unparseable for \(name)") }
        }
    }

    // Checks that an empty Data value gives .unparseable.
    @Test func emptyDataIsUnparseable() {
        if case .unparseable = fileError(Data()) {} else { Issue.record("expected .unparseable") }
    }

    // Checks each widget problem and its precedence on one page.
    @Test func widgetProblems() throws {
        let widgets = [
            widget("a", "t.any", "[0,0,2,2]"),
            widget("b", "nope.type", "[8,0,1,1]"),
            widget("c", "t.any", "[31,0,2,1]"),
            widget("d", "t.one", "[4,0,2,1]"),
            widget("e", "t.any", "[1,1,2,2]"),
            widget("f", "t.any", "[6,0,1,1]"),
        ].joined(separator: ",")
        let result = try problems(widgets)
        #expect(result == [nil, .unknownType("nope.type"), .outOfBounds, .unsupportedSize, .overlaps("a"), nil])
    }

    // Checks that extreme or negative frames are out of bounds and never trap.
    @Test func hostileFrames() throws {
        let frames = [
            "[0,0,0,1]", "[0,0,-1,1]", "[-1,0,1,1]",
            "[9223372036854775807,0,1,1]", "[1,0,9223372036854775807,1]",
        ]
        for frame in frames {
            let result = try problems(widget("a", "t.any", frame))
            #expect(result == [.outOfBounds], "frame \(frame)")
        }
    }

    // Checks that an out-of-bounds widget does not cause an overlap problem on a later widget.
    @Test func outOfBoundsWidgetDoesNotBlockOthers() throws {
        let widgets = [widget("a", "t.any", "[30,0,4,1]"), widget("b", "t.any", "[31,0,1,1]")]
            .joined(separator: ",")
        let result = try problems(widgets)
        #expect(result == [.outOfBounds, nil])
    }

    // Checks that two widgets with the same frame on different pages do not overlap.
    @Test func sameFrameOnDifferentPagesIsFine() throws {
        let page = { (name: String, id: String) in
            #"{"name":"\#(name)","widgets":[\#(widget(id, "t.any", "[0,0,2,2]"))]}"#
        }
        let text = #"{"version":1,"grid":{"columns":32,"rows":9},"pages":[\#(page("a", "x")),\#(page("b", "y"))]}"#
        let validated = try LayoutLoader.load(Data(text.utf8), sizeRule: rules).get()
        #expect(validated.pages.flatMap(\.widgets).map(\.problem) == [nil, nil])
    }

    // Checks that usesActionKind finds an action kind at any depth, on any page.
    @Test func usesActionKind() throws {
        let button = { (id: String, action: String) in
            #"{"id":"\#(id)","type":"t.any","frame":[0,0,1,1],"config":{"label":"x","action":\#(action)}}"#
        }
        let load = { (pages: [String]) throws -> ValidatedLayout in
            let pageList = pages.enumerated()
                .map { #"{"name":"p\#($0.offset)","widgets":[\#($0.element)]}"# }
                .joined(separator: ",")
            let text = #"{"version":1,"grid":{"columns":32,"rows":9},"pages":[\#(pageList)]}"#
            return try LayoutLoader.load(Data(text.utf8), sizeRule: rules).get()
        }

        // A button with a keystroke action on the second page.
        let keystroke = try load([
            button("a", #"{"kind":"page","to":"next"}"#),
            button("b", #"{"kind":"keystroke","keys":"cmd+shift+p"}"#),
        ])
        #expect(keystroke.usesActionKind("keystroke"))
        #expect(!keystroke.usesActionKind("shell"))

        // A multi action that holds a keystroke action in its array.
        let multi = try load([
            button("a", #"{"kind":"multi","actions":[{"kind":"open-url","url":"https://example.com"},{"kind":"keystroke","keys":"cmd+l"}]}"#),
        ])
        #expect(multi.usesActionKind("keystroke"))
        #expect(multi.usesActionKind("multi"))
        #expect(!multi.usesActionKind("shell"))

        // A string value "keystroke" that is not in a "kind" field does not count.
        let text = try load([button("a", #"{"kind":"page","name":"keystroke"}"#)])
        #expect(!text.usesActionKind("keystroke"))
    }

    // Only keystrokes need Accessibility, also inside a multi action.
    @Test func needsAccessibility() throws {
        let load = { (widgets: [String]) throws -> ValidatedLayout in
            let text = #"{"version":1,"grid":{"columns":32,"rows":9},"pages":[{"name":"p","widgets":[\#(widgets.joined(separator: ","))]}]}"#
            return try LayoutLoader.load(Data(text.utf8), sizeRule: rules).get()
        }
        let button = { (id: String, action: String) in
            #"{"id":"\#(id)","type":"t.any","frame":[0,0,1,1],"config":{"label":"x","action":\#(action)}}"#
        }

        // A keystroke action needs it.
        #expect(try load([button("a", #"{"kind":"keystroke","keys":"cmd+l"}"#)]).needsAccessibility)
        let nested = #"{"kind":"multi","actions":[{"kind":"keystroke","keys":"cmd+b"}]}"#
        #expect(try load([button("a", nested)]).needsAccessibility)

        // Old tiles and commands must never trigger the permission prompt.
        #expect(try !load([button("a", #"{"kind":"media","command":"toggle"}"#)]).needsAccessibility)
        let old = #"{"kind":"multi","actions":[{"kind":"page","to":"next"},{"kind":"media","command":"next"}]}"#
        #expect(try !load([button("a", old)]).needsAccessibility)
        #expect(try !load([#"{"id":"m","type":"core.now-playing","frame":[0,0,12,5]}"#]).needsAccessibility)

        // Other actions and widgets do not need it.
        #expect(try !load([button("a", #"{"kind":"page","to":"next"}"#), #"{"id":"t","type":"core.timer","frame":[2,0,2,2]}"#]).needsAccessibility)
        #expect(try !load([button("a", #"{"kind":"page","name":"media"}"#)]).needsAccessibility)
    }
}
