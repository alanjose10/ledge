import LedgeCore
import SwiftUI

public enum GitHubWidget: BuiltInWidget {
    public static let type = "core.github"
    public static let displayName = "GitHub"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 4))
    public struct Config: Decodable, Sendable {
        public var showApproved: Bool?
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        GitHubTile(context: context, approved: config.showApproved == true)
    }
}

private struct GitHubTile: View {
    let context: WidgetContext
    @State private var observer: TopicObserver
    @State private var approved: Bool
    @State private var page: Int? = 0
    private var u: CGFloat { context.metrics.unit }

    init(context: WidgetContext, approved: Bool) {
        self.context = context
        _approved = State(initialValue: approved)
        _observer = State(initialValue: TopicObserver(store: context.state, topic: GitHubInbox.topic))
    }

    var body: some View {
        Group {
            if let feed = try? observer.entry?.value.decode(GitHubInbox.self) {
                inbox(feed)
            } else {
                PlaceholderText(text: "GitHub unavailable", unit: u)
            }
        }
        .lineLimit(1)
        .foregroundStyle(WidgetTheme.primary)
        .padding(14 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: u)
        .task { await observer.run() }
    }

    private func tab(_ label: String, _ count: Int, approved choice: Bool) -> some View {
        Button {
            approved = choice
            page = 0
        } label: {
            Text("\(label)  \(count)")
                .font(.system(size: 15 * u, weight: .semibold).monospacedDigit())
                .minimumScaleFactor(0.8)
                .foregroundStyle(choice == approved ? WidgetTheme.primary : WidgetTheme.secondary)
                .padding(.horizontal, 11 * u)
                .frame(height: 42 * u)
                .background(choice == approved ? WidgetTheme.fill : Color.clear, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }

    private func inbox(_ feed: GitHubInbox) -> some View {
        let rows = approved ? feed.approved.rows : feed.review.rows
        let pages = (rows.count + 2) / 3
        let current = min(page ?? 0, max(0, pages - 1))
        return VStack(spacing: 0) {
            HStack(spacing: 3 * u) {
                tab("Review", feed.review.total, approved: false)
                tab("Approved", feed.approved.total, approved: true)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { page = (current + 1) % max(1, pages) }
                } label: {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 20 * u, weight: .semibold))
                        .frame(width: 42 * u, height: 42 * u)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("GitHub, next page")
            }
            if rows.isEmpty {
                PlaceholderText(text: approved ? "No approved PRs" : "No reviews due", unit: u)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<pages, id: \.self) { index in
                            VStack(spacing: 0) {
                                ForEach(0..<3, id: \.self) { slot in
                                    let i = index * 3 + slot
                                    if i < rows.count {
                                        row(rows[i])
                                            .overlay(alignment: .top) {
                                                if slot > 0 { WidgetTheme.separator.frame(height: max(1, u)) }
                                            }
                                    } else {
                                        Color.clear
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
                .id(approved)
                if pages > 1 {
                    HStack(spacing: 4 * u) {
                        ForEach(0..<pages, id: \.self) { i in
                            Capsule().fill(i == current ? WidgetTheme.primary : WidgetTheme.fill)
                                .frame(width: (i == current ? 13 : 5) * u, height: 5 * u)
                        }
                    }
                }
            }
        }
    }

    private func row(_ item: GitHubInbox.Row) -> some View {
        let color = approved ? WidgetTheme.green : WidgetTheme.orange
        return Button {
            if let url = item.url { Task { _ = await context.actions.run(.openURL(url)) } }
        } label: {
            HStack(spacing: 9 * u) {
                Image(systemName: approved ? "checkmark" : "arrow.triangle.pull")
                    .font(.system(size: 16 * u, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 33 * u, height: 33 * u)
                    .background(color.opacity(0.13), in: Circle())
                VStack(alignment: .leading, spacing: 5 * u) {
                    Text(verbatim: item.title)
                        .font(.system(size: 16 * u, weight: .semibold))
                    HStack(spacing: 4 * u) {
                        Text(verbatim: String(item.repository.split(separator: "/").last ?? ""))
                        Text(verbatim: "#\(item.number)").layoutPriority(1)
                        Spacer(minLength: 1)
                        if approved {
                            Text(verbatim: item.checks.rawValue)
                                .foregroundStyle(checkColor(item.checks)).layoutPriority(1)
                        } else {
                            TimelineView(.periodic(from: .now, by: 60)) { clock in
                                Text(verbatim: item.age(now: clock.date))
                            }
                            .layoutPriority(1)
                        }
                    }
                    .font(.system(size: 13 * u, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13 * u, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func checkColor(_ checks: GitHubInbox.Checks) -> Color {
        switch checks {
        case .pass: WidgetTheme.green
        case .pending: WidgetTheme.orange
        case .failed: WidgetTheme.red
        case .noneReported: WidgetTheme.secondary
        }
    }
}
