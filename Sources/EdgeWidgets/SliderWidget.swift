import CoreGraphics
import EdgeCore
import Foundation
import SwiftUI

/// The decisions of one touch on a slider tile. It has no view and no clock, so a test can reach it.
/// A tap never changes the level. Only a drag past the dead zone does.
struct SliderGesture: Equatable {
    enum Outcome: Equatable {
        case nothing
        case toggleMute
        case final(Double)
    }

    let start: CGPoint
    let startLevel: Double
    /// True when the touch starts on the icon and the icon mutes. Such a touch can only toggle the mute.
    let togglesMute: Bool
    let trackLength: CGFloat
    let deadZone: CGFloat
    private(set) var dragged = false

    init(
        start: CGPoint, startLevel: Double, onIcon: Bool, muteTap: Bool, trackLength: CGFloat, deadZone: CGFloat
    ) {
        self.start = start
        self.startLevel = startLevel
        self.togglesMute = onIcon && muteTap
        self.trackLength = trackLength
        self.deadZone = deadZone
    }

    /// False when the touch is not the one that made this gesture. A cancelled touch sends no end event, so a
    /// stale gesture must not own the next touch.
    func continues(touchStartingAt point: CGPoint) -> Bool { point == start }

    private func level(at point: CGPoint) -> Double {
        SliderMath.level(start: startLevel, dx: point.x - start.x, trackLength: trackLength, deadZone: deadZone)
    }

    /// The level to show and to offer, or nil while the touch is a tap, a vertical move or a mute touch.
    mutating func change(to point: CGPoint) -> Double? {
        if togglesMute {
            if !SliderMath.isTap(from: start, to: point, deadZone: deadZone) { dragged = true }
            return nil
        }
        if abs(point.x - start.x) > deadZone { dragged = true }
        return dragged ? level(at: point) : nil
    }

    mutating func end(at point: CGPoint, tile: CGSize) -> Outcome {
        _ = change(to: point)
        if togglesMute {
            let inside = CGRect(origin: .zero, size: tile).contains(point)
            return !dragged && inside ? .toggleMute : .nothing
        }
        return dragged ? .final(level(at: point)) : .nothing
    }
}

public enum SliderWidget: BuiltInWidget {
    public static let type = "core.slider"
    public static let displayName = "Slider"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 2, rows: 1))

    public typealias Config = SliderConfig

    static func symbol(control: LevelControl, level: Double, muted: Bool) -> String {
        switch control {
        case .edgeBrightness: "sun.max"
        case .volume:
            if muted { "speaker.slash" } else if level < 1.0 / 3 { "speaker.wave.1" } else if level < 2.0 / 3 { "speaker.wave.2" } else { "speaker.wave.3" }
        }
    }

    static func percentText(_ level: Double) -> String {
        "\(Int((level * 100).rounded()))%"
    }

    struct Display: Equatable {
        var level: Double?
        var muted: Bool
        var problem: String?
    }

    static func display(reading: LevelReading, dragLevel: Double?, control: LevelControl) -> Display {
        switch reading {
        case .level(let level, let muted): Display(level: dragLevel ?? level, muted: muted, problem: nil)
        case .problem: Display(level: dragLevel, muted: false, problem: control.problemText)
        }
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        SliderTile(config: config, unit: context.metrics.unit, actions: context.actions, state: context.state)
    }
}

private struct SliderTile: View {
    let config: SliderConfig
    let unit: CGFloat
    let actions: any ActionDispatching

    @State private var observer: TopicObserver
    @State private var gesture: SliderGesture?
    @State private var dragLevel: Double?
    // Resets by itself on a cancel, which sends no `onEnded`.
    @GestureState private var touching = false
    @State private var throttle = LevelThrottle<Double>(gap: LevelGaps.frameGap)

