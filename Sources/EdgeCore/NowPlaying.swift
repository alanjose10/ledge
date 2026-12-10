import Foundation

public enum MediaCommand: String, Sendable, Codable, CaseIterable {
    case toggle, next, previous
}

public enum MusicSource: String, Sendable, Codable, CaseIterable {
    case spotify, music
}

/// The value of `core.now-playing`. The text fields come from a music app, so they are untrusted.
public struct NowPlayingInfo: Sendable, Equatable, Codable {
    public static let maxText = 300
    public static let maxArtworkURL = 2048

    public var source: MusicSource
    public var playing: Bool
    public var title: String?
    public var artist: String?
    public var album: String?
    public var artworkUrl: String?
    /// Seconds.
    public var duration: Double?
    /// Seconds from the start of the track, at `positionAt`.
    public var position: Double?
    public var positionAt: Date?
    /// "denied" when the app does not let the dashboard read it, else absent.
    public var permission: String?

    public init(
        source: MusicSource, playing: Bool, title: String? = nil, artist: String? = nil, album: String? = nil,
        artworkUrl: String? = nil, duration: Double? = nil, position: Double? = nil, positionAt: Date? = nil,
        permission: String? = nil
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
    }

    /// The position at `now`: it advances from `positionAt` while the track plays. Clamped to 0 to the duration.
    public func position(at now: Date) -> Double? {
        guard let position else { return nil }
        var value = position
        if playing, let positionAt { value += now.timeIntervalSince(positionAt) }
        if let duration { value = min(value, duration) }
        return max(0, value)
    }

    /// The info with each text cut, an artwork URL kept only for `https`, and each number that JSON cannot
    /// hold removed. The service publishes only bounded infos.
    public func bounded() -> NowPlayingInfo {
        var info = self
        info.title = title.map { ClaudeHookEvent.cut($0, Self.maxText) }
        info.artist = artist.map { ClaudeHookEvent.cut($0, Self.maxText) }
        info.album = album.map { ClaudeHookEvent.cut($0, Self.maxText) }
        info.permission = permission.map { ClaudeHookEvent.cut($0, Self.maxText) }
        info.artworkUrl = artworkUrl.map { ClaudeHookEvent.cut($0, Self.maxArtworkURL) }.flatMap { text in
            URL(string: text)?.scheme?.lowercased() == "https" ? text : nil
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
