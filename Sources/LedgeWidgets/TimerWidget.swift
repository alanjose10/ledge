import LedgeCore
import SwiftUI

/// A countdown that follows `timer.<widget id>`.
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
        typealias Phase = TimerPhase

        var phase: Phase
        var left: TimeInterval
        /// The elapsed part of the duration, from 0 to 1.
        var progress: Double
    }

    static func display(state: TimerState?, minutes: Int, now: Date) -> Display {
        switch state ?? .idle {
        case .idle:
            return Display(phase: .idle, left: TimeInterval(minutes) * 60, progress: 0)
        case .ready(let duration, _):
            return Display(phase: .idle, left: duration, progress: 0)
        case .running(let duration, let endsAt, _):
            // A wall clock that stepped back gives more time than the duration; the tile shows the duration.
            let left = min(max(endsAt.timeIntervalSince(now), 0), duration)
            return Display(phase: .running, left: left, progress: progress(duration: duration, left: left))
        case .paused(let duration, let left, _):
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
    static func timeSize(for size: GridSize, seconds: TimeInterval = 0) -> CGFloat {
        if !showsDetail(size) {
            // Match the countdown at the instant that a partial second rounds up to a full hour.
            let hours = seconds.rounded(.up) / 3600
            if hours >= 10 { return 21 }
            return hours >= 1 ? 25 : 36
        }
        if size.columns <= 2 { return 44 }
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
    @Environment(\.timerMenu) private var timerMenu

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

    private var compact: Bool { !TimerWidget.showsDetail(size) }

    var body: some View {
        let state = timerState
        PressTracker(onTap: { run(.toggle) }, onHold: hold, onCancel: { pulsing = false }) { isPressed in
            Group {
                if case .running(let duration, let endsAt, _) = state {
                    TimelineView(.periodic(from: TimerWidget.tickStart(duration: duration, endsAt: endsAt), by: 1)) { timeline in
                        element(TimerWidget.display(state: state, minutes: config.minutes, now: timeline.date))
                    }
                } else {
                    // Only a running timer depends on the clock.
                    element(TimerWidget.display(state: state, minutes: config.minutes, now: .now))
                }
            }
            .contentShape(Rectangle())
            .background {
                if case .finished = state {
                    WidgetTheme.tileShape(unit: unit)
                        .fill(WidgetTheme.timerFinished)
                        .phaseAnimator(compact ? [0.06, 0.25] : [0.3, 0.9]) { layer, opacity in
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

    /// The face as one element for VoiceOver. The press tracker is not a `Button`, so the tile gives its role,
    /// name and actions itself.
    private func element(_ display: TimerWidget.Display) -> some View {
        face(display)
            .padding((compact ? 14 : WidgetTheme.padding) * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: TileSpeech.timerName(label: config.label)))
            .accessibilityValue(Text(verbatim: TileSpeech.timerValue(phase: display.phase, left: display.left)))
            .accessibilityHint(Text(verbatim: TileSpeech.timerHint(phase: display.phase)))
            // The value changes each second. This trait tells VoiceOver not to announce each change.
            .accessibilityAddTraits(display.phase == .running ? [.isButton, .updatesFrequently] : .isButton)
            .accessibilityAction { run(.toggle) }
            .accessibilityAction(named: Text(verbatim: compact ? "Choose duration or reset" : "Reset")) {
                if compact { openMenu() } else { run(.reset) }
            }
    }

    @ViewBuilder private func face(_ display: TimerWidget.Display) -> some View {
        if !compact {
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
                    time(display)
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
                    time(display)
                    actionSymbol(display.phase, side: 30 * unit)
                }
                .padding(.horizontal, 11 * unit)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .help("Hold to choose a duration or reset the timer.")
        }
    }

    private func actionSymbol(_ phase: TimerWidget.Display.Phase, side: CGFloat) -> some View {
        let tint = phase == .paused && !compact ? WidgetTheme.primary : color(phase)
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

    private func time(_ display: TimerWidget.Display) -> some View {
        let fontSize = TimerWidget.timeSize(for: size, seconds: display.left)
        return Text(verbatim: TimerWidget.timeText(display.left))
            .font(.system(size: fontSize * unit, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(display.phase == .paused && !compact ? WidgetTheme.secondary : WidgetTheme.primary)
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
        case .paused: compact ? WidgetTheme.orange : WidgetTheme.gray
        case .finished: compact ? WidgetTheme.timerFinished : WidgetTheme.primary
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

    private func openMenu() {
        let duration = timerState?.duration ?? TimeInterval(config.minutes) * 60
        timerMenu.wrappedValue = TimerMenuRequest(id: id, config: config, duration: duration, run: run)
    }

    private func hold() async {
        if compact {
            openMenu()
            return
        }
        run(.reset)
        pulsing = true
        try? await Task.sleep(for: .milliseconds(100))
        pulsing = false
    }
}
