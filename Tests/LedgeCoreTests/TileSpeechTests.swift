import Foundation
import Testing
@testable import LedgeCore

@Suite struct TileSpeechTests {
    private func chord(_ text: String) throws -> Action {
        .keystroke(try KeyChord(parsing: text))
    }

    // Checks that a button with a label speaks the label, and not its action.
    @Test func buttonSpeaksItsLabel() {
        #expect(TileSpeech.buttonName(label: "Mute Mic", action: .shortcut(name: "Toggle Mic")) == "Mute Mic")
        #expect(TileSpeech.buttonName(label: "  Mail ", action: .openURL(URL(string: "mailto:")!)) == "Mail")
    }

    // Checks that a button with no usable label takes its name from the action, because an icon has no text.
    @Test func iconOnlyButtonSpeaksItsAction() {
        let action = Action.openApp(bundleID: "com.apple.Safari", path: nil)
        #expect(TileSpeech.buttonName(label: nil, action: action) == "Open Safari")
        #expect(TileSpeech.buttonName(label: "", action: action) == "Open Safari")
        #expect(TileSpeech.buttonName(label: " \n\t", action: action) == "Open Safari")
    }

    // Checks the app name: the name from the caller first, then the file name of the path, then the end of the bundle identifier.
    @Test func openAppNames() {
        let slack = Action.openApp(bundleID: "com.tinyspeck.slackmacgap", path: nil)
        #expect(TileSpeech.actionName(slack, appName: "Slack") == "Open Slack")
        #expect(TileSpeech.actionName(slack) == "Open slackmacgap")
        #expect(TileSpeech.actionName(slack, appName: " ") == "Open slackmacgap")
        #expect(TileSpeech.actionName(.openApp(bundleID: nil, path: "/Applications/Google Chrome.app")) == "Open Google Chrome")
        #expect(TileSpeech.actionName(.openApp(bundleID: nil, path: "~/Applications/Notes.app/")) == "Open Notes")
        #expect(TileSpeech.actionName(.openApp(bundleID: "com.google.Chrome", path: "/Applications/Google Chrome.app"))
            == "Open Google Chrome")
        #expect(TileSpeech.actionName(.openApp(bundleID: "", path: nil)) == "Open app")
        #expect(TileSpeech.actionName(.openApp(bundleID: nil, path: nil)) == "Open app")
    }

    // Checks that a web address gives its host without "www.", and that another address gives only its scheme.
    @Test func openURLNames() {
        #expect(TileSpeech.actionName(.openURL(URL(string: "https://www.github.com/pulls?q=is%3Aopen")!)) == "Open github.com")
        #expect(TileSpeech.actionName(.openURL(URL(string: "http://calendar.google.com/")!)) == "Open calendar.google.com")
        #expect(TileSpeech.actionName(.openURL(URL(string: "mailto:")!)) == "Open mailto link")
        #expect(TileSpeech.actionName(.openURL(URL(string: "raycast://extensions/timer/start?secret=1")!)) == "Open raycast link")
        #expect(TileSpeech.actionName(.openURL(URL(string: "https:///no-host")!)) == "Open https link")
    }

    // Checks that a page index counts from 1 in speech, and that the largest index does not overflow.
    @Test func pageNames() {
        #expect(TileSpeech.actionName(.page(.name("Work"))) == "Go to page Work")
        #expect(TileSpeech.actionName(.page(.index(0))) == "Go to page 1")
        #expect(TileSpeech.actionName(.page(.index(2))) == "Go to page 3")
        #expect(TileSpeech.actionName(.page(.index(Int.max))) == "Go to page \(Int.max)")
        #expect(TileSpeech.actionName(.page(.next)) == "Next page")
        #expect(TileSpeech.actionName(.page(.previous)) == "Previous page")
    }

    // Checks that a key chord gives full key names, with the modifiers in the order Function, Control, Option, Shift, Command.
    @Test func keystrokeNames() throws {
        #expect(TileSpeech.actionName(try chord("cmd+shift+4")) == "Press Shift-Command-4")
        #expect(TileSpeech.actionName(try chord("cmd+opt+ctrl+k")) == "Press Control-Option-Command-K")
        #expect(TileSpeech.actionName(try chord("fn+f5")) == "Press Function-F5")
        #expect(TileSpeech.actionName(try chord("left")) == "Press Left Arrow")
        #expect(TileSpeech.actionName(try chord("cmd+pagedown")) == "Press Command-Page Down")
        #expect(TileSpeech.actionName(try chord("space")) == "Press Space")
    }

    // Checks that a shell action does not speak its command, and that a shortcut speaks its name.
    @Test func commandNames() {
        #expect(TileSpeech.actionName(.shell(command: "curl -H 'Authorization: abc' example.com", cwd: nil)) == "Run shell command")
        #expect(TileSpeech.actionName(.shortcut(name: "Toggle Mic")) == "Run shortcut Toggle Mic")
        #expect(TileSpeech.actionName(.openLayout) == "Open layout file")
    }

    // Checks that a sequence gives the number of its steps.
    @Test func multiNames() {
        let step = Action.page(.next)
        #expect(TileSpeech.actionName(.multi(actions: [step, step, step], delayMs: 0)) == "Run 3 actions")
        #expect(TileSpeech.actionName(.multi(actions: [step], delayMs: 0)) == "Run 1 action")
    }

    // Checks the names of the timer and level actions, also for a level that is not a number.
    @Test func timerAndLevelNames() {
        #expect(TileSpeech.actionName(.timer(id: "tea", op: .toggle)) == "Start or pause timer tea")
        #expect(TileSpeech.actionName(.timer(id: "tea", op: .reset)) == "Reset timer tea")
        #expect(TileSpeech.actionName(.timer(id: "tea", op: .select(minutes: 5))) == "Set timer tea to 5 minutes")
        #expect(TileSpeech.actionName(.timer(id: "tea", op: .select(minutes: 1))) == "Set timer tea to 1 minute")
        #expect(TileSpeech.actionName(.level(control: .volume, op: .set(value: 0.5, final: true))) == "Set volume to 50%")
        #expect(TileSpeech.actionName(.level(control: .edgeBrightness, op: .set(value: 1, final: true)))
            == "Set Edge brightness to 100%")
        #expect(TileSpeech.actionName(.level(control: .volume, op: .set(value: .nan, final: true))) == "Set volume to 0%")
        #expect(TileSpeech.actionName(.level(control: .volume, op: .set(value: 7, final: true))) == "Set volume to 100%")
        #expect(TileSpeech.actionName(.level(control: .volume, op: .toggleMute)) == "Mute or unmute")
        #expect(TileSpeech.actionName(.unsupported(kind: "media")) == "Unsupported action media")
    }

    // Checks that untrusted text from a layout or a state topic is cut to the limit.
    @Test func longTextIsCut() {
        let long = String(repeating: "a", count: 500)
        #expect(TileSpeech.buttonName(label: long, action: .openLayout) == String(repeating: "a", count: 100))
        #expect(TileSpeech.actionName(.shortcut(name: long)).count == 100)
        #expect(TileSpeech.actionName(.unsupported(kind: long)).count == 100)
        #expect(TileSpeech.buttonValue(badge: long)?.count == 100)
        #expect(TileSpeech.timerName(label: long).count == 100)
    }

    // Checks that the badge is the value, and that no badge gives no value.
    @Test func badgeIsTheValue() {
        #expect(TileSpeech.buttonValue(badge: "3") == "3")
        #expect(TileSpeech.buttonValue(badge: " 12 new ") == "12 new")
        #expect(TileSpeech.buttonValue(badge: nil) == nil)
        #expect(TileSpeech.buttonValue(badge: "  ") == nil)
    }

    // Checks that a timer with no label speaks the default label.
    @Test func timerNames() {
        #expect(TileSpeech.timerName(label: "Tea") == "Tea")
        #expect(TileSpeech.timerName(label: "") == "Timer")
        #expect(TileSpeech.timerName(label: "   ") == "Timer")
    }

    // Checks the state and the time left of each phase, with units in words.
    @Test func timerValues() {
        #expect(TileSpeech.timerValue(phase: .idle, left: 1500) == "Ready, 25 minutes")
        #expect(TileSpeech.timerValue(phase: .running, left: 840) == "Running, 14 minutes left")
        #expect(TileSpeech.timerValue(phase: .paused, left: 300) == "Paused, 5 minutes left")
        #expect(TileSpeech.timerValue(phase: .finished, left: 0) == "Done")
        #expect(TileSpeech.timerValue(phase: .running, left: 3661) == "Running, 1 hour 1 minute 1 second left")
        #expect(TileSpeech.timerValue(phase: .running, left: 86400) == "Running, 24 hours left")
        #expect(TileSpeech.timerValue(phase: .running, left: 7205) == "Running, 2 hours 5 seconds left")
    }

    // Checks that a part of a second counts as a full second, as on the tile, so 0 seconds comes only at the end.
    @Test func timerValueRoundsUp() {
        #expect(TileSpeech.timerValue(phase: .running, left: 269.2) == "Running, 4 minutes 30 seconds left")
        #expect(TileSpeech.timerValue(phase: .running, left: 59.01) == "Running, 1 minute left")
        #expect(TileSpeech.timerValue(phase: .running, left: 0.4) == "Running, 1 second left")
        #expect(TileSpeech.timerValue(phase: .running, left: 0) == "Running, 0 seconds left")
    }

    // Checks that a time that is not a usable number gives 0 seconds and no crash.
    @Test func timerValueWithBadTime() {
        #expect(TileSpeech.timerValue(phase: .running, left: .nan) == "Running, 0 seconds left")
        #expect(TileSpeech.timerValue(phase: .running, left: .infinity) == "Running, 0 seconds left")
        #expect(TileSpeech.timerValue(phase: .paused, left: -5) == "Paused, 0 seconds left")
        #expect(TileSpeech.timerValue(phase: .idle, left: 1e300) == "Ready, 2777 hours 46 minutes 40 seconds")
    }

    // Checks that the hint tells what the next tap does in each phase.
    @Test func timerHints() {
        #expect(TileSpeech.timerHint(phase: .idle) == "Starts the timer.")
        #expect(TileSpeech.timerHint(phase: .running) == "Pauses the timer.")
        #expect(TileSpeech.timerHint(phase: .paused) == "Resumes the timer.")
        #expect(TileSpeech.timerHint(phase: .finished) == "Resets the timer.")
    }
}
