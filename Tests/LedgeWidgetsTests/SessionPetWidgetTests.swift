import Foundation
import Testing
import LedgeCore
@testable import LedgeWidgets

@MainActor private final class PetApps: AppActivating {
    var targets: [String] = []
    func activateRunningApp(bundleID: String) { targets.append(bundleID) }
}

@Suite struct SessionPetWidgetTests {
    // Only a session that needs input can send a tap to its terminal.
    @MainActor @Test func tapForInput() throws {
        let apps = PetApps()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let topic = try #require(Topic("claude.session.demo"))
        for state in [ClaudeSessionState.working, .idle, .done, .needsYou] {
            let session = ClaudeSession(sessionId: "demo", project: "Demo", state: state, since: now, at: now,
                                        terminal: "com.example.term")
            let value = try LedgeJSON.decoder().decode(JSONValue.self, from: LedgeJSON.encoder().encode(session))
            let pet = SessionPetState(entries: [StateEntry(topic: topic, value: value, updatedAt: now)])
            SessionPetWidget.tap(pet, apps: apps)
            SessionPetWidget.tap(pet, apps: nil)
            #expect(apps.targets == (state == .needsYou ? ["com.example.term"] : []))
        }
    }

    // Checks that the most urgent session state gives the mood.
    @Test func moodFollowsTheMostUrgentState() {
        #expect(SessionPetWidget.mood([]) == .asleep)
        #expect(SessionPetWidget.mood([.idle, .idle]) == .asleep)
        #expect(SessionPetWidget.mood([.idle, .done]) == .resting)
        #expect(SessionPetWidget.mood([.done, .working, .idle]) == .working)
        #expect(SessionPetWidget.mood([.working, .needsYou, .done]) == .alert)
    }

    // Checks the fixed line below the animal for each mood.
    @Test func statusTextHasCountsOnly() {
        #expect(SessionPetWidget.statusText([]) == "Asleep")
        #expect(SessionPetWidget.statusText([.done, .idle]) == "All done")
        #expect(SessionPetWidget.statusText([.working, .working, .done]) == "2 working")
        #expect(SessionPetWidget.statusText([.needsYou]) == "1 needs you")
        #expect(SessionPetWidget.statusText([.needsYou, .needsYou, .working]) == "2 need you · 1 working")
    }

    // Checks the animation of each mood over its ticks.
    @Test func framesOfEachMood() {
        #expect(SessionPetWidget.frame(.asleep, tick: 7) == SessionPetWidget.Frame(eyesClosed: true))
        #expect(SessionPetWidget.frame(.resting, tick: 20).eyesClosed)
        #expect(!SessionPetWidget.frame(.resting, tick: 21).eyesClosed)
        #expect(SessionPetWidget.frame(.working, tick: 0) == SessionPetWidget.Frame(feet: 0, lift: 0))
        #expect(SessionPetWidget.frame(.working, tick: 1) == SessionPetWidget.Frame(feet: 1, lift: 1))
        #expect((0..<4).map { SessionPetWidget.frame(.alert, tick: $0).lift } == [0, 2, 3, 2])
        // A negative tick must not give a negative index.
        #expect(SessionPetWidget.frame(.alert, tick: -3).lift == 2)
    }

    // Checks that each drawing has rows of one width and only known pixel characters.
    @Test func drawingsAreWellFormed() {
        for closed in [false, true] {
            for feet in [0, 1] {
                let rows = SessionPetWidget.pixels(SessionPetWidget.Frame(eyesClosed: closed, feet: feet))
                #expect(rows.count == 11)
                for row in rows {
                    #expect(row.count == SessionPetWidget.spriteColumns)
                    #expect(row.allSatisfy { $0 == "." || SessionPetWidget.color($0) != nil })
                }
            }
        }
        #expect(SessionPetWidget.pixels(.init(eyesClosed: true)) != SessionPetWidget.pixels(.init()))
        #expect(SessionPetWidget.pixels(.init(feet: 1)) != SessionPetWidget.pixels(.init()))
    }
}
