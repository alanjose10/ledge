import LedgeCore
import SwiftUI

/// A small pixel animal that shows the state of all Claude Code sessions at a glance (`guides/sessions.md`, "Session pet").
public enum SessionPetWidget: BuiltInWidget {
    public static let type = "claude.pet"
    public static let displayName = "Session pet"
    public static let sizeRule = SizeRule.atLeastOneOf([
        GridSize(columns: 4, rows: 2), GridSize(columns: 3, rows: 3),
    ])

    /// No fields. Unknown fields are ignored.
    public struct Config: Decodable, Sendable {
        public init() {}
        public init(from decoder: any Decoder) throws {}
    }

    public enum Mood: Equatable {
        /// No session, or all sessions idle.
        case asleep
        /// No session works, and at least one is done.
        case resting
        case working
        case alert
    }

    /// The most urgent session state wins.
    static func mood(_ states: [ClaudeSessionState]) -> Mood {
        if states.contains(.needsYou) { return .alert }
        if states.contains(.working) { return .working }
        if states.contains(.done) { return .resting }
        return .asleep
    }

    /// The fixed line below the animal. It has counts only, and no text from a session.
    static func statusText(_ states: [ClaudeSessionState]) -> String {
        let needsYou = states.count { $0 == .needsYou }
        let working = states.count { $0 == .working }
        switch mood(states) {
        case .alert:
            let verb = needsYou == 1 ? "needs you" : "need you"
            return working > 0 ? "\(needsYou) \(verb) · \(working) working" : "\(needsYou) \(verb)"
        case .working: return "\(working) working"
        case .resting: return "All done"
        case .asleep: return "Asleep"
        }
    }

    /// One drawing of the animal.
    struct Frame: Equatable {
        var eyesClosed = false
        /// 0 or 1: which of the two feet positions.
        var feet = 0
        /// How many pixels the animal is above the ground.
        var lift = 0
    }

    /// The animation has 5 ticks in a second.
    static let ticksPerSecond = 5.0

    static func frame(_ mood: Mood, tick: Int) -> Frame {
        let tick = abs(tick)
        switch mood {
        case .asleep: return Frame(eyesClosed: true)
        // One short blink in each 4 s.
        case .resting: return Frame(eyesClosed: tick % 20 == 0)
        case .working: return Frame(feet: tick % 2, lift: tick % 2)
        case .alert: return Frame(lift: [0, 2, 3, 2][tick % 4])
        }
    }

    static let spriteColumns = 14

    // `b` body, `p` pink, `e` eye, `.` empty.
    private static let head = [
        "..bb......bb..",
        ".bpbb....bbpb.",
        ".bbbbbbbbbbbb.",
        "bbbbbbbbbbbbbb",
    ]
    private static let eyesOpen = [
        "bbbebbbbbbebbb",
        "bbbebbbbbbebbb",
    ]
    private static let eyesShut = [
        "bbbbbbbbbbbbbb",
        "bbeeebbbbeeebb",
    ]
    private static let body = [
        "bbbbbbppbbbbbb",
        "bbbbbbbbbbbbbb",
        ".bbbbbbbbbbbb.",
        "..bbbbbbbbbb..",
    ]
    private static let feet = [
        "..bbb....bbb..",
        "...bbb..bbb...",
    ]

    /// The rows of the drawing, top first. Each row has `spriteColumns` characters.
    static func pixels(_ frame: Frame) -> [String] {
        head + (frame.eyesClosed ? eyesShut : eyesOpen) + body + [feet[frame.feet == 0 ? 0 : 1]]
    }

    static func color(_ pixel: Character) -> Color? {
        switch pixel {
        case "b": Color(red: 0.96, green: 0.94, blue: 0.9)
        case "p": Color(red: 1, green: 0.62, blue: 0.68)
        case "e": Color(red: 0.11, green: 0.11, blue: 0.118)
        default: nil
        }
    }

    @MainActor static func tap(_ pet: SessionPetState, apps: (any AppActivating)?) {
        guard let terminal = pet.terminal else { return }
        apps?.activateRunningApp(bundleID: terminal)
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        SessionPetTile(context: context)
    }
}

/// Gives its content a new tick `ticksPerSecond` times each second.
/// Not a `TimelineView`: with an interval of 0.2 s, SwiftUI updates the full window at the refresh rate of the display.
private struct PetTicks<Content: View>: View {
    @ViewBuilder let content: (Int) -> Content
    @State private var tick = 0

    var body: some View {
        content(tick)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1 / SessionPetWidget.ticksPerSecond))
                    tick &+= 1
                }
            }
    }
}

private struct SessionPetTile: View {
    let context: WidgetContext

    @State private var observer: TopicGroupObserver

