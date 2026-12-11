import AppKit
import EdgeCore
import SwiftUI

public enum ButtonWidget: BuiltInWidget {
    public static let type = "core.button"
    public static let displayName = "Button"
    public static let sizeRule = SizeRule.fixed([
        GridSize(columns: 1, rows: 1), GridSize(columns: 2, rows: 1), GridSize(columns: 2, rows: 2),
    ])

    public struct Config: Decodable, Sendable, Equatable {
        public var icon: String?
        /// The bundle identifier of the app whose icon the value "app" shows, for an action that opens no app.
        public var iconApp: String?
        /// The path of an image file to show as the icon when `icon` is absent. It is absolute or starts with `~/`.
        public var iconFile: String?
        public var label: String?
        public var color: String?
        public var action: Action
        /// Runs when the press reaches the hold time. The release after it then runs no action.
        public var holdAction: Action?
        public var stateTopic: Topic?

        public init(
            icon: String? = nil, iconApp: String? = nil, iconFile: String? = nil, label: String? = nil,
            color: String? = nil, action: Action, holdAction: Action? = nil, stateTopic: Topic? = nil
        ) {
            self.icon = icon
            self.iconApp = iconApp
            self.iconFile = iconFile
            self.label = label
            self.color = color
            self.action = action
            self.holdAction = holdAction
            self.stateTopic = stateTopic
        }

        private enum Key: String, CodingKey { case icon, iconApp, iconFile, label, color, action, holdAction, stateTopic }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            icon = try c.decodeIfPresent(String.self, forKey: .icon)
            iconApp = try c.decodeIfPresent(String.self, forKey: .iconApp)
            if let iconApp, !ClaudeSession.isValidTerminal(iconApp) {
                throw DecodingError.dataCorruptedError(
                    forKey: .iconApp, in: c, debugDescription: "iconApp must be a bundle identifier")
            }
            iconFile = try c.decodeIfPresent(String.self, forKey: .iconFile)
            if let iconFile, ButtonWidget.iconFilePath(iconFile) == nil {
                throw DecodingError.dataCorruptedError(
                    forKey: .iconFile, in: c, debugDescription: "iconFile must be an absolute path or start with ~/")
            }
            label = try c.decodeIfPresent(String.self, forKey: .label)
            color = try c.decodeIfPresent(String.self, forKey: .color)
            action = try c.decode(Action.self, forKey: .action)
            holdAction = try c.decodeIfPresent(Action.self, forKey: .holdAction)
            stateTopic = try c.decodeIfPresent(Topic.self, forKey: .stateTopic)
        }
    }

    /// What the tile shows: the config values, with the live state on top.
    struct Appearance: Equatable {
        var icon: String?
        var label: String?
        var colorHex: String?
        var badge: String?
    }

    enum PressOutcome: Equatable { case tap, none }

    /// What the release of a press does. A press that ran the hold, or that ends outside the tile, runs no action.
    static func outcome(holdFired: Bool, endedInside: Bool) -> PressOutcome {
        if holdFired || !endedInside { return .none }
        return .tap
    }

    static func holdIsDue(pressSeconds: TimeInterval, hasHoldAction: Bool) -> Bool {
        hasHoldAction && pressSeconds >= TouchTuning.holdSeconds
    }

    static let missingSymbol = "questionmark.square.dashed"

    /// The icon value that selects the icon of the app that the action opens.
    static let appIconValue = "app"

    enum IconChoice: Equatable {
        case none
        case symbol(String)
        case app(bundleID: String)
        case file(path: String)
    }

    /// The full path of an `iconFile` value, or nil when the value is not absolute and does not start with `~/`.
    static func iconFilePath(_ value: String) -> String? {
        if value.hasPrefix("/") { return value }
        if value.hasPrefix("~/") { return NSString(string: value).expandingTildeInPath }
        return nil
    }

    /// What the tile draws in place of the icon value.
    enum TileIcon: Equatable {
        case symbol(String)
        case image(NSImage)
    }

    static func symbolName(_ icon: String?) -> String? {
        guard let icon, NSImage(systemSymbolName: icon, accessibilityDescription: nil) != nil else { return nil }
        return icon
    }

    /// The value "app" gives the icon of the app of an `open-app` action with a bundle identifier. For another
    /// action it gives the icon of the `iconApp` of the config, else no icon.
    /// The bundle identifier comes only from the config, because a state value must not select an app.
    /// With no icon value, the `iconFile` of the config gives its image.
    static func iconChoice(
        _ icon: String?, action: Action, iconApp: String? = nil, iconFile: String? = nil
    ) -> IconChoice {
        guard let icon else { return iconFile.flatMap(iconFilePath).map { .file(path: $0) } ?? .none }
        guard icon == appIconValue else { return .symbol(icon) }
        if case .openApp(let bundleID?, _) = action, !bundleID.isEmpty { return .app(bundleID: bundleID) }
        if let iconApp, !iconApp.isEmpty { return .app(bundleID: iconApp) }
        return .none
    }

    /// An app that is not installed gives no icon. An unknown symbol gives the missing symbol.
    @MainActor static func tileIcon(_ choice: IconChoice, apps: any AppIconProviding) -> TileIcon? {
        switch choice {
        case .none: nil
        case .symbol(let name): .symbol(symbolName(name) ?? missingSymbol)
        case .app(let bundleID): apps.icon(bundleID: bundleID).map(TileIcon.image)
        case .file(let path): FileIcons.shared.image(path: path).map(TileIcon.image)
        }
    }

    /// With no icon and no label, the action kind is the label, so that the tile is not empty.
    static func labelText(label: String?, hasIcon: Bool, action: Action) -> String? {
        if let label { return label }
        return hasIcon ? nil : action.kind
    }

    /// Each string field `icon`, `label`, `color` and `badge` of an object state replaces the config value.
    /// An empty state field and an empty config label count as absent.
    static func appearance(config: Config, state: JSONValue?) -> Appearance {
        var result = Appearance(icon: config.icon, label: nonEmpty(config.label), colorHex: config.color, badge: nil)
        guard case .object(let fields)? = state else { return result }
        func text(_ key: String) -> String? {
            if case .string(let value)? = fields[key] { return nonEmpty(value) }
            return nil
        }
        result.icon = text("icon") ?? result.icon
        result.label = text("label") ?? result.label
        result.colorHex = text("color") ?? result.colorHex
        if case .number(let number)? = fields["badge"] {
            result.badge = badgeText(number)
        } else {
            result.badge = text("badge")
        }
        return result
    }

    /// A whole number gives integer text; any other number gives at most one decimal.
    static func badgeText(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        // Above this size `Int` can overflow, and the decimal is not visible on a badge.
        if rounded == rounded.rounded(), abs(rounded) < 1e15 {
            return String(Int(rounded))
        }
        return String(format: "%.1f", rounded)
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// The side of an app icon in grid units. An app icon is the subject of its tile, so it takes the room that the
    /// tile has: about half of the tile height with a label, and more with no label. A cell is 160 by 180 units.
    static func isSquare(_ size: GridSize) -> Bool {
        size.columns == size.rows
    }

    static func appIconSide(size: GridSize, hasLabel: Bool) -> CGFloat {
        switch (size.rows > 1, size.columns > 1) {
        case (true, _): hasLabel ? 176 : 224
        case (false, true): hasLabel ? 88 : 124
        case (false, false): hasLabel ? 80 : 112
        }
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        ButtonTile(
            config: config, size: context.size, unit: context.metrics.unit,
            actions: context.actions, state: context.state, apps: WorkspaceAppIcons.shared)
    }
}

