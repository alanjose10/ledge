import LedgeCore
import SwiftUI

/// A countdown that follows `timer.<widget id>` (spec 5.6). A tap sends `toggle`; a hold sends `reset`.
public enum TimerWidget: BuiltInWidget {
    public static let type = "core.timer"
    public static let displayName = "Timer"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 2, rows: 2))

    public typealias Config = TimerConfig

    struct BadID: Error, CustomStringConvertible {
        var description: String { "id must be a topic segment: a-z, 0-9, _ or -" }
    }

    /// The id names the topic, so an id that is not a topic segment gives an error tile.
    public static func checkID(_ id: String) throws {
        guard TimerConfig.topic(forWidgetID: id) != nil else { throw BadID() }
    }

    struct Display: Equatable {
        enum Phase { case idle, running, paused, finished }

        var phase: Phase
        var left: TimeInterval
        /// The elapsed part of the duration, from 0 to 1.
        var progress: Double
    }

    static func display(state: TimerState?, minutes: Int, now: Date) -> Display {
        switch state ?? .idle {
        case .idle:
            return Display(phase: .idle, left: TimeInterval(minutes) * 60, progress: 0)
        case .running(let duration, let endsAt):
            // A wall clock that stepped back gives more time than the duration; the tile shows the duration.
            let left = min(max(endsAt.timeIntervalSince(now), 0), duration)
            return Display(phase: .running, left: left, progress: progress(duration: duration, left: left))
        case .paused(let duration, let left):
            return Display(phase: .paused, left: left, progress: progress(duration: duration, left: left))
        case .finished:
            return Display(phase: .finished, left: 0, progress: 1)
        }
    }

    /// A start for 1 s ticks that puts a tick on each whole second before `endsAt`, so the text changes on time.
    static func tickStart(duration: TimeInterval, endsAt: Date) -> Date {
        endsAt.addingTimeInterval(-duration)
    }

    private static func progress(duration: TimeInterval, left: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        return min(max((duration - left) / duration, 0), 1)
    }

    /// Rounds up, so the text shows 0:00 only at the end.
    static func timeText(_ seconds: TimeInterval) -> String {
        // The bound keeps `Int` from overflow. A parsed state is never longer than 24 hours.
        let total = Int(min(max(seconds.isFinite ? seconds : 0, 0), 1e7).rounded(.up))
        let hours = total / 3600, minutes = total / 60 % 60, rest = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        return String(format: "%d:%02d", minutes, rest)
    }

    /// Only the smallest tile shows the ring in place of the label and the bar.
    static func showsDetail(_ size: GridSize) -> Bool {
        !(size.columns <= 2 && size.rows <= 2)
    }

    /// The font size of the time in grid units. A narrow tile has room for `H:MM:SS` only at a small size.
    static func timeSize(for size: GridSize) -> CGFloat {
        if size.columns <= 2 { return size.rows <= 2 ? 32 : 44 }
        return size.rows >= 3 ? 90 : 64
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        TimerTile(
            config: config, id: context.instanceID, size: context.size, unit: context.metrics.unit,
            actions: context.actions, state: context.state)
    }
}

private struct TimerTile: View {
    let config: TimerConfig
    let id: String
    let size: GridSize
    let unit: CGFloat
    let actions: any ActionDispatching

    @State private var observer: TopicObserver?
    @State private var busy = false
    @State private var failed = false
    @State private var pulsing = false

    init(
        config: TimerConfig, id: String, size: GridSize, unit: CGFloat, actions: any ActionDispatching,
        state: StateStore
    ) {
        self.config = config
        self.id = id
        self.size = size
        self.unit = unit
        self.actions = actions
        _observer = State(initialValue: TimerConfig.topic(forWidgetID: id).map { TopicObserver(store: state, topic: $0) })
    }

    private var timerState: TimerState? {
        observer?.entry.flatMap { TimerState(value: $0.value) }
    }

    private var timeSize: CGFloat { TimerWidget.timeSize(for: size) }

