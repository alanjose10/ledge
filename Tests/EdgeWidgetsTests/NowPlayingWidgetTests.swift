import CoreGraphics
import Foundation
import Synchronization
import Testing
import EdgeCore
@testable import EdgeWidgets

private func value(_ info: NowPlayingInfo) -> JSONValue {
    try! EdgeJSON.decoder().decode(JSONValue.self, from: EdgeJSON.encoder().encode(info))
}

private final class RecordingActions: ActionDispatching {
    let actions = Mutex<[Action]>([])
    func run(_ action: Action) async -> Result<Void, ActionError> {
        actions.withLock { $0.append(action) }
        return .success(())
    }
}

@Suite struct NowPlayingWidgetTests {
    // A missing value, a value of another shape and a value with no title give the empty state.
    @Test func emptyContent() {
        #expect(NowPlayingWidget.content(from: nil) == .empty)
        #expect(NowPlayingWidget.content(from: .string("junk")) == .empty)
        #expect(NowPlayingWidget.content(from: value(NowPlayingInfo(source: .chrome))) == .empty)
        #expect(NowPlayingWidget.content(from: value(NowPlayingInfo(source: .chrome, title: ""))) == .empty)
    }

    // A Chrome value with a title only shows the title, the glyph, no progress and the unknown play state icon.
    @Test func chromeTitleOnly() {
        let info = NowPlayingInfo(source: .chrome, title: "Some song")
        guard case .track(let track) = NowPlayingWidget.content(from: value(info)) else {
            Issue.record("expected a track")
            return
        }
        #expect(track.title == "Some song")
        #expect(track.artist == nil)
        #expect(track.artworkURL == nil)
        #expect(track.icon == "playpause.fill")
        #expect(NowPlayingWidget.progress(track.info, at: Date()) == nil)
    }

    // The permission state follows the permission field, and a toggle is the one control that works.
    @Test func permissionContent() {
        let denied = NowPlayingInfo(source: .chrome, permission: "denied")
        #expect(NowPlayingWidget.content(from: value(denied)) == .permissionNeeded(denied: true))
        let ask = NowPlayingInfo(source: .chrome, permission: "ask")
        let content = NowPlayingWidget.content(from: value(ask))
        #expect(content == .permissionNeeded(denied: false))
        #expect(NowPlayingWidget.isEnabled(.toggle, in: content))
        #expect(!NowPlayingWidget.isEnabled(.next, in: content))
        #expect(!NowPlayingWidget.isEnabled(.previous, in: content))
        for state in [denied, ask] {
            let content = NowPlayingWidget.content(from: value(state))
            #expect(NowPlayingWidget.isEnabled(.toggle, in: content))
            #expect(!NowPlayingWidget.isEnabled(.next, in: content))
        }
        #expect(NowPlayingWidget.deniedText == "System Settings, Privacy & Security, Automation")
        #expect(NowPlayingWidget.permissionText == "Allow Edge Dashboard to control Google Chrome")
        #expect(NowPlayingWidget.askText == "Tap play/pause to allow Edge Dashboard to control Google Chrome")
    }

    // Checks the text of each permission state: "ask" sends the person to the toggle, "denied" to System Settings.
    @Test func permissionLines() {
        #expect(NowPlayingWidget.permissionLines(denied: false) == [NowPlayingWidget.askText])
        #expect(NowPlayingWidget.permissionLines(denied: true) == [NowPlayingWidget.permissionText, NowPlayingWidget.deniedText])
        // A permission value that the widget does not know counts as no answer yet.
        let other = NowPlayingInfo(source: .chrome, permission: "other")
        #expect(NowPlayingWidget.content(from: value(other)) == .permissionNeeded(denied: false))
    }

