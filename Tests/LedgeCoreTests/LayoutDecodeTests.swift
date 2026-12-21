import Foundation
import Testing
@testable import LedgeCore

private let specExample = """
{
  "version": 1,
  "grid": { "columns": 32, "rows": 9 },
  "pages": [
    {
      "name": "Work",
      "widgets": [
        { "id": "system", "type": "core.system-graph", "frame": [0, 0, 6, 4] },
        { "id": "timer",  "type": "core.timer",       "frame": [6, 0, 2, 2] },
        { "id": "inbox",  "type": "core.attention",   "frame": [16, 0, 8, 9] },
        { "id": "build",  "type": "core.button",      "frame": [24, 0, 2, 2],
          "config": { "icon": "hammer", "label": "Build",
                      "action": { "kind": "keystroke", "keys": "cmd+b" } } }
      ]
    }
  ]
}
"""

@Suite struct LayoutDecodeTests {
    // Checks that the spec example decodes with the right frames and config.
    @Test func decodesSpecExample() throws {
        let file = try JSONDecoder().decode(LayoutFile.self, from: Data(specExample.utf8))
        #expect(file.version == 1)
        #expect(file.grid == GridSpec(columns: 32, rows: 9))
        #expect(file.pages[0].name == "Work")
        #expect(file.pages[0].widgets[0].frame == GridFrame(x: 0, y: 0, w: 6, h: 4))
        #expect(file.pages[0].widgets[0].config == .emptyObject)          // no "config" key
        #expect(file.pages[0].widgets[3].config["label"] == .string("Build"))
    }

    // Checks that a frame array with fewer than four integers fails to decode.
    @Test func frameNeedsFourIntegers() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(GridFrame.self, from: Data("[0,0,3]".utf8))
        }
    }

    // Checks that each size rule accepts and rejects the right sizes.
    @Test func sizeRules() {
        #expect(SizeRule.any.allows(GridSize(columns: 9, rows: 9)))
        #expect(SizeRule.fixed([GridSize(columns: 1, rows: 1)]).allows(GridSize(columns: 2, rows: 1)) == false)
        #expect(SizeRule.atLeast(GridSize(columns: 3, rows: 2)).allows(GridSize(columns: 3, rows: 4)))
        #expect(SizeRule.atLeast(GridSize(columns: 3, rows: 2)).allows(GridSize(columns: 4, rows: 1)) == false)
    }

    // Checks that a list of minimums accepts a size at or above one of them, and refuses a size below all.
    @Test func atLeastOneOfRule() {
        let rule = SizeRule.atLeastOneOf([GridSize(columns: 1, rows: 2), GridSize(columns: 2, rows: 1)])
        #expect(rule.allows(GridSize(columns: 1, rows: 2)))
        #expect(rule.allows(GridSize(columns: 2, rows: 1)))
        #expect(rule.allows(GridSize(columns: 5, rows: 3)))
        #expect(rule.allows(GridSize(columns: 1, rows: 1)) == false)
        #expect(SizeRule.atLeastOneOf([]).allows(GridSize(columns: 4, rows: 4)) == false)
    }
}
