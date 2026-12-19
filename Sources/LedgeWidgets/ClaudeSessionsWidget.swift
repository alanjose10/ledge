import LedgeCore
import SwiftUI

/// One row for each Claude Code session, from the `claude.session.<id>` topics (§10.5).
public enum ClaudeSessionsWidget: BuiltInWidget {
    public static let type = "claude.sessions"
    public static let displayName = "Claude Code sessions"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 8, rows: 4))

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
        /// Only a valid tmux session name, else nil.
        var tmux: String?
    }

    static func rowName(_ row: Row) -> String {
        ClaudeSession.displayName(project: row.project, tmux: row.tmux)
    }

    /// A value that does not decode to a `ClaudeSession` is skipped. Order: the state, then the most recent `since`,
    /// then the id.
    static func rows(from entries: [StateEntry]) -> [Row] {
        entries.compactMap { entry -> Row? in
            guard let session = try? entry.value.decode(ClaudeSession.self) else { return nil }
            return Row(
                id: entry.topic.name, project: session.project, title: session.title, state: session.state,
                since: session.since, message: session.message,
                terminal: session.terminal.flatMap { ClaudeSession.isValidTerminal($0) ? $0 : nil },
                tmux: session.tmux.flatMap { ClaudeSession.isValidTmuxName($0) ? $0 : nil })
        }
        .sorted { a, b in
            if a.state != b.state { return rank(a.state) < rank(b.state) }
            if a.since != b.since { return a.since > b.since }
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

    /// A needs-you row has a tint behind the full row and a strong project name.
    static func isEmphasized(_ state: ClaudeSessionState) -> Bool {
        state == .needsYou
    }

    /// The fixed word at the right of a needs-you row. Only a tile of 10 or more columns has the width for it.
    static func stateWord(_ state: ClaudeSessionState, size: GridSize) -> String? {
        state == .needsYou && size.columns >= 10 ? "needs you" : nil
    }

    /// The sizes of one row, in multiples of the grid unit.
    struct RowStyle: Equatable {
        var fontSize: CGFloat
        var dotSize: CGFloat
        var spacing: CGFloat
        var rowHeight: CGFloat
        var inset: CGFloat
        /// The space above and below the tint of a row.
        var gap: CGFloat
        var cornerRadius: CGFloat
    }

    /// A person reads a tall tile from a distance, so its rows are about 1.36 times larger than in a 4-row tile.
    static func rowStyle(for size: GridSize) -> RowStyle {
        size.rows >= 5
            ? RowStyle(fontSize: 30, dotSize: 19, spacing: 16, rowHeight: 60, inset: 14, gap: 3, cornerRadius: 14)
            : RowStyle(fontSize: 22, dotSize: 14, spacing: 12, rowHeight: 44, inset: 10, gap: 2, cornerRadius: 10)
    }

    // The fixed parts of the tile above the list, in grid units. The tile view uses the same values.
    static let tilePadding: CGFloat = WidgetTheme.padding
    static let headerHeight: CGFloat = 36
    static let headerSpacing: CGFloat = 8

    /// The number of whole rows, the "+N more" line included, in the list of a tile of this size.
    static func rowsThatFit(size: GridSize, metrics: GridMetrics) -> Int {
        guard metrics.unit > 0 else { return 0 }
        // The 4-unit inset of `GridMetrics.rect(for:)` on each side.
        let tileHeight = metrics.cell.height / metrics.unit * CGFloat(size.rows) - 8
        let listHeight = tileHeight - 2 * tilePadding - headerHeight - headerSpacing
        return capacity(height: listHeight, rowHeight: rowStyle(for: size).rowHeight)
    }

    static let expandedHeight: CGFloat = 100

    static func expandsRows(size: GridSize, count: Int, capacity: Int) -> Bool {
        size.rows >= 5 && CGFloat(count) * expandedHeight <= CGFloat(capacity) * rowStyle(for: size).rowHeight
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
        case .needsYou: WidgetTheme.orange
        case .working: WidgetTheme.blue
        case .done: WidgetTheme.green
        case .idle: WidgetTheme.gray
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
    private var style: ClaudeSessionsWidget.RowStyle { ClaudeSessionsWidget.rowStyle(for: context.size) }
    private var rowHeight: CGFloat { style.rowHeight * unit }

    var body: some View {
        let rows = ClaudeSessionsWidget.rows(from: observer.entries)
        VStack(alignment: .leading, spacing: ClaudeSessionsWidget.headerSpacing * unit) {
            header(needsYou: ClaudeSessionsWidget.needsYouCount(rows))
            if rows.isEmpty {
                PlaceholderText(text: "No sessions", unit: unit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let capacity = ClaudeSessionsWidget.rowsThatFit(size: context.size, metrics: context.metrics)
                // Only the rows show a time, so only they follow the clock.
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    list(rows, capacity: capacity, now: timeline.date)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(ClaudeSessionsWidget.tilePadding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func header(needsYou count: Int) -> some View {
        HStack(spacing: 12 * unit) {
            Image(systemName: "terminal")
                .font(.system(size: 18 * unit, weight: .semibold))
                .foregroundStyle(WidgetTheme.secondary)
                .accessibilityHidden(true)
            TileCaption(text: "Claude Code", unit: unit)
            Spacer(minLength: 0)
            if count > 0 {
                Text("\(count) to review")
                    .font(.system(size: 19 * unit, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(WidgetTheme.orange)
                    .padding(.horizontal, 10 * unit)
                    .padding(.vertical, 2 * unit)
                    .background(WidgetTheme.orange.opacity(0.13), in: Capsule())
            }
        }
        .lineLimit(1)
        // A fixed height keeps `rowsThatFit` equal to the real list height.
        .frame(height: ClaudeSessionsWidget.headerHeight * unit)
    }

    private func list(_ rows: [ClaudeSessionsWidget.Row], capacity: Int, now: Date) -> some View {
        let visible = StatusListWidget.visibleRows(itemCount: rows.count, capacity: capacity)
        let expanded = ClaudeSessionsWidget.expandsRows(size: context.size, count: rows.count, capacity: capacity)
        return VStack(alignment: .leading, spacing: 0) {
            let shown = Array(rows.prefix(visible.shown))
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                rowView(row, expanded: expanded, now: now)
                    .overlay(alignment: .top) {
                        // A tinted row has its own edge, so a line next to it is noise.
                        if index > 0, !ClaudeSessionsWidget.isEmphasized(row.state),
                            !ClaudeSessionsWidget.isEmphasized(shown[index - 1].state)
                        {
                            WidgetTheme.separator
                                .frame(height: max(1, unit))
                                .padding(.leading, (style.inset + (expanded ? 46 : style.dotSize + 5) + style.spacing) * unit)
                        }
                    }
            }
            if visible.more > 0 {
                Text(verbatim: ClaudeSessionsWidget.overflowText(more: visible.more))
                    .foregroundStyle(WidgetTheme.secondary)
                    .padding(.horizontal, style.inset * unit)
                    .frame(height: rowHeight)
            }
        }
        .font(.system(size: style.fontSize * unit))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private func statusSymbol(_ state: ClaudeSessionState) -> String {
        switch state {
        case .needsYou: "exclamationmark.circle.fill"
        case .working: "waveform"
        case .done: "checkmark.circle"
        case .idle: "moon"
        }
    }

    private func expandedRow(_ row: ClaudeSessionsWidget.Row, now: Date) -> some View {
        let tint = ClaudeSessionsWidget.color(row.state)
        let label = switch row.state {
        case .needsYou: "Needs you"
        case .working: "Active"
        case .done: "Done"
        case .idle: "Idle"
        }
        return HStack(spacing: style.spacing * unit) {
            Image(systemName: statusSymbol(row.state))
                .font(.system(size: 22 * unit, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 46 * unit, height: 46 * unit)
                .background(tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5 * unit) {
                Text(verbatim: ClaudeSessionsWidget.rowName(row))
                    .font(.system(size: 25 * unit, weight: .semibold))
                    .foregroundStyle(WidgetTheme.primary)
                if let detail = ClaudeSessionsWidget.detailText(row) {
                    Text(verbatim: detail)
                        .font(.system(size: 18 * unit))
                        .foregroundStyle(WidgetTheme.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 5 * unit) {
                Text(verbatim: label)
                    .font(.system(size: 19 * unit, weight: .semibold))
                    .foregroundStyle(tint)
                Text(verbatim: ClaudeSessionsWidget.elapsedText(since: row.since, now: now))
                    .font(.system(size: 18 * unit).monospacedDigit())
                    .foregroundStyle(WidgetTheme.secondary)
            }
            .layoutPriority(1)
        }
    }

    private func compactRow(_ row: ClaudeSessionsWidget.Row, now: Date) -> some View {
        HStack(spacing: style.spacing * unit) {
            Image(systemName: statusSymbol(row.state))
                .font(.system(size: (style.dotSize + 3) * unit, weight: .semibold))
                .foregroundStyle(ClaudeSessionsWidget.color(row.state))
                .frame(width: (style.dotSize + 5) * unit)
                .accessibilityLabel(Text(verbatim: row.state.rawValue))
            Text(verbatim: ClaudeSessionsWidget.rowName(row))
                .font(.system(size: style.fontSize * 0.87 * unit, weight: .semibold))
                .frame(width: (context.size.columns >= 10 ? 175 : 144) * unit, alignment: .leading)
                .foregroundStyle(WidgetTheme.primary)
            if let detail = ClaudeSessionsWidget.detailText(row) {
                Text(verbatim: detail)
                    .font(.system(size: style.fontSize * 0.67 * unit))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(WidgetTheme.secondary)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 8 * unit)
            if let word = ClaudeSessionsWidget.stateWord(row.state, size: context.size) {
                Text(verbatim: word)
                    .font(.system(size: style.fontSize * 0.68 * unit, weight: .semibold))
                    .foregroundStyle(ClaudeSessionsWidget.color(row.state))
                    .layoutPriority(1)
            }
            Text(verbatim: ClaudeSessionsWidget.elapsedText(since: row.since, now: now))
                .font(.system(size: style.fontSize * 0.7 * unit, weight: .medium).monospacedDigit())
                .foregroundStyle(WidgetTheme.secondary)
                .layoutPriority(1)
        }
    }

    private func rowView(_ row: ClaudeSessionsWidget.Row, expanded: Bool, now: Date) -> some View {
        Button {
            ClaudeSessionsWidget.tap(row, context: context)
        } label: {
            let emphasized = ClaudeSessionsWidget.isEmphasized(row.state)
            Group {
                if expanded {
                    expandedRow(row, now: now)
                } else {
                    compactRow(row, now: now)
                }
            }
            .padding(.horizontal, style.inset * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if emphasized {
                    RoundedRectangle(cornerRadius: style.cornerRadius * unit, style: .continuous)
                        .fill(ClaudeSessionsWidget.color(row.state).opacity(0.12))
                }
            }
            .padding(.vertical, style.gap * unit)
            .frame(height: expanded ? ClaudeSessionsWidget.expandedHeight * unit : rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
