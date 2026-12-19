import LedgeCore
import SwiftUI

public enum AttentionWidget: BuiltInWidget {
    public static let type = "core.attention"
    public static let displayName = "Needs you"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 8, rows: 4))
    public struct Config: Decodable, Sendable {
        public var showAll: Bool?
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        AttentionTile(context: context, showAll: config.showAll == true)
    }
}

private struct AttentionTile: View {
    let context: WidgetContext
    @State private var observer: TopicObserver
    @State private var page: Int? = 0
    @State private var showAll = false
    private var u: CGFloat { context.metrics.unit }

    init(context: WidgetContext, showAll: Bool) {
        _showAll = State(initialValue: showAll)
        self.context = context
        _observer = State(initialValue: TopicObserver(store: context.state, topic: Attention.topic))
    }

    var body: some View {
        Group {
            if let feed = try? observer.entry?.value.decode(Attention.self) {
                inbox(feed)
            } else {
                PlaceholderText(text: "Session data unavailable", unit: u)
            }
        }
        .font(.system(size: 18 * u))
        .foregroundStyle(WidgetTheme.primary)
        .lineLimit(1)
        .padding(WidgetTheme.padding * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: u)
        .task { await observer.run() }
    }

    private func tab(_ label: String, count: Int, all: Bool) -> some View {
        Button {
            showAll = all
            page = 0
        } label: {
            Text("\(label)  \(count)")
                .font(.system(size: 18 * u, weight: .semibold).monospacedDigit())
                .foregroundStyle(showAll == all ? WidgetTheme.primary : WidgetTheme.secondary)
                .padding(.horizontal, 14 * u)
                .frame(height: 44 * u)
                .background(showAll == all ? WidgetTheme.fill : Color.clear, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }

    private func inbox(_ feed: Attention) -> some View {
        let all = feed.rows + feed.sessions
        let rows = showAll ? all : feed.rows
        let pages = max(1, (rows.count + 2) / 3)
        let current = min(page ?? 0, pages - 1)
        let start = current * 3
        return VStack(spacing: 0) {
            HStack(spacing: 6 * u) {
                tab("Needs you", count: feed.rows.count, all: false)
                tab("All", count: all.count, all: true)
                Spacer()
                if !feed.unavailable.isEmpty {
                    Text(feed.unavailable.joined(separator: " + ") + " unavailable")
                        .foregroundStyle(WidgetTheme.orange)
                }
                if pages > 1 {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { page = (current + 1) % pages }
                    } label: {
                        Text("\(start + 1)–\(min(start + 3, rows.count)) of \(rows.count)  ›")
                            .monospacedDigit()
                            .padding(.horizontal, 12 * u)
                            .frame(height: 44 * u)
                            .background(WidgetTheme.fill, in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .frame(height: 44 * u)
            if rows.isEmpty {
                VStack(spacing: 8 * u) {
                    Image(systemName: feed.unavailable.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.system(size: 42 * u, weight: .medium))
                        .foregroundStyle(feed.unavailable.isEmpty ? WidgetTheme.green : WidgetTheme.orange)
                    Text(feed.unavailable.isEmpty ? (showAll ? "No open sessions" : "All caught up") : "Partial session data")
                        .font(.system(size: 28 * u, weight: .semibold))
                    if !all.isEmpty {
                        let claude = all.count { $0.provider == "Claude" }
                        Text("\(claude) Claude · \(all.count - claude) Codex")
                            .foregroundStyle(WidgetTheme.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { showAll = true }
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<pages, id: \.self) { index in
                            let offset = 3 * index
                            TimelineView(.periodic(from: .now, by: 1)) { clock in
                                VStack(spacing: 0) {
                                    // Keep the same row height on a partial page.
                                    ForEach(0..<3, id: \.self) { slot in
                                        let i = offset + slot
                                        if i < rows.count {
                                            request(rows[i], now: clock.date)
                                                .overlay(alignment: .top) {
                                                    if slot > 0 { WidgetTheme.separator.frame(height: max(1, u)) }
                                                }
                                        } else {
                                            Color.clear.allowsHitTesting(false)
                                        }
                                    }
                                }
                            }
                            .containerRelativeFrame(.vertical)
                            .id(index)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $page)
                .id(showAll)
            }
        }
        .onChange(of: feed.rows.count) { old, new in
            if new > old { showAll = false }
            page = 0
        }
    }

    private func request(_ row: Attention.Request, now: Date) -> some View {
        let question = row.kind == "user_input"
        let review = row.kind.contains("review")
        let session = ["Open", "Active", "Idle"].contains(row.kind)
        let tint = row.kind == "Active" ? WidgetTheme.green : WidgetTheme.secondary
        let color = session ? tint : question ? WidgetTheme.highlight : review ? WidgetTheme.secondary : WidgetTheme.orange
        return Button {
            if let link = row.link {
                Task { _ = await context.actions.run(.openURL(link)) }
            } else if let app = row.terminal {
                if let pane = row.pane {
                    (context.apps as? any PaneActivating)?.activatePane(pane, terminal: app)
                } else {
                    context.apps?.activateRunningApp(bundleID: app)
                }
            }
        } label: {
            HStack(spacing: 14 * u) {
                Image(systemName: session ? (row.kind == "Active" ? "waveform" : "terminal") : question ? "questionmark" : review ? "checkmark" :
                    row.kind.contains("approval") ? "lock" : "exclamationmark")
                    .font(.system(size: 20 * u, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 42 * u, height: 42 * u)
                    .background(color.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4 * u) {
                    Text(verbatim: row.title)
                        .font(.system(size: 23 * u, weight: .semibold))
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6 * u) {
                        Text(verbatim: row.project + " ·").layoutPriority(-1)
                        Text(verbatim: row.provider)
                            .foregroundStyle(row.provider == "Claude" ? WidgetTheme.orange : WidgetTheme.highlight)
                            .layoutPriority(1)
                        Text(verbatim: "· " + row.source)
                    }
                    .foregroundStyle(WidgetTheme.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3 * u) {
                    if session { Text(verbatim: row.kind).foregroundStyle(color) }
                    Text(verbatim: ClaudeSessionsWidget.elapsedText(since: row.since, now: now))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.secondary)
                }
                .layoutPriority(1)
                if row.link != nil || row.terminal != nil {
                    Image(systemName: "chevron.right").foregroundStyle(WidgetTheme.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
