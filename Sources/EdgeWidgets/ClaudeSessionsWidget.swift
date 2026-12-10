import EdgeCore
import SwiftUI

/// One row for each Claude Code session, from the `claude.session.<id>` topics (§10.5).
public enum ClaudeSessionsWidget: BuiltInWidget {
    public static let type = "claude.sessions"
    public static let displayName = "Claude Code sessions"
    public static let sizeRule = SizeRule.fixed([
        GridSize(columns: 4, rows: 2), GridSize(columns: 4, rows: 4), GridSize(columns: 6, rows: 4),
    ])

    static let pattern = TopicPattern.prefix("claude.session.")

    /// No fields. Unknown fields are ignored.
    public struct Config: Decodable, Sendable {
        public init() {}
        public init(from decoder: any Decoder) throws {}
    }

    struct Row: Equatable, Identifiable {
        /// The topic name, which is unique.
        var id: String
        var project: String
        var title: String?
        var state: ClaudeSessionState
        var since: Date
        var message: String?
        /// Only a valid bundle identifier, else nil.
        var terminal: String?
    }

    /// A value that does not decode to a `ClaudeSession` is skipped. Order: the state, then the oldest `since`, then the id.
    static func rows(from entries: [StateEntry]) -> [Row] {
        entries.compactMap { entry -> Row? in
            guard let session = try? entry.value.decode(ClaudeSession.self) else { return nil }
            return Row(
                id: entry.topic.name, project: session.project, title: session.title, state: session.state,
                since: session.since, message: session.message,
                terminal: session.terminal.flatMap { ClaudeSession.isValidTerminal($0) ? $0 : nil })
        }
        .sorted { a, b in
            if a.state != b.state { return rank(a.state) < rank(b.state) }
            if a.since != b.since { return a.since < b.since }
            return a.id < b.id
        }
    }

    private static func rank(_ state: ClaudeSessionState) -> Int {
        switch state {
        case .needsYou: 0
        case .working: 1
        case .done: 2
        case .idle: 3
        }
    }

    static func needsYouCount(_ rows: [Row]) -> Int {
        rows.count { $0.state == .needsYou }
    }

    /// The dimmed text of a row: the title, but in `needs-you` the message wins.
    static func detailText(_ row: Row) -> String? {
        row.state == .needsYou ? row.message ?? row.title : row.title ?? row.message
    }

    // A `since` from state can be far in the past, and `Int(_:)` traps on a value above `Int.max`.
    private static let maxElapsed: TimeInterval = 100 * 365 * 86_400

    /// `<n>s` below a minute, `<n>m` below an hour, else `<h>h <m>m`. A negative time is `0s`.
    static func elapsedText(since: Date, now: Date) -> String {
        let interval = now.timeIntervalSince(since)
        let seconds = interval > 0 ? Int(min(interval, maxElapsed)) : 0
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }

    /// The number of whole rows in the height. A height or row height that is not usable gives 0.
    static func capacity(height: CGFloat, rowHeight: CGFloat) -> Int {
        guard height.isFinite, height > 0, rowHeight.isFinite, rowHeight > 0 else { return 0 }
        return Int(min(height / rowHeight, 1000))
    }

    static func overflowText(more: Int) -> String {
        "+\(more) more"
    }

    static func color(_ state: ClaudeSessionState) -> Color {
        switch state {
        case .needsYou: .orange
        case .working: .accentColor
        case .done: .green
        case .idle: .gray
        }
    }

    /// The terminal comes from untrusted state, so it goes only to the activator and only when it is a valid bundle
    /// identifier. A row with no terminal does nothing.
    @MainActor static func tap(_ row: Row, context: WidgetContext) {
        guard let terminal = row.terminal, ClaudeSession.isValidTerminal(terminal) else { return }
        context.apps?.activateRunningApp(bundleID: terminal)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        ClaudeSessionsTile(context: context)
    }
}

private struct ClaudeSessionsTile: View {
    let context: WidgetContext

    @State private var observer: TopicGroupObserver

    init(context: WidgetContext) {
        self.context = context
        _observer = State(initialValue: TopicGroupObserver(store: context.state, pattern: ClaudeSessionsWidget.pattern))
    }

    private var unit: CGFloat { context.metrics.unit }
    private var rowHeight: CGFloat { 44 * unit }

    var body: some View {
        let rows = ClaudeSessionsWidget.rows(from: observer.entries)
        VStack(alignment: .leading, spacing: 8 * unit) {
            header(needsYou: ClaudeSessionsWidget.needsYouCount(rows))
            if rows.isEmpty {
                PlaceholderText(text: "No sessions", unit: unit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    let capacity = ClaudeSessionsWidget.capacity(height: proxy.size.height, rowHeight: rowHeight)
                    // Only the rows show a time, so only they follow the clock.
                    TimelineView(.periodic(from: .now, by: 30)) { timeline in
                        list(rows, capacity: capacity, now: timeline.date)
                    }
                }
            }
        }
        .padding(16 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func header(needsYou count: Int) -> some View {
        HStack(spacing: 12 * unit) {
            Text("Claude Code")
                .font(.system(size: 26 * unit, weight: .semibold))
                .foregroundStyle(.white)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 20 * unit, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10 * unit)
                    .padding(.vertical, 2 * unit)
                    .background(ClaudeSessionsWidget.color(.needsYou), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    private func list(_ rows: [ClaudeSessionsWidget.Row], capacity: Int, now: Date) -> some View {
        let visible = StatusListWidget.visibleRows(itemCount: rows.count, capacity: capacity)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.prefix(visible.shown)) { row in
                rowView(row, now: now)
            }
            if visible.more > 0 {
                Text(ClaudeSessionsWidget.overflowText(more: visible.more))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.horizontal, 10 * unit)
                    .frame(height: rowHeight)
            }
        }
        .font(.system(size: 22 * unit))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private func rowView(_ row: ClaudeSessionsWidget.Row, now: Date) -> some View {
        Button {
            ClaudeSessionsWidget.tap(row, context: context)
        } label: {
            HStack(spacing: 12 * unit) {
                Circle()
                    .fill(ClaudeSessionsWidget.color(row.state))
                    .frame(width: 14 * unit, height: 14 * unit)
                Text(row.project)
                    .fontWeight(.medium)
                    .foregroundStyle(.white)
                if let detail = ClaudeSessionsWidget.detailText(row) {
                    Text(detail)
                        .foregroundStyle(.white.opacity(0.5))
                        .layoutPriority(-1)
                }
                Spacer(minLength: 8 * unit)
                Text(ClaudeSessionsWidget.elapsedText(since: row.since, now: now))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                    .layoutPriority(1)
            }
            .padding(.horizontal, 10 * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if row.state == .needsYou {
                    RoundedRectangle(cornerRadius: 10 * unit)
                        .fill(ClaudeSessionsWidget.color(.needsYou).opacity(0.35))
                }
            }
            .padding(.vertical, 2 * unit)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
