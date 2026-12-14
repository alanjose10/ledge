import CoreGraphics
import LedgeCore
import Foundation
import SwiftUI

/// The decisions of one touch on a slider tile. It has no view and no clock, so a test can reach it.
/// A tap never changes the level. Only a drag past the dead zone does, also a drag that starts on the icon.
struct SliderGesture: Equatable {
    enum Outcome: Equatable {
        case nothing
        case toggleMute
        case final(Double)
    }

    let start: CGPoint
    let startLevel: Double
    /// True when the touch starts on the icon and the icon mutes. A tap then toggles the mute.
    let togglesMute: Bool
    let axis: SliderAxis
    let trackLength: CGFloat
    let deadZone: CGFloat
    private(set) var dragged = false
    /// True when the touch left the tap zone of the icon. The end then does not toggle the mute.
    private var leftTapZone = false
    /// The level of the last move. The end uses it when the end point is outside the tile.
    private var lastLevel: Double?

    init(
        start: CGPoint, startLevel: Double, onIcon: Bool, muteTap: Bool, axis: SliderAxis, trackLength: CGFloat,
        deadZone: CGFloat
    ) {
        self.start = start
        self.startLevel = startLevel
        self.togglesMute = onIcon && muteTap
        self.axis = axis
        self.trackLength = trackLength
        self.deadZone = deadZone
    }

    /// False when the touch is not the one that made this gesture. A cancelled touch sends no end event, so a
    /// stale gesture must not own the next touch.
    func continues(touchStartingAt point: CGPoint) -> Bool { point == start }

    private func level(at point: CGPoint) -> Double {
        SliderMath.level(
            start: startLevel, dx: SliderMath.along(start, point, axis: axis), trackLength: trackLength,
            deadZone: deadZone)
    }

    /// The level to show and to offer, or nil while the touch is a tap or a move across the axis.
    mutating func change(to point: CGPoint) -> Double? {
        // The icon zone is a whole end square of the pill. At a low level the fill end is in it, so a drag must work there.
        if togglesMute, !SliderMath.isTap(from: start, to: point, deadZone: deadZone) { leftTapZone = true }
        if abs(SliderMath.along(start, point, axis: axis)) > deadZone { dragged = true }
        guard dragged else { return nil }
        let level = level(at: point)
        lastLevel = level
        return level
    }

    /// Only a move starts a drag, never the end point. The mouse up that cancels a held press comes far outside the
    /// tile (`PanelTouchSink`), and a still hold must not read it as a drag to 0 or to 1.
    mutating func end(at point: CGPoint, tile: CGSize) -> Outcome {
        let inside = CGRect(origin: .zero, size: tile).contains(point)
        if togglesMute, !dragged {
            let tap = !leftTapZone && SliderMath.isTap(from: start, to: point, deadZone: deadZone)
            return tap && inside ? .toggleMute : .nothing
        }
        guard dragged, let lastLevel else { return .nothing }
        return .final(inside ? level(at: point) : lastLevel)
    }
}

/// The last level of a drag, kept after the lift. The brightness service publishes only after its read-back, so
/// without it the pill shows the level from before the drag for a moment.
struct SliderLift: Equatable {
    static let limit: TimeInterval = 1

    let level: Double
    /// The time of the lift, on the clock of `now`.
    let time: TimeInterval
    /// The topic entry at the lift. A different entry is the next topic update, and it ends the hold.
    let entry: StateEntry?

    func level(now: TimeInterval, entry current: StateEntry?) -> Double? {
        guard current == entry, now >= time, now - time < Self.limit else { return nil }
        return level
    }
}

enum SliderGeometry {
    /// Half the height of a one-row tile in the default 4-row grid, in points at unit 1. Thus each 1xN and Nx1 tile
    /// stays a full pill, and a larger tile, such as 2x2, does not become a circle.
    static let maxCornerRadius: CGFloat = 86

    static func cornerRadius(for size: CGSize, unit: CGFloat) -> CGFloat {
        max(0, min(min(size.width, size.height) / 2, maxCornerRadius * unit))
    }
}

public enum SliderWidget: BuiltInWidget {
    public static let type = "core.slider"
    public static let displayName = "Slider"
    public static let sizeRule = SizeRule.atLeastOneOf([GridSize(columns: 2, rows: 4), GridSize(columns: 4, rows: 2)])

    public typealias Config = SliderConfig

    static func symbol(control: LevelControl, level: Double, muted: Bool) -> String {
        switch control {
        case .edgeBrightness: "sun.max"
        case .volume:
            if muted { "speaker.slash" } else if level < 1.0 / 3 { "speaker.wave.1" } else if level < 2.0 / 3 { "speaker.wave.2" } else { "speaker.wave.3" }
        }
    }