    init(context: WidgetContext) {
        self.context = context
        _observer = State(initialValue: TopicGroupObserver(store: context.state, pattern: SessionPetState.pattern))
    }

    private var unit: CGFloat { context.metrics.unit }

    var body: some View {
        let pet = SessionPetState(entries: observer.entries)
        let states = pet.states
        let mood = SessionPetWidget.mood(states)
        let tint: Color = switch mood {
        case .alert: WidgetTheme.orange
        case .working: WidgetTheme.highlight
        case .resting: WidgetTheme.green
        case .asleep: WidgetTheme.secondary
        }
        Button {
            SessionPetWidget.tap(pet, apps: context.apps)
        } label: {
            VStack(spacing: 6 * unit) {
                PetTicks { tick in
                    Canvas { canvas, size in
                        draw(mood, tick: tick, in: &canvas, size: size)
                    }
                }
                .background {
                    Ellipse()
                        .fill(RadialGradient(
                            colors: [tint.opacity(0.16), .clear], center: .center,
                            startRadius: 0, endRadius: 115 * unit))
                }
                Text(verbatim: SessionPetWidget.statusText(states))
                    .font(.system(size: 20 * unit, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 14 * unit)
                    .padding(.vertical, 6 * unit)
                    .background(tint.opacity(0.11), in: Capsule())
            }
            .padding(WidgetTheme.padding * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .tileBackground(unit: unit)
        .task { await observer.run() }
    }

    private func draw(_ mood: SessionPetWidget.Mood, tick: Int, in canvas: inout GraphicsContext, size: CGSize) {
        let frame = SessionPetWidget.frame(mood, tick: tick)
        let rows = SessionPetWidget.pixels(frame)
        // Room above for the jump and the marks, and at the sides for the ground lines.
        let pixel = floor(min(size.width / CGFloat(SessionPetWidget.spriteColumns + 10), size.height / CGFloat(rows.count + 5)))
        guard pixel >= 1 else { return }
        let width = CGFloat(SessionPetWidget.spriteColumns) * pixel
        let ground = (size.height + CGFloat(rows.count + 3) * pixel) / 2
        let left = ((size.width - width) / 2 / pixel).rounded() * pixel
        let top = ground - CGFloat(rows.count + frame.lift) * pixel

        // The shadow gets smaller while the animal is in the air.
        let shadow = width * (1 - 0.08 * CGFloat(frame.lift))
        canvas.fill(
            Path(ellipseIn: CGRect(x: left + (width - shadow) / 2, y: ground - pixel * 0.6, width: shadow, height: pixel * 1.4)),
            with: .color(.black.opacity(0.35)))

        if mood == .working {
            // Short lines that move to the left give the sense of speed.
            let span = Int(size.width / pixel) + 6
            for index in 0..<4 {
                let column = (index * (span / 4) + span - (tick * 2) % span) % span
                canvas.fill(
                    Path(CGRect(x: CGFloat(column - 3) * pixel, y: ground, width: 3 * pixel, height: pixel)),
                    with: .color(WidgetTheme.tertiary))
            }
        }

        for (rowIndex, row) in rows.enumerated() {
            for (columnIndex, character) in row.enumerated() {
                guard let color = SessionPetWidget.color(character) else { continue }
                let rect = CGRect(
                    x: left + CGFloat(columnIndex) * pixel, y: top + CGFloat(rowIndex) * pixel, width: pixel, height: pixel)
                // A small overlap hides the seams between pixels.
                canvas.fill(Path(rect.insetBy(dx: -0.25, dy: -0.25)), with: .color(color))
            }
        }

        switch mood {
        case .asleep:
            // Three letters go up and to the right, one after the other.
            for index in 0..<3 {
                let phase = (tick / 2 + index * 2) % 6
                let letter = Text(verbatim: "z")
                    .font(.system(size: pixel * (2.2 + CGFloat(phase) * 0.35), weight: .bold, design: .rounded))
                    .foregroundStyle(WidgetTheme.secondary.opacity(1 - Double(phase) / 6))
                canvas.draw(
                    letter,
                    at: CGPoint(x: left + width + CGFloat(phase) * pixel * 0.9, y: top + pixel * 2 - CGFloat(phase) * pixel * 0.9))
            }
        case .alert:
            let center = CGPoint(x: left + width + pixel * 2.5, y: top + pixel * 1.5)
            let radius = pixel * 2.4
            canvas.fill(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
                with: .color(WidgetTheme.orange))
            canvas.draw(
                Text(verbatim: "!").font(.system(size: pixel * 3.4, weight: .heavy, design: .rounded)).foregroundStyle(.black),
                at: center)
        case .resting, .working:
            break
        }
    }
}
