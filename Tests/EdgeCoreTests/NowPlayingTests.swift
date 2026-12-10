import Foundation
import Testing
@testable import EdgeCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func info(_ source: MusicSource, playing: Bool) -> NowPlayingInfo {
    NowPlayingInfo(source: source, playing: playing, title: "T")
}

@Suite struct NowPlayingTests {
    // Checks that the selector takes the one source that plays, else the last changed source, else the first source.
    @Test func selector() {
        let spotifyPlays = info(.spotify, playing: true)
        let spotifyPaused = info(.spotify, playing: false)
        let musicPlays = info(.music, playing: true)
        let musicPaused = info(.music, playing: false)
        #expect(NowPlayingSelector.active([.spotify: spotifyPlays, .music: musicPaused], lastChanged: .music) == .spotify)
        #expect(NowPlayingSelector.active([.spotify: spotifyPlays, .music: musicPlays], lastChanged: .music) == .music)
        #expect(NowPlayingSelector.active([.spotify: spotifyPaused, .music: musicPaused], lastChanged: .spotify) == .spotify)
        #expect(NowPlayingSelector.active([.spotify: spotifyPlays, .music: musicPlays], lastChanged: nil) == .spotify)
        #expect(NowPlayingSelector.active([:], lastChanged: .music) == nil)
        #expect(NowPlayingSelector.active([.music: musicPaused], lastChanged: nil) == .music)
        // A last changed source that is not in the table does not count.
        #expect(NowPlayingSelector.active([.music: musicPaused], lastChanged: .spotify) == .music)
    }

    // Checks that the position advances while the track plays, and stays in 0 to the duration.
    @Test func positionAdvancesWhilePlaying() {
        var playing = NowPlayingInfo(source: .spotify, playing: true, duration: 215, position: 42.5, positionAt: t0)
        #expect(playing.position(at: t0.addingTimeInterval(10)) == 52.5)
        #expect(playing.position(at: t0.addingTimeInterval(1000)) == 215)
        #expect(playing.position(at: t0.addingTimeInterval(-100)) == 0)
        playing.playing = false
        #expect(playing.position(at: t0.addingTimeInterval(10)) == 42.5)
        let noPosition = NowPlayingInfo(source: .spotify, playing: true, duration: 215, positionAt: t0)
        #expect(noPosition.position(at: t0.addingTimeInterval(10)) == nil)
    }

    // Checks the JSON form: a date is a number, an absent field is not in the object, and a round trip is equal.
    @Test func infoJSON() throws {
        let value = NowPlayingInfo(source: .spotify, playing: true, title: "Song", duration: 215, position: 42.5, positionAt: t0)
        let data = try EdgeJSON.encoder().encode(value)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["positionAt"] as? Double == 1_000_000)
        #expect(object["source"] as? String == "spotify")
        #expect(object["playing"] as? Bool == true)
        #expect(Set(object.keys) == ["source", "playing", "title", "duration", "position", "positionAt"])
        #expect(try EdgeJSON.decoder().decode(NowPlayingInfo.self, from: data) == value)
    }

    // Checks that the bounds cut long text, keep only an https artwork URL, and drop numbers that JSON cannot hold.
    @Test func boundsAreApplied() {
        let long = String(repeating: "a", count: 1000)
        let raw = NowPlayingInfo(
            source: .music, playing: true, title: long, artist: long, album: long,
            artworkUrl: "https://example.com/" + String(repeating: "b", count: 3000), duration: .infinity,
            position: .nan, permission: long)
        let bounded = raw.bounded()
        #expect(bounded.title?.count == 300)
        #expect(bounded.artist?.count == 300)
        #expect(bounded.album?.count == 300)
        #expect(bounded.permission?.count == 300)
        #expect(bounded.artworkUrl?.count == 2048)
        #expect(bounded.duration == nil)
        #expect(bounded.position == nil)
        for url in ["http://example.com/a.jpg", "file:///tmp/a.jpg", "not a url", "javascript:alert(1)"] {
            #expect(NowPlayingInfo(source: .spotify, playing: true, artworkUrl: url).bounded().artworkUrl == nil, "\(url)")
        }
        let https = "https://i.scdn.co/image/abc"
        #expect(NowPlayingInfo(source: .spotify, playing: true, artworkUrl: https).bounded().artworkUrl == https)
    }
}