    var body: some View {
        let state = timerState
        PressTracker(onTap: { run(.toggle) }, onHold: hold, onCancel: { pulsing = false }) { isPressed in
            Group {
                if case .running(let duration, let endsAt) = state {
                    TimelineView(.periodic(from: TimerWidget.tickStart(duration: duration, endsAt: endsAt), by: 1)) { timeline in
                        face(TimerWidget.display(state: state, minutes: config.minutes, now: timeline.date))
                    }
                } else {
                    // Only a running timer depends on the clock.
                    face(TimerWidget.display(state: state, minutes: config.minutes, now: .now))
                }
            }
            .padding(WidgetTheme.padding * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .background {
                if case .finished = state {
                    WidgetTheme.tileShape(unit: unit)
                        .fill(WidgetTheme.timerFinished)
                        .phaseAnimator([0.3, 0.9]) { layer, opacity in
                            layer.opacity(opacity)
                        } animation: { _ in
                            .easeInOut(duration: 0.8)
                        }
                }
            }
            .modifier(TileLook(
                base: failed ? WidgetTheme.red : WidgetTheme.tileColor, unit: unit, isPressed: isPressed,
                isPulsing: pulsing))
        }
        .task { await observer?.run() }
    }

    @ViewBuilder private func face(_ display: TimerWidget.Display) -> some View {
        if TimerWidget.showsDetail(size) {
            VStack(alignment: .leading, spacing: 8 * unit) {
                HStack(spacing: 8 * unit) {
                    TileCaption(
                        text: config.label, unit: unit,
                        color: display.phase == .finished ? WidgetTheme.primary : WidgetTheme.secondary)
                    Spacer(minLength: 0)
                    if let status = status(display.phase) {
                        Text(verbatim: status)
                            .font(.system(size: 19 * unit, weight: .semibold))
                            .foregroundStyle(WidgetTheme.primary.opacity(0.8))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 12 * unit) {
                    time(display, size: timeSize)
                    if size.columns >= 4 {
                        Spacer(minLength: 0)
                        actionSymbol(display.phase, side: 48 * unit)
                    }
                }
                bar(display)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            ZStack {
                Circle().stroke(WidgetTheme.fill, lineWidth: 8 * unit)
                Circle()
                    .trim(from: 0, to: display.progress)
                    .stroke(color(display.phase), style: StrokeStyle(lineWidth: 8 * unit, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 4 * unit) {
                    time(display, size: timeSize)
                    actionSymbol(display.phase, side: 26 * unit)
                }
                .padding(.horizontal, 11 * unit)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func actionSymbol(_ phase: TimerWidget.Display.Phase, side: CGFloat) -> some View {
        let tint = phase == .paused ? WidgetTheme.primary : color(phase)
        let symbol = switch phase {
        case .idle, .paused: "play.fill"
        case .running: "pause.fill"
        case .finished: "arrow.counterclockwise"
        }
        return Image(systemName: symbol)
            .font(.system(size: side * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(tint.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }

    private func time(_ display: TimerWidget.Display, size: CGFloat) -> some View {
        Text(verbatim: TimerWidget.timeText(display.left))
            .font(.system(size: size * unit, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(display.phase == .paused ? WidgetTheme.secondary : WidgetTheme.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }

    private func bar(_ display: TimerWidget.Display) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(WidgetTheme.fill)
                if display.progress > 0 {
                    Capsule()
                        .fill(color(display.phase))
                        .frame(width: max(proxy.size.width * display.progress, proxy.size.height))
                }
            }
        }
        .frame(height: 8 * unit)
    }

    private func status(_ phase: TimerWidget.Display.Phase) -> String? {
        switch phase {
        case .idle, .running: nil
        case .paused: "Paused"
        case .finished: "Done"
        }
    }

    private func color(_ phase: TimerWidget.Display.Phase) -> Color {
        switch phase {
        case .idle, .running: WidgetTheme.highlight
        case .paused: WidgetTheme.gray
        case .finished: WidgetTheme.primary
        }
    }

    private func run(_ op: TimerOp) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            let result = await actions.run(.timer(id: id, op: op))
            busy = false
            if case .failure = result {
                failed = true
                try? await Task.sleep(for: .milliseconds(600))
                failed = false
            }
        }
    }

    private func hold() async {
        run(.reset)
        pulsing = true
        try? await Task.sleep(for: .milliseconds(100))
        pulsing = false
    }
}