    private var padding: CGFloat { WidgetTheme.padding * unit }
    private var iconBox: CGFloat { 48 * unit }
    /// The icon and the space around it, in tile coordinates.
    private var iconHit: CGRect {
        CGRect(x: 0, y: 0, width: padding + iconBox + 12 * unit, height: 16 * unit + iconBox + 12 * unit)
    }

    init(config: SliderConfig, unit: CGFloat, actions: any ActionDispatching, state: StateStore) {
        self.config = config
        self.unit = unit
        self.actions = actions
        _observer = State(initialValue: TopicObserver(store: state, topic: config.control.topic))
    }

    private var reading: LevelReading { LevelReading.parse(observer.entry?.value) }

    var body: some View {
        let display = SliderWidget.display(reading: reading, dragLevel: dragLevel, control: config.control)
        GeometryReader { proxy in
            content(display)
                .padding(.horizontal, padding)
                .padding(.vertical, 16 * unit)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(drag(tile: proxy.size))
        }
        .tileBackground(unit: unit)
        .onChange(of: touching) { _, isTouching in
            if !isTouching {
                gesture = nil
                dragLevel = nil
            }
        }
        .task { await observer.run() }
    }

    private func content(_ display: SliderWidget.Display) -> some View {
        let level = display.level ?? 0
        return VStack(alignment: .leading, spacing: 12 * unit) {
            HStack(spacing: 12 * unit) {
                Image(systemName: SliderWidget.symbol(control: config.control, level: level, muted: display.muted))
                    .font(.system(size: 30 * unit, weight: .medium))
                    .foregroundStyle(display.problem == nil ? WidgetTheme.primary : WidgetTheme.tertiary)
                    .frame(width: iconBox, height: iconBox)
                Text(display.problem ?? config.label)
                    .lineLimit(1)
                    .foregroundStyle(display.problem == nil ? WidgetTheme.primary : WidgetTheme.secondary)
                Spacer(minLength: 0)
                if display.problem == nil {
                    Text(SliderWidget.percentText(level))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.secondary)
                }
            }
            .font(.system(size: 26 * unit, weight: .medium))
            .minimumScaleFactor(0.5)
            track(level: level, muted: display.muted, problem: display.problem != nil)
        }
    }

    private func track(level: Double, muted: Bool, problem: Bool) -> some View {
        Capsule()
            .fill(WidgetTheme.fill)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(WidgetTheme.blue)
                        .opacity(muted ? 0.35 : 1)
                        .frame(width: proxy.size.width * level)
                }
                .opacity(problem ? 0 : 1)
            }
            .frame(height: 18 * unit)
    }

    private func drag(tile: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if gesture?.continues(touchStartingAt: value.startLocation) != true {
                    gesture = nil
                    dragLevel = nil
                    guard case .level(let start, _) = reading else { return }
                    gesture = SliderGesture(
                        start: value.startLocation, startLevel: start,
                        onIcon: iconHit.contains(value.startLocation), muteTap: config.muteTap,
                        trackLength: max(1, tile.width - 2 * padding), deadZone: TouchTuning.dragDeadZone * unit)
                    throttle = LevelThrottle(gap: LevelGaps.frameGap)
                }
                guard var current = gesture else { return }
                let level = current.change(to: value.location)
                gesture = current
                guard let level else { return }
                dragLevel = level
                throttle.offer(level, final: false)
                if let sent = throttle.take(now: ProcessInfo.processInfo.systemUptime) {
                    send(.set(value: sent.value, final: false))
                }
            }
            .onEnded { value in
                defer {
                    gesture = nil
                    dragLevel = nil
                }
                guard var current = gesture else { return }
                switch current.end(at: value.location, tile: tile) {
                case .nothing: break
                case .toggleMute: send(.toggleMute)
                case .final(let level): send(.set(value: level, final: true))
                }
            }
    }

    private func send(_ op: LevelOp) {
        let action = Action.level(control: config.control, op: op)
        let actions = actions
        Task { _ = await actions.run(action) }
    }
}
