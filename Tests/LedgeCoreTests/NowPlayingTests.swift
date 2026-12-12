import Foundation
import Testing
@testable import LedgeCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func info(_ source: MusicSource, playing: Bool?) -> NowPlayingInfo {
    NowPlayingInfo(source: source, playing: playing, title: "T")
}

@Suite struct NowPlayingTests {
    // Checks that the selector takes the source in the table, a playing or a paused one, and nil for an empty table.
    // With the one source `chrome`, the choice between two sources cannot occur.
    @Test func selector() {
        #expect(MusicSource.allCases == [.chrome])
        #expect(NowPlayingSelector.active([.chrome: info(.chrome, playing: true)], lastChanged: nil) == .chrome)
        #expect(NowPlayingSelector.active([.chrome: info(.chrome, playing: false)], lastChanged: .chrome) == .chrome)
        #expect(NowPlayingSelector.active([.chrome: info(.chrome, playing: nil)], lastChanged: nil) == .chrome)
        #expect(NowPlayingSelector.active([:], lastChanged: .chrome) == nil)
    }

    // Checks that the position advances while the track plays, and stays in 0 to the duration.
    @Test func positionAdvancesWhilePlaying() {
        var playing = NowPlayingInfo(source: .chrome, playing: true, duration: 215, position: 42.5, positionAt: t0)
        #expect(playing.position(at: t0.addingTimeInterval(10)) == 52.5)
        #expect(playing.position(at: t0.addingTimeInterval(1000)) == 215)
        #expect(playing.position(at: t0.addingTimeInterval(-100)) == 0)
        playing.playing = false
        #expect(playing.position(at: t0.addingTimeInterval(10)) == 42.5)
        // A source that cannot tell does not advance.
        playing.playing = nil
        #expect(playing.position(at: t0.addingTimeInterval(10)) == 42.5)
        let noPosition = NowPlayingInfo(source: .chrome, playing: true, duration: 215, positionAt: t0)
        #expect(noPosition.position(at: t0.addingTimeInterval(10)) == nil)
    }

    // Checks the JSON form: a date is a number, an absent field is not in the object, and a round trip is equal.
    @Test func infoJSON() throws {
        let value = NowPlayingInfo(source: .chrome, playing: true, title: "Song", duration: 215, position: 42.5, positionAt: t0)
        let data = try LedgeJSON.encoder().encode(value)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["positionAt"] as? Double == 1_000_000)
        #expect(object["source"] as? String == "chrome")
        #expect(object["playing"] as? Bool == true)
        #expect(Set(object.keys) == ["source", "playing", "title", "duration", "position", "positionAt"])
        #expect(try LedgeJSON.decoder().decode(NowPlayingInfo.self, from: data) == value)

        // A nil playing field is absent from the object.
        let unknown = try LedgeJSON.encoder().encode(NowPlayingInfo(source: .chrome, title: "Song"))
        let unknownObject = try #require(try JSONSerialization.jsonObject(with: unknown) as? [String: Any])
        #expect(Set(unknownObject.keys) == ["source", "title"])
        #expect(try LedgeJSON.decoder().decode(NowPlayingInfo.self, from: unknown).playing == nil)

        // The controls field is in the object only when it is set.
        let blocked = try LedgeJSON.encoder().encode(NowPlayingInfo(source: .chrome, title: "Song", controls: "accessibility"))
        let blockedObject = try #require(try JSONSerialization.jsonObject(with: blocked) as? [String: Any])
        #expect(Set(blockedObject.keys) == ["source", "title", "controls"])
        #expect(blockedObject["controls"] as? String == "accessibility")
        #expect(try LedgeJSON.decoder().decode(NowPlayingInfo.self, from: blocked).controls == "accessibility")
    }

    // Checks that the bounds cut long text, keep only a short https artwork URL with a host, and drop numbers that JSON cannot hold.
    @Test func boundsAreApplied() {
        let long = String(repeating: "a", count: 1000)
        let raw = NowPlayingInfo(
            source: .chrome, playing: true, title: long, artist: long, album: long,
            artworkUrl: "https://example.com/" + String(repeating: "b", count: 3000), duration: .infinity,
            position: .nan, permission: long, controls: long)
        let bounded = raw.bounded()
        #expect(bounded.controls?.count == 300)
        #expect(bounded.title?.count == 300)
        #expect(bounded.artist?.count == 300)
        #expect(bounded.album?.count == 300)
        #expect(bounded.permission?.count == 300)
        // A URL above 2048 bytes is dropped, not cut.
        #expect(bounded.artworkUrl == nil)
        let limit = "https://example.com/" + String(repeating: "b", count: 2048 - 20)
        #expect(NowPlayingInfo(source: .chrome, artworkUrl: limit).bounded().artworkUrl == limit)
        #expect(NowPlayingInfo(source: .chrome, artworkUrl: limit + "b").bounded().artworkUrl == nil)
        #expect(bounded.duration == nil)
        #expect(bounded.position == nil)
        for url in ["http://example.com/a.jpg", "file:///tmp/a.jpg", "not a url", "javascript:alert(1)", "https:///a.jpg", "https:a.jpg"] {
            #expect(NowPlayingInfo(source: .chrome, playing: true, artworkUrl: url).bounded().artworkUrl == nil, "\(url)")
        }
        let https = "https://example.com/a.png"
        #expect(NowPlayingInfo(source: .chrome, playing: true, artworkUrl: https).bounded().artworkUrl == https)
    }
}