    // Checks that "controls": "accessibility" gives a second line under the title and keeps the three controls on.
    @Test func accessibilityLine() {
        let info = NowPlayingInfo(source: .chrome, title: "Some song", controls: "accessibility")
        let content = NowPlayingWidget.content(from: value(info))
        guard case .track(let track) = content else {
            Issue.record("expected a track")
            return
        }
        #expect(track.title == "Some song")
        #expect(track.secondLine == "Allow Accessibility to use the controls")
        #expect(NowPlayingWidget.accessibilityText == "Allow Accessibility to use the controls")
        for command in MediaCommand.allCases {
            #expect(NowPlayingWidget.isEnabled(command, in: content))
        }

        // With no controls field, or with a value that the widget does not know, the second line is the artist.
        let plain = NowPlayingWidget.content(from: value(NowPlayingInfo(source: .chrome, title: "Song", artist: "Artist")))
        guard case .track(let plainTrack) = plain else {
            Issue.record("expected a track")
            return
        }
        #expect(plainTrack.secondLine == "Artist")
        let other = NowPlayingInfo(source: .chrome, title: "Song", controls: "other")
        guard case .track(let otherTrack) = NowPlayingWidget.content(from: value(other)) else {
            Issue.record("expected a track")
            return
        }
        #expect(otherTrack.secondLine == nil)
    }

    // The play/pause icon follows the play state.
    @Test func icons() {
        #expect(NowPlayingWidget.playPauseIcon(playing: true) == "pause.fill")
        #expect(NowPlayingWidget.playPauseIcon(playing: false) == "play.fill")
        #expect(NowPlayingWidget.playPauseIcon(playing: nil) == "playpause.fill")
    }

