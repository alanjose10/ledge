import Foundation
import Testing
@testable import LedgeCore

@Suite struct DisplayPickerTests {
    let main = DisplayInfo(uuid: "M", name: "Built-in", pixelSize: CGSize(width: 3456, height: 2234), isMain: true)
    let edge = DisplayInfo(uuid: "E", name: "XENEON EDGE", pixelSize: CGSize(width: 2560, height: 720), isMain: false)
    let other = DisplayInfo(uuid: "O", name: "DELL", pixelSize: CGSize(width: 2560, height: 1440), isMain: false)

    // Checks that a saved display that is not the main display wins over the automatic rules.
    @Test func savedDisplayWins() {
        #expect(DisplayPicker.pick(from: [main, edge, other], savedUUID: "O") == other)
    }

    // Checks that a saved main display gives the automatic result.
    @Test func savedMainDisplayFallsThrough() {
        #expect(DisplayPicker.pick(from: [main, edge, other], savedUUID: "M") == edge)
        #expect(DisplayPicker.pick(from: [main, other], savedUUID: "M") == nil)
    }

    // Checks that a saved display that is now the main display gives no target.
    @Test func savedDisplayNowMainGivesNil() {
        let edgeAsMain = DisplayInfo(uuid: "E", name: "XENEON EDGE", pixelSize: CGSize(width: 2560, height: 720), isMain: true)
        #expect(DisplayPicker.pick(from: [edgeAsMain], savedUUID: "E") == nil)
    }

    // Checks that a name containing XENEON EDGE matches without regard to case.
    @Test func nameMatch() {
        #expect(DisplayPicker.pick(from: [main, other, edge], savedUUID: nil) == edge)
        let corsair = DisplayInfo(uuid: "C", name: "Corsair Xeneon Edge 14", pixelSize: CGSize(width: 1000, height: 1000), isMain: false)
        #expect(DisplayPicker.pick(from: [main, other, corsair], savedUUID: nil) == corsair)
    }

    // Checks that an unnamed 2560x720 display matches by pixel size.
    @Test func sizeMatch() {
        let s = DisplayInfo(uuid: "S", name: "Unknown", pixelSize: CGSize(width: 2560, height: 720), isMain: false)
        #expect(DisplayPicker.pick(from: [main, other, s], savedUUID: nil) == s)
    }

    // Checks that the main display is never chosen without a saved choice.
    @Test func neverMainAutomatically() {
        let m = DisplayInfo(uuid: "X", name: "XENEON EDGE", pixelSize: CGSize(width: 2560, height: 720), isMain: true)
        #expect(DisplayPicker.pick(from: [m], savedUUID: nil) == nil)
    }

    // Checks that an absent saved display falls through to the automatic rules.
    @Test func savedDisplayAbsentFallsThrough() {
        #expect(DisplayPicker.pick(from: [main, edge], savedUUID: "gone") == edge)
        #expect(DisplayPicker.pick(from: [main, other], savedUUID: "gone") == nil)
    }
}
