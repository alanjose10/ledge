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
    public static let sizeRule = SizeRule.atLeastOneOf(
        [GridSize(columns: 2, rows: 4), GridSize(columns: 4, rows: 2)],
        fixed: [GridSize(columns: 1, rows: 3)])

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
    static func iconHit(tile: CGSize, axis: SliderAxis, unit: CGFloat = 1) -> CGRect {
        let end = iconSplit(tile: tile, axis: axis).icon
        let side = min(96 * unit, end.width, end.height)
        return CGRect(x: end.midX - side / 2, y: end.midY - side / 2, width: side, height: side)
    }

    /// The part of the pill beyond the icon zone. A problem text shows there.
    static func beyondIcon(tile: CGSize, axis: SliderAxis) -> CGRect {
        iconSplit(tile: tile, axis: axis).rest
    }

    static func fillRect(level: Double, in size: CGSize, axis: SliderAxis) -> CGRect {
        let fraction = level.isNaN ? 0 : min(1, max(0, level))
        return CGRect(origin: .zero, size: size)
            .divided(atDistance: length(size, axis) * fraction, from: startEdge(axis)).slice
    }

    struct Marks {
        let fill: CGRect
        let readout: CGRect
        let overFill: Bool
        private let center: CGPoint
        private let vertical: Bool
        private let unit: CGFloat

        init(level: Double, size: CGSize, axis: SliderAxis, unit: CGFloat) {
            self.unit = unit
            vertical = axis == .vertical
            fill = SliderWidget.fillRect(level: level, in: size, axis: axis)
            let length = SliderWidget.length(size, axis)
            // Keep the handle inside each curved end. The fill still reaches zero and full scale.
            let inset = 12 * unit
            let position = min(length - inset, max(inset, vertical ? fill.minY : fill.maxX))
            center = CGPoint(x: vertical ? size.width / 2 : position, y: vertical ? position : size.height / 2)

            // Move the percent onto the fill before the handle reaches the text.
            overFill = level > 0.66
            let offset = overFill ? length / 2 : min(56 * unit, size.width / 2)
            let x = vertical ? size.width / 2 : size.width - offset
            let y = vertical ? offset : size.height / 2
            let width = max(0, min(84 * unit, size.width - 8 * unit))
            readout = CGRect(x: x - width / 2, y: y - 18 * unit, width: width, height: 36 * unit)
        }

        func hitsSpeaker(_ point: CGPoint, icon: CGRect) -> Bool {
            icon.contains(point) && !handle(active: false).insetBy(dx: -6 * unit, dy: -6 * unit).contains(point)
        }

        func handle(active: Bool) -> CGRect {
            let length = (active ? 54 : 40) * unit
            let width = vertical ? length : 6 * unit
            let height = vertical ? 6 * unit : length
            return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        }
    }

    static func percentText(_ level: Double) -> String {
        "\(Int((level * 100).rounded()))%"
    }

    struct Display: Equatable {
        var level: Double?
        var muted: Bool
        var problem: String?

        var accessibilityValue: String {
            if let problem { return problem }
            return (muted ? "Muted, " : "") + SliderWidget.percentText(level ?? 0)
        }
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
        .accessibilityValue(Text(verbatim: display.accessibilityValue))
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
        let vertical = axis == .vertical
        let volume = config.control == .volume
        let accent = volume ? WidgetTheme.volumeAccent : WidgetTheme.brightnessAccent
        let tint = volume ? WidgetTheme.volumeFill : WidgetTheme.brightnessFill
        let icon = SliderWidget.iconHit(tile: size, axis: axis, unit: unit)
        let marks = SliderWidget.Marks(level: display.level ?? 0, size: size, axis: axis, unit: unit)
        let handle = marks.handle(active: dragLevel != nil)
        let symbol = SliderWidget.symbol(control: config.control, level: display.level ?? 0, muted: display.muted)
        return ZStack(alignment: .topLeading) {
            shape.fill(WidgetTheme.sliderTrack)
                .overlay {
                    shape.fill(LinearGradient(
                        colors: [WidgetTheme.primary.opacity(0.06), .clear, WidgetTheme.primary.opacity(0.09)],
                        startPoint: .top, endPoint: .bottom))
                }
            if display.problem == nil {
                Rectangle()
                    .fill(LinearGradient(
                        colors: [WidgetTheme.sliderBase, display.muted ? WidgetTheme.sliderBase : tint],
                        startPoint: vertical ? .bottom : .leading, endPoint: vertical ? .top : .trailing))
                    .frame(width: marks.fill.width, height: marks.fill.height)
                    .position(x: marks.fill.midX, y: marks.fill.midY)
                    .opacity(display.muted ? 0.35 : 1)
                    .clipShape(shape)
            }
            Image(systemName: symbol)
                .font(.system(size: min(46 * unit, min(size.width, size.height) * 0.3), weight: .regular))
                .symbolVariant(.fill)
                .foregroundStyle(display.problem != nil ? WidgetTheme.tertiary : display.muted ? WidgetTheme.primary : accent)
                .opacity(display.problem == nil && handle.intersects(icon.insetBy(dx: 16 * unit, dy: 16 * unit)) ? 0.28 : 1)
                .position(x: icon.midX, y: icon.midY)
            if let problem = display.problem {
                problemText(problem, room: SliderWidget.beyondIcon(tile: size, axis: axis), axis: axis)
            } else {
                Capsule()
                    .fill(display.muted ? WidgetTheme.gray : accent)
                    .overlay { Capsule().stroke(WidgetTheme.primary.opacity(0.94), lineWidth: 1.5 * unit) }
                    .frame(width: handle.width, height: handle.height)
                    .shadow(color: WidgetTheme.tileColor.opacity(0.22), radius: 2 * unit, y: unit)
                    .position(x: handle.midX, y: handle.midY)
                if let level = dragLevel {
                    Text(verbatim: SliderWidget.percentText(level))
                        .font(.system(size: 26 * unit, weight: .semibold).monospacedDigit())
                        .foregroundStyle(marks.overFill ? WidgetTheme.tileColor : WidgetTheme.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: marks.readout.width, height: marks.readout.height)
                        .position(x: marks.readout.midX, y: marks.readout.midY)
                }
            }
            shape.strokeBorder(LinearGradient(
                colors: [WidgetTheme.primary.opacity(0.32), WidgetTheme.primary.opacity(0.05),
                         WidgetTheme.primary.opacity(0.16)],
                startPoint: .top, endPoint: .bottom), lineWidth: max(1, unit))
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
                    let marks = SliderWidget.Marks(level: start, size: tile, axis: axis, unit: unit)
                    let icon = SliderWidget.iconHit(tile: tile, axis: axis, unit: unit)
                    gesture = SliderGesture(
                        start: value.startLocation, startLevel: start,
                        onIcon: marks.hitsSpeaker(value.startLocation, icon: icon),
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
