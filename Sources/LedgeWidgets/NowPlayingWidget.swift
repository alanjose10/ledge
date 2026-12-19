import LedgeCore
import SwiftUI

/// The title of the track that plays in Google Chrome, and three media controls (§10.4).
public enum NowPlayingWidget: BuiltInWidget {
    public static let type = "core.now-playing"
    public static let displayName = "Now playing"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 6, rows: 4))

    /// The large look needs a wide and tall tile. A smaller tile has the room only for the small artwork.
    static func isLarge(_ size: GridSize) -> Bool {
        size.columns >= 12 && size.rows >= 7
    }

    /// The title font size in units.
    static func titleSize(for size: GridSize) -> CGFloat {
        isLarge(size) ? 40 : 30
    }

    /// The title has one line when a second line is under it, else two. The view cuts a longer title at the tail.
    static func titleLineLimit(_ track: Track) -> Int {
        track.secondLine == nil ? 2 : 1
    }

    /// The side of the artwork square in units. It sits at the left of the title, as in the player of iOS.
    static func artworkSide(for size: GridSize) -> CGFloat {
        isLarge(size) ? 220 : 88
    }

    /// No fields. Unknown fields are ignored.
    public struct Config: Decodable, Sendable {
        public init() {}
        public init(from decoder: any Decoder) throws {}
    }

    struct Track: Equatable {
        var title: String
        var artist: String?
        var artworkURL: URL?
        /// Kept whole: the position bar needs `position(at:)` for each tick.
        var info: NowPlayingInfo
        var icon: String
        /// `accessibilityText` when the info has `"controls": "accessibility"`, else nil.
        var controlsNote: String?

        /// The line under the title: the controls note first, else the artist.
        var secondLine: String? { controlsNote ?? artist }
    }

    enum Content: Equatable {
        case empty
        /// `denied` is true for the permission value "denied", false for "ask" (no answer yet) and any other value.
        case permissionNeeded(denied: Bool)
        case track(Track)

        /// Only a track with an artwork URL has an artwork area; the other states give the text the full width.
        var showsArtwork: Bool {
            if case .track(let track) = self { return track.artworkURL != nil }
            return false
        }
    }

    static let emptyText = "Nothing plays in Chrome"
    static let permissionText = "Allow Ledge to control Google Chrome"
    static let deniedText = "System Settings, Privacy & Security, Automation"
    // Before the first prompt the app is not in the Automation list yet, so only a tap on play/pause can help.
    static let askText = "Tap play/pause to allow Ledge to control Google Chrome"
    static let accessibilityText = "Allow Accessibility to use the controls"

    /// The lines of the permission state: the first is the title, the second (only when denied) the settings path.
    static func permissionLines(denied: Bool) -> [String] {
        denied ? [permissionText, deniedText] : [askText]
    }

    /// A value that is absent, does not decode, or has no title gives `.empty`.
    static func content(from value: JSONValue?) -> Content {
        guard let value, let info = try? value.decode(NowPlayingInfo.self) else { return .empty }
        if let permission = info.permission { return .permissionNeeded(denied: permission == "denied") }
        guard let title = nonEmpty(info.title) else { return .empty }
        return .track(Track(
            title: title, artist: nonEmpty(info.artist), artworkURL: artworkURL(info), info: info,
            icon: playPauseIcon(playing: info.playing),
            controlsNote: info.controls == "accessibility" ? accessibilityText : nil))
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    static func playPauseIcon(playing: Bool?) -> String {
        switch playing {
        case true?: "pause.fill"
        case false?: "play.fill"
        case nil: "playpause.fill"
        }
    }

    /// The icon of the play/pause control in this content.
    static func icon(of content: Content) -> String {
        if case .track(let track) = content { return track.icon }
        return playPauseIcon(playing: nil)
    }

    /// In the permission state only the toggle works: it makes the service ask for the permission. With the
    /// Accessibility note all three stay on, so a tap tries again.
    static func isEnabled(_ command: MediaCommand, in content: Content) -> Bool {
        switch content {
        case .empty: false
        case .permissionNeeded: command == .toggle
        case .track: true
        }
    }

    /// nil when the control is dimmed, else the result of the action.
    @MainActor static func send(
        _ command: MediaCommand, content: Content, actions: any ActionDispatching
    ) async -> Result<Void, ActionError>? {
        guard isEnabled(command, in: content) else { return nil }
        return await actions.run(.media(command))
    }

    /// The Chrome source gives no artwork, whatever the value holds.
    static func artworkURL(_ info: NowPlayingInfo) -> URL? {
        guard info.source != .chrome, let text = info.artworkUrl, let url = URL(string: text), url.scheme?.lowercased() == "https",
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// `m:ss`, or `h:mm:ss` from one hour. A negative or not finite time gives `0:00`.
    static func timeText(_ seconds: Double) -> String {
        let total = seconds.isFinite && seconds > 0 ? Int(min(seconds, 1e9)) : 0
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        if hours > 0 { return "\(hours):" + twoDigits(minutes) + ":" + twoDigits(rest) }
        return "\(minutes):" + twoDigits(rest)
    }

    private static func twoDigits(_ number: Int) -> String {
        number < 10 ? "0\(number)" : "\(number)"
    }

    /// The position, the duration and the bar fraction; nil when the duration is absent or 0.
    static func progress(_ info: NowPlayingInfo, at now: Date) -> (position: Double, duration: Double, fraction: Double)? {
        guard let duration = info.duration, duration.isFinite, duration > 0 else { return nil }
        let position = min(info.position(at: now) ?? 0, duration)
        return (position, duration, position / duration)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        NowPlayingTile(context: context)
    }
}

private struct NowPlayingTile: View {
    let context: WidgetContext

    @State private var observer: TopicObserver
    @State private var failed = false

    init(context: WidgetContext) {
        self.context = context
        _observer = State(initialValue: TopicObserver(store: context.state, topic: Topic("core.now-playing")!))
    }

    private var unit: CGFloat { context.metrics.unit }

    var body: some View {
        let content = NowPlayingWidget.content(from: observer.entry?.value)
        let big = NowPlayingWidget.isLarge(context.size)
        VStack(alignment: .leading, spacing: (big ? 22 : 12) * unit) {
            HStack(spacing: (big ? 24 : 16) * unit) {
                // The square always shows, with a note when there is no artwork, so the tile keeps its shape.
                artwork(content, side: NowPlayingWidget.artworkSide(for: context.size) * unit)
                VStack(alignment: .leading, spacing: 4 * unit) {
                    text(content)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if case .track(let track) = content, NowPlayingWidget.progress(track.info, at: .now) != nil {
                progressBar(track.info)
            }
            controls(content)
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileBackground(failed ? WidgetTheme.red : WidgetTheme.tileColor, unit: unit)
        .task { await observer.run() }
    }

    @ViewBuilder private func artwork(_ content: NowPlayingWidget.Content, side: CGFloat) -> some View {
        let glyph = ZStack {
            Rectangle().fill(
                LinearGradient(
                    colors: [WidgetTheme.highlight.opacity(0.25), WidgetTheme.blue.opacity(0.10)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            ForEach(1...3, id: \.self) { ring in
                Circle()
                    .stroke(WidgetTheme.highlight.opacity(0.12), lineWidth: unit)
                    .frame(width: side * (0.55 + CGFloat(ring) * 0.20))
            }
            Image(systemName: "music.note")
                .font(.system(size: side * 0.37, weight: .semibold))
                .foregroundStyle(WidgetTheme.highlight)
        }
        Group {
            if case .track(let track) = content, let url = track.artworkURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { glyph }
                }
            } else {
                glyph
            }
        }
        .frame(width: side, height: side)
        .clipShape(WidgetTheme.innerShape(unit: unit))
    }

    @ViewBuilder private func text(_ content: NowPlayingWidget.Content) -> some View {
        let titleSize = NowPlayingWidget.titleSize(for: context.size) * unit
        switch content {
        case .empty:
            Text(verbatim: "Not playing")
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(WidgetTheme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: NowPlayingWidget.emptyText)
                .font(.system(size: titleSize * 0.62, weight: .medium))
                .foregroundStyle(WidgetTheme.tertiary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .truncationMode(.tail)
        case .permissionNeeded(let denied):
            let lines = NowPlayingWidget.permissionLines(denied: denied)
            Text(verbatim: lines[0])
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(WidgetTheme.primary)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .truncationMode(.tail)
            if lines.count > 1 {
                Text(verbatim: lines[1])
                    .font(.system(size: titleSize * 0.7))
                    .foregroundStyle(WidgetTheme.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        case .track(let track):
            Text(verbatim: track.title)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(WidgetTheme.primary)
                .lineLimit(NowPlayingWidget.titleLineLimit(track))
                .truncationMode(.tail)
            if let line = track.secondLine {
                Text(verbatim: line)
                    .font(.system(size: titleSize * 0.7))
                    .foregroundStyle(WidgetTheme.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func progressBar(_ info: NowPlayingInfo) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if let progress = NowPlayingWidget.progress(info, at: timeline.date) {
                HStack(spacing: 10 * unit) {
                    Text(verbatim: NowPlayingWidget.timeText(progress.position))
                    ZStack(alignment: .leading) {
                        Capsule().fill(WidgetTheme.fill)
                        GeometryReader { bar in
                            Capsule().fill(WidgetTheme.highlight).frame(width: bar.size.width * progress.fraction)
                        }
                    }
                    .frame(height: 6 * unit)
                    Text(verbatim: NowPlayingWidget.timeText(progress.duration))
                }
                .font(.system(size: 17 * unit, weight: .medium).monospacedDigit())
                .foregroundStyle(WidgetTheme.secondary)
                .lineLimit(1)
            }
        }
    }

    private func controls(_ content: NowPlayingWidget.Content) -> some View {
        HStack(spacing: 0) {
            control("backward.fill", .previous, content)
            control(NowPlayingWidget.icon(of: content), .toggle, content)
            control("forward.fill", .next, content)
        }
        .frame(maxHeight: .infinity)
    }

    private func control(
        _ icon: String, _ command: MediaCommand, _ content: NowPlayingWidget.Content
    ) -> some View {
        let enabled = NowPlayingWidget.isEnabled(command, in: content)
        return Button {
            Task { @MainActor in
                if case .failure? = await NowPlayingWidget.send(command, content: content, actions: context.actions) {
                    failed = true
                    try? await Task.sleep(for: .milliseconds(600))
                    failed = false
                }
            }
        } label: {
            let isMain = command == .toggle
            let diameter = (NowPlayingWidget.isLarge(context.size) ? 104 : 80) * unit
            Image(systemName: icon)
                .font(.system(size: (isMain ? diameter * 0.39 : 32 * unit), weight: .semibold))
                .foregroundStyle(enabled ? (isMain ? WidgetTheme.tileColor : WidgetTheme.primary) : WidgetTheme.tertiary)
                .frame(width: diameter, height: diameter)
                .background {
                    if isMain {
                        Circle().fill(enabled ? WidgetTheme.primary : WidgetTheme.fill)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
    }
}