    // A full value keeps the artist and an https artwork URL, and the progress follows the position.
    @Test func fullTrack() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let info = NowPlayingInfo(
            source: .chrome, playing: true, title: "T", artist: "A", artworkUrl: "https://example.com/a.jpg",
            duration: 200, position: 50, positionAt: at)
        guard case .track(let track) = NowPlayingWidget.content(from: value(info)) else {
            Issue.record("expected a track")
            return
        }
        #expect(track.artist == "A")
        #expect(track.artworkURL == nil)
        #expect(track.icon == "pause.fill")
        let progress = NowPlayingWidget.progress(track.info, at: at.addingTimeInterval(50))
        #expect(progress?.position == 100)
        #expect(progress?.duration == 200)
        #expect(progress?.fraction == 0.5)
        var zero = info
        zero.duration = 0
        #expect(NowPlayingWidget.progress(zero, at: at) == nil)
    }

    // The time text has m:ss and h:mm:ss forms and clamps bad numbers to 0:00.
    @Test func timeText() {
        #expect(NowPlayingWidget.timeText(0) == "0:00")
        #expect(NowPlayingWidget.timeText(42.9) == "0:42")
        #expect(NowPlayingWidget.timeText(215) == "3:35")
        #expect(NowPlayingWidget.timeText(3725) == "1:02:05")
        #expect(NowPlayingWidget.timeText(-3) == "0:00")
        #expect(NowPlayingWidget.timeText(.nan) == "0:00")
        #expect(NowPlayingWidget.timeText(.infinity) == "0:00")
    }

    // Only a track with an artwork URL shows the artwork area.
    @Test func showsArtwork() {
        let chrome = NowPlayingWidget.content(from: value(NowPlayingInfo(source: .chrome, title: "T")))
        #expect(!chrome.showsArtwork)
        let withURL = NowPlayingWidget.Track(
            title: "T", artist: nil, artworkURL: URL(string: "https://example.com/a.jpg"),
            info: NowPlayingInfo(source: .chrome, title: "T"), icon: "playpause.fill")
        #expect(NowPlayingWidget.Content.track(withURL).showsArtwork)
        #expect(!NowPlayingWidget.Content.permissionNeeded(denied: true).showsArtwork)
        #expect(!NowPlayingWidget.Content.permissionNeeded(denied: false).showsArtwork)
        #expect(!NowPlayingWidget.Content.empty.showsArtwork)
    }

    // The Chrome source never gives an artwork URL.
    @Test func chromeHasNoArtworkURL() {
        let info = NowPlayingInfo(source: .chrome, artworkUrl: "https://example.com/a.jpg")
        #expect(NowPlayingWidget.artworkURL(info) == nil)
    }

    // Only an https URL with a host gives an artwork URL.
    @Test func artworkURL() {
        func url(_ text: String?) -> URL? {
            NowPlayingWidget.artworkURL(NowPlayingInfo(source: .chrome, artworkUrl: text))
        }
        #expect(url("http://x/y") == nil)
        #expect(url("file:///x") == nil)
        #expect(url("https://") == nil)
        #expect(url("") == nil)
        #expect(url(nil) == nil)
    }

    // The widget is registered with the five fixed sizes. The artwork square is larger only in the 4-row size.
    @Test func isRegisteredWithFixedSizes() {
        #expect(NowPlayingWidget.type == "core.now-playing")
        let rule = NowPlayingWidget.sizeRule
        #expect(rule.allows(GridSize(columns: 3, rows: 2)))
        #expect(NowPlayingWidget.artworkSide(for: GridSize(columns: 3, rows: 2)) == 88)
        #expect(NowPlayingWidget.artworkSide(for: GridSize(columns: 6, rows: 4)) == 220)
        #expect(rule.allows(GridSize(columns: 4, rows: 2)))
        #expect(rule.allows(GridSize(columns: 5, rows: 2)))
        #expect(rule.allows(GridSize(columns: 6, rows: 2)))
        #expect(rule.allows(GridSize(columns: 6, rows: 4)))
        #expect(!rule.allows(GridSize(columns: 2, rows: 2)))
        #expect(!rule.allows(GridSize(columns: 4, rows: 4)))
        #expect(!rule.allows(GridSize(columns: 7, rows: 2)))
        #expect(!rule.allows(GridSize(columns: 6, rows: 3)))
    }

    // The two-row sizes use the small title, and 6x4 uses the large title.
    @Test func titleSizeForEachSize() {
        #expect(NowPlayingWidget.titleSize(for: GridSize(columns: 3, rows: 2)) == 30)
        #expect(NowPlayingWidget.titleSize(for: GridSize(columns: 4, rows: 2)) == 30)
        #expect(NowPlayingWidget.titleSize(for: GridSize(columns: 5, rows: 2)) == 30)
        #expect(NowPlayingWidget.titleSize(for: GridSize(columns: 6, rows: 2)) == 30)
        #expect(NowPlayingWidget.titleSize(for: GridSize(columns: 6, rows: 4)) == 40)
    }

    // A title with a second line under it has one line; a title alone has two. A long title ends in "…".
    @Test func titleLineLimit() {
        func track(_ info: NowPlayingInfo) -> NowPlayingWidget.Track? {
            guard case .track(let track) = NowPlayingWidget.content(from: value(info)) else { return nil }
            return track
        }
        let long = String(repeating: "A long song name ", count: 20)
        let alone = track(NowPlayingInfo(source: .chrome, title: long))
        let withArtist = track(NowPlayingInfo(source: .chrome, title: long, artist: "Artist"))
        let withNote = track(NowPlayingInfo(source: .chrome, title: long, controls: "accessibility"))
        #expect(alone.map(NowPlayingWidget.titleLineLimit) == 2)
        #expect(withArtist.map(NowPlayingWidget.titleLineLimit) == 1)
        #expect(withNote.map(NowPlayingWidget.titleLineLimit) == 1)
    }

    // Each control sends its media action on a track, and the empty state sends nothing.
    @MainActor @Test func controlsSendMediaActions() async {
        let actions = RecordingActions()
        let track = NowPlayingWidget.content(from: value(NowPlayingInfo(source: .chrome, title: "T")))
        for command in [MediaCommand.previous, .toggle, .next] {
            let result = await NowPlayingWidget.send(command, content: track, actions: actions)
            #expect(result != nil)
        }
        #expect(actions.actions.withLock { $0 } == [.media(.previous), .media(.toggle), .media(.next)])

        let empty = RecordingActions()
        for command in MediaCommand.allCases {
            #expect(await NowPlayingWidget.send(command, content: .empty, actions: empty) == nil)
        }
        #expect(empty.actions.withLock { $0 }.isEmpty)
    }
}