    /// The edge where the fill starts: the bottom of a vertical pill, the left of a horizontal pill. The origin is
    /// top left, so the bottom is `maxYEdge`.
    private static func startEdge(_ axis: SliderAxis) -> CGRectEdge {
        axis == .vertical ? .maxYEdge : .minXEdge
    }

    private static func length(_ size: CGSize, _ axis: SliderAxis) -> CGFloat {
        axis == .vertical ? size.height : size.width
    }

    /// The square at one end of the pill that holds the icon or the percent. It is shorter on a near-square pill,
    /// so the two ends never overlap.
    private static func endLength(tile: CGSize, axis: SliderAxis) -> CGFloat {
        max(0, min(min(tile.width, tile.height), length(tile, axis) / 2))
    }

    /// The icon zone at the start end and the rest of the pill, in tile coordinates.
    private static func iconSplit(tile: CGSize, axis: SliderAxis) -> (icon: CGRect, rest: CGRect) {
        let parts = CGRect(origin: .zero, size: tile)
            .divided(atDistance: endLength(tile: tile, axis: axis), from: startEdge(axis))
        return (parts.slice, parts.remainder)
    }

    /// The icon zone at the start end, in tile coordinates. A tap in it toggles the mute.
    static func iconHit(tile: CGSize, axis: SliderAxis) -> CGRect {
        iconSplit(tile: tile, axis: axis).icon
    }

    /// The part of the pill beyond the icon zone. A problem text shows there.
    static func beyondIcon(tile: CGSize, axis: SliderAxis) -> CGRect {
        iconSplit(tile: tile, axis: axis).rest
    }

    /// The zone at the far end that shows the percent during a drag.
    static func farEnd(tile: CGSize, axis: SliderAxis) -> CGRect {
        let far: CGRectEdge = axis == .vertical ? .minYEdge : .maxXEdge
        return CGRect(origin: .zero, size: tile)
            .divided(atDistance: endLength(tile: tile, axis: axis), from: far).slice
    }

    /// The fill and the empty part of the pill. A level out of 0...1 is clamped, and NaN gives no fill.
    static func split(level: Double, in size: CGSize, axis: SliderAxis) -> (fill: CGRect, rest: CGRect) {
        let fraction = level.isNaN ? 0 : min(1, max(0, level))
        let parts = CGRect(origin: .zero, size: size)
            .divided(atDistance: length(size, axis) * fraction, from: startEdge(axis))
        return (parts.slice, parts.remainder)
    }

    static func fillRect(level: Double, in size: CGSize, axis: SliderAxis) -> CGRect {
        split(level: level, in: size, axis: axis).fill
    }

    static func percentText(_ level: Double) -> String {
        "\(Int((level * 100).rounded()))%"
    }

    struct Display: Equatable {
        var level: Double?
        var muted: Bool
        var problem: String?
    }