@MainActor protocol AppIconProviding: AnyObject {
    /// nil when no app with this bundle identifier is installed.
    func icon(bundleID: String) -> NSImage?
}

/// Reads image files for `iconFile`. A file that is absent, too large or not an image gives no icon.
@MainActor final class FileIcons {
    static let shared = FileIcons()

    static let maxBytes = 5 * 1024 * 1024

    // Only found images go in the cache, so a file that you add later shows after the next layout load.
    private var cache: [String: NSImage] = [:]

    func image(path: String) -> NSImage? {
        if let image = cache[path] { return image }
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? nil
        guard let size, size > 0, size <= Self.maxBytes, let image = NSImage(contentsOfFile: path), image.isValid
        else { return nil }
        cache[path] = image
        return image
    }
}

/// Reads app icons from Launch Services. It never starts an app.
@MainActor final class WorkspaceAppIcons: AppIconProviding {
    static let shared = WorkspaceAppIcons()

    // Only found icons go in the cache, so an app that you install later gets its icon.
    private var cache: [String: NSImage] = [:]

    func icon(bundleID: String) -> NSImage? {
        if let image = cache[bundleID] { return image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}

private struct ButtonTile: View {
    let config: ButtonWidget.Config
    let size: GridSize
    let unit: CGFloat
    let actions: any ActionDispatching
    let apps: any AppIconProviding

    @State private var observer: TopicObserver?
    @State private var running = false
    @State private var failed = false
    // The gesture resets this by itself when it ends or is cancelled, which `onEnded` does not report.
    @GestureState private var isDown = false
    @State private var holdTask: Task<Void, Never>?
    @State private var holdFired = false
    @State private var pulsing = false
    @State private var tileSize: CGSize = .zero

    init(
        config: ButtonWidget.Config, size: GridSize, unit: CGFloat, actions: any ActionDispatching, state: StateStore,
        apps: any AppIconProviding
    ) {
        self.config = config
        self.size = size
        self.unit = unit
        self.actions = actions
        self.apps = apps
        _observer = State(initialValue: config.stateTopic.map { TopicObserver(store: state, topic: $0) })
    }

    private var appearance: ButtonWidget.Appearance {
        ButtonWidget.appearance(config: config, state: observer?.entry?.value)
    }

    private var tileIcon: ButtonWidget.TileIcon? {
        ButtonWidget.tileIcon(ButtonWidget.iconChoice(
                appearance.icon, action: config.action, iconApp: config.iconApp, iconFile: config.iconFile),
            apps: apps)
    }

    private var symbolSize: CGFloat { 56 * unit * scale }

    private var tileColor: Color {
        if failed { return WidgetTheme.red }
        return WidgetTheme.color(hex: appearance.colorHex) ?? WidgetTheme.tileColor
    }

    private var scale: CGFloat { size.rows > 1 ? 1.5 : 1 }

    /// A grid cell is higher than it is wide. A tile with the same number of columns and rows is thus drawn
    /// as a square in the middle of its cells.
    private var isSquare: Bool { ButtonWidget.isSquare(size) }

    var body: some View {
        let icon = tileIcon
        let labelText = ButtonWidget.labelText(label: appearance.label, hasIcon: icon != nil, action: config.action)
        tile(content(icon: icon, labelText: labelText))
            .aspectRatio(isSquare ? 1 : nil, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if let badge = appearance.badge {
                    Text(badge)
                        .font(.system(size: 20 * unit, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9 * unit)
                        .padding(.vertical, 2 * unit)
                        .background(WidgetTheme.red, in: Capsule())
                        .padding(12 * unit)
                        .allowsHitTesting(false)
                }
            }
            .task {
                await observer?.run()
            }
    }

    @ViewBuilder private func tile(_ content: some View) -> some View {
        if config.holdAction == nil {
            Button(action: tap) { content }
                .buttonStyle(TileStyle(base: tileColor, unit: unit))
        } else {
            content
                .modifier(TileLook(base: tileColor, unit: unit, isPressed: isDown, isPulsing: pulsing))
                .onGeometryChange(for: CGSize.self, of: \.size) { tileSize = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isDown) { _, down, _ in down = true }
                        .onEnded { pressEnded(at: $0.location) })
                .onChange(of: isDown) { _, down in
                    if down { pressBegan() } else { cancelHold() }
                }
                .onDisappear { cancelHold() }
        }
    }

    private func content(icon: ButtonWidget.TileIcon?, labelText: String?) -> some View {
        VStack(spacing: 10 * unit) {
            switch icon {
            case .symbol(let name)?:
                Image(systemName: name)
                    .font(.system(size: symbolSize, weight: .medium))
            case .image(let image)?:
                Image(nsImage: image)
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(
                        width: ButtonWidget.appIconSide(size: size, hasLabel: labelText != nil) * unit,
                        height: ButtonWidget.appIconSide(size: size, hasLabel: labelText != nil) * unit)
            case nil:
                EmptyView()
            }
            if let labelText {
                Text(labelText)
                    .font(.system(size: (icon == nil ? 28 : 22) * unit * scale, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(12 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func tap() { run(config.action) }

    private func pressBegan() {
        let start = ContinuousClock.now
        holdFired = false
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            try? await Task.sleep(until: start + .seconds(TouchTuning.holdSeconds))
            guard !Task.isCancelled, ButtonWidget.holdIsDue(
                pressSeconds: Self.seconds(ContinuousClock.now - start), hasHoldAction: config.holdAction != nil),
                let action = config.holdAction
            else { return }
            holdFired = true
            run(action)
            pulsing = true
            try? await Task.sleep(for: .milliseconds(100))
            pulsing = false
        }
    }

    // `holdFired` stays set until the next press, because `onEnded` can run after the gesture state resets.
    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        pulsing = false
    }

    private func pressEnded(at location: CGPoint) {
        cancelHold()
        let outcome = ButtonWidget.outcome(
            holdFired: holdFired, endedInside: CGRect(origin: .zero, size: tileSize).contains(location))
        if outcome == .tap { tap() }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func run(_ action: Action) {
        guard !running else { return }
        running = true
        Task { @MainActor in
            let result = await actions.run(action)
            running = false
            if case .failure = result {
                failed = true
                try? await Task.sleep(for: .milliseconds(600))
                failed = false
            }
        }
    }
}

private struct TileStyle: ButtonStyle {
    let base: Color
    let unit: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(TileLook(base: base, unit: unit, isPressed: configuration.isPressed))
    }
}

/// The look of a tile, shared by the plain button and the button with a hold action.
private struct TileLook: ViewModifier {
    let base: Color
    let unit: CGFloat
    let isPressed: Bool
    var isPulsing = false

    func body(content: Content) -> some View {
        content
            .background { TileSurface(color: base, unit: unit) }
            .overlay {
                WidgetTheme.tileShape(unit: unit)
                    .fill(.white.opacity(isPressed ? 0.18 : 0))
            }
            .scaleEffect(isPulsing ? 1.04 : isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .animation(.easeOut(duration: 0.1), value: isPulsing)
    }
}
