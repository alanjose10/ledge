import Foundation

public enum MediaCommand: String, Sendable, Codable, CaseIterable {
    case toggle, next, previous
}

public enum MusicSource: String, Sendable, Codable, CaseIterable {
    case chrome
}

/// The value of `core.now-playing`. The text fields come from a music app, so they are untrusted.
public struct NowPlayingInfo: Sendable, Equatable, Codable {
    public static let maxText = 300
    public static let maxArtworkURL = 2048

    public var source: MusicSource
    /// nil when the source cannot tell. Chrome always gives nil.
    public var playing: Bool?
    public var title: String?
    public var artist: String?
    public var album: String?
    public var artworkUrl: String?
    /// Seconds.
    public var duration: Double?
    /// Seconds from the start of the track, at `positionAt`.
    public var position: Double?
    public var positionAt: Date?
    /// "denied" when the app does not let the dashboard read it, "ask" when the user did not answer the prompt yet,
    /// else absent.
    public var permission: String?
    /// "accessibility" when the last media command failed because the app has no Accessibility permission, and
    /// the permission was still absent at the last refresh. Else absent.
    public var controls: String?

    public init(
        source: MusicSource, playing: Bool? = nil, title: String? = nil, artist: String? = nil, album: String? = nil,
        artworkUrl: String? = nil, duration: Double? = nil, position: Double? = nil, positionAt: Date? = nil,
        permission: String? = nil, controls: String? = nil
    ) {
        self.source = source
        self.playing = playing
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkUrl = artworkUrl
        self.duration = duration
        self.position = position
        self.positionAt = positionAt
        self.permission = permission
        self.controls = controls
    }

    /// The position at `now`: it advances from `positionAt` while the track plays. Clamped to 0 to the duration.
    public func position(at now: Date) -> Double? {
        guard let position else { return nil }
        var value = position
        if playing == true, let positionAt { value += now.timeIntervalSince(positionAt) }
        if let duration { value = min(value, duration) }
        return max(0, value)
    }

    /// The info with each text cut, an artwork URL kept only for `https` with a host and at most
    /// `maxArtworkURL` bytes, and each number that JSON cannot hold removed. The service publishes only bounded
    /// infos.
    public func bounded() -> NowPlayingInfo {
        var info = self
        info.title = title.map { BoundedText.cut($0, max: Self.maxText) }
        info.artist = artist.map { BoundedText.cut($0, max: Self.maxText) }
        info.album = album.map { BoundedText.cut($0, max: Self.maxText) }
        info.permission = permission.map { BoundedText.cut($0, max: Self.maxText) }
        info.controls = controls.map { BoundedText.cut($0, max: Self.maxText) }
        // A cut URL is a different URL, so a long one is dropped.
        info.artworkUrl = artworkUrl.flatMap { text in
            guard text.utf8.count <= Self.maxArtworkURL, let url = URL(string: text),
                  url.scheme?.lowercased() == "https", let host = url.host(), !host.isEmpty else { return nil }
            return text
        }
        info.duration = duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        info.position = position.flatMap { $0.isFinite ? $0 : nil }
        info.positionAt = positionAt.flatMap { $0.timeIntervalSince1970.isFinite ? $0 : nil }
        return info
    }
}

public enum NowPlayingSelector {
    /// The source to show and to control. The one source that plays; if two play or none plays, `lastChanged`
    /// when it is in `infos`, else the first of `MusicSource.allCases` that is in `infos`.
    /// `lastChanged` is the source whose info changed last. nil when `infos` is empty.
    public static func active(_ infos: [MusicSource: NowPlayingInfo], lastChanged: MusicSource?) -> MusicSource? {
        let playing = MusicSource.allCases.filter { infos[$0]?.playing == true }
        if playing.count == 1 { return playing[0] }
        if let lastChanged, infos[lastChanged] != nil { return lastChanged }
        return MusicSource.allCases.first { infos[$0] != nil }
    }
}