    static func display(
        entry: StateEntry?, dragLevel: Double?, lift: SliderLift?, now: TimeInterval, control: LevelControl
    ) -> Display {
        switch LevelReading.parse(entry?.value) {
        case .level(let level, let muted):
            Display(
                level: dragLevel ?? lift?.level(now: now, entry: entry) ?? level, muted: muted, problem: nil)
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
    @State private var chain = ActionChain()
    @State private var lift: SliderLift?

    private var padding: CGFloat { WidgetTheme.padding * unit }

    init(config: SliderConfig, unit: CGFloat, actions: any ActionDispatching, state: StateStore) {
        self.config = config
        self.unit = unit
        self.actions = actions
        _observer = State(initialValue: TopicObserver(store: state, topic: config.control.topic))
    }

    var body: some View {
        let display = SliderWidget.display(
            entry: observer.entry, dragLevel: dragLevel, lift: lift, now: ProcessInfo.processInfo.systemUptime,
            control: config.control)
        GeometryReader { proxy in
            let axis = SliderMath.axis(for: proxy.size)
            pill(display, size: proxy.size, axis: axis)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(drag(tile: proxy.size, axis: axis))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: config.label))
        .accessibilityValue(Text(verbatim: display.problem ?? SliderWidget.percentText(display.level ?? 0)))
        .onChange(of: touching) { _, isTouching in
            if !isTouching {
                gesture = nil
                dragLevel = nil
            }
        }
        .task { await observer.run() }
        .task(id: lift) {
            // Draws the pill again at the limit, when no topic update ended the hold before.
            guard let current = lift else { return }
            try? await Task.sleep(for: .seconds(SliderLift.limit))
            if lift == current { lift = nil }
        }
    }

    private func pill(_ display: SliderWidget.Display, size: CGSize, axis: SliderAxis) -> some View {
        // The default continuous style has a near-flat tip, which shows as a light line at each end of the pill.
        let shape = RoundedRectangle(
            cornerRadius: SliderGeometry.cornerRadius(for: size, unit: unit), style: .circular)
        let parts = SliderWidget.split(
            level: display.problem == nil ? display.level ?? 0 : 0, in: size, axis: axis)
        return ZStack(alignment: .topLeading) {
            shape.fill(WidgetTheme.sliderTrack)
            shape
                .fill(WidgetTheme.primary)
                .opacity(display.muted ? 0.35 : 1)
                .mask(alignment: .topLeading) { region(parts.fill) }
            // The marks are drawn twice, so the part on the fill takes the accent color and the rest stays light.
            marks(display, size: size, axis: axis, onFill: false)
                .mask(alignment: .topLeading) { region(parts.rest) }
            marks(display, size: size, axis: axis, onFill: true)
                .mask(alignment: .topLeading) { region(parts.fill) }
            shape.strokeBorder(.white.opacity(0.08), lineWidth: max(1, unit))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func region(_ rect: CGRect) -> some View {
        Rectangle().frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }

    private func marks(_ display: SliderWidget.Display, size: CGSize, axis: SliderAxis, onFill: Bool) -> some View {
        let short = min(size.width, size.height)
        let icon = SliderWidget.iconHit(tile: size, axis: axis)
        let far = SliderWidget.farEnd(tile: size, axis: axis)
        let light = display.problem == nil ? WidgetTheme.primary : WidgetTheme.tertiary
        return ZStack(alignment: .topLeading) {
            let symbol = SliderWidget.symbol(control: config.control, level: display.level ?? 0, muted: display.muted)
            Image(systemName: symbol)
                .font(.system(size: min(40 * unit, short * 0.3), weight: .semibold))
                .symbolVariant(.fill)
                .foregroundStyle(onFill ? WidgetTheme.highlight : light)
                .frame(width: icon.width, height: icon.height)
                .offset(x: icon.minX, y: icon.minY)
            if let problem = display.problem {
                problemText(problem, room: SliderWidget.beyondIcon(tile: size, axis: axis), axis: axis)
            } else if let level = dragLevel {
                Text(verbatim: SliderWidget.percentText(level))
                    .font(.system(size: min(22 * unit, short * 0.25), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(onFill ? WidgetTheme.highlight : WidgetTheme.secondary)
                    .frame(width: far.width, height: far.height)
                    .offset(x: far.minX, y: far.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func problemText(_ text: String, room: CGRect, axis: SliderAxis) -> some View {
        let room = room.insetBy(dx: padding / 2, dy: padding / 2)
        return Text(verbatim: text)
            .font(.system(size: 20 * unit, weight: .medium))
            .multilineTextAlignment(axis == .vertical ? .center : .leading)
            .lineLimit(3)
            .minimumScaleFactor(0.5)
            .foregroundStyle(WidgetTheme.secondary)
            .frame(
                width: max(0, room.width), height: max(0, room.height),
                alignment: axis == .vertical ? .bottom : .leading)
            .offset(x: room.minX, y: room.minY)
    }

    private func drag(tile: CGSize, axis: SliderAxis) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if gesture?.continues(touchStartingAt: value.startLocation) != true {
                    // A new drag starts from the level that the pill shows, also while a lift hold shows.
                    let shown = SliderWidget.display(
                        entry: observer.entry, dragLevel: nil, lift: lift, now: ProcessInfo.processInfo.systemUptime,
                        control: config.control)
                    gesture = nil
                    dragLevel = nil
                    lift = nil
                    guard shown.problem == nil, let start = shown.level else { return }
                    let length = axis == .vertical ? tile.height : tile.width
                    gesture = SliderGesture(
                        start: value.startLocation, startLevel: start,
                        onIcon: SliderWidget.iconHit(tile: tile, axis: axis).contains(value.startLocation),
                        muteTap: config.muteTap, axis: axis, trackLength: max(1, length - 2 * padding),
                        deadZone: TouchTuning.dragDeadZone * unit)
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
                case .final(let level):
                    send(.set(value: level, final: true))
                    lift = SliderLift(
                        level: level, time: ProcessInfo.processInfo.systemUptime, entry: observer.entry)
                }
            }
    }

    private func send(_ op: LevelOp) {
        chain.send(Action.level(control: config.control, op: op), to: actions)
    }
}
