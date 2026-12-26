import AppKit
import LedgeCore
import SwiftUI

public enum ButtonWidget: BuiltInWidget {
    public static let type = "core.button"
    public static let displayName = "Button"
    public static let sizeRule = SizeRule.fixed([
        GridSize(columns: 1, rows: 1), GridSize(columns: 2, rows: 2), GridSize(columns: 3, rows: 3), GridSize(columns: 4, rows: 4),
        GridSize(columns: 4, rows: 2), GridSize(columns: 6, rows: 3),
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

    /// What the release of a press does. A press that reached the hold time, or that ends outside the tile, runs no
    /// `action`. This holds for each button, with or without a `holdAction`.
    static func outcome(heldPastHoldTime: Bool, endedInside: Bool) -> PressOutcome {
        if heldPastHoldTime || !endedInside { return .none }
        return .tap
    }

    static func holdReached(pressSeconds: TimeInterval) -> Bool {
        pressSeconds >= TouchTuning.holdSeconds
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

    /// A tile with the same number of columns and rows. The other sizes use the wide look.
    static func isSquare(_ size: GridSize) -> Bool {
        size.columns == size.rows
    }

    /// The scale of the symbol and the label.
    static func contentScale(_ size: GridSize) -> CGFloat {
        size.rows == 1 ? 0.55 : size.rows >= 3 ? 1.5 : 1
    }

    /// The side of an app icon in grid units. An app icon is the subject of its tile, so it takes the room that the
    /// tile has: about half of the tile height with a label, and more with no label. A cell is 80 by 80 units.
    static func appIconSide(size: GridSize, hasLabel: Bool) -> CGFloat {
        switch size.rows {
        case 1: hasLabel ? 40 : 60
        case ...2: hasLabel ? 80 : 112
        case 3: hasLabel ? 140 : 184
        default: hasLabel ? 176 : 224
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
    /// The name of the app for VoiceOver. nil when no app with this bundle identifier is installed.
    func name(bundleID: String) -> String?
}

extension AppIconProviding {
    func name(bundleID: String) -> String? { nil }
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
    private var names: [String: String] = [:]

    func icon(bundleID: String) -> NSImage? {
        if let image = cache[bundleID] { return image }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }

    func name(bundleID: String) -> String? {
        if let name = names[bundleID] { return name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        names[bundleID] = name
        return name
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
    @State private var pulsing = false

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

    private var symbolSize: CGFloat { 38 * unit * scale }

    private var tileColor: Color {
        if failed { return WidgetTheme.red }
        return WidgetTheme.color(hex: appearance.colorHex) ?? WidgetTheme.tileColor
    }

    private var chromeUnit: CGFloat { size.rows == 1 ? unit * 0.55 : unit }
    private var scale: CGFloat { ButtonWidget.contentScale(size) }

    var body: some View {
        let icon = tileIcon
        let labelText = ButtonWidget.labelText(label: appearance.label, hasIcon: icon != nil, action: config.action)
        shaped(tile(content(icon: icon, labelText: labelText)))
            .overlay(alignment: .topTrailing) {
                if let badge = appearance.badge {
                    Text(badge)
                        .font(.system(size: 20 * chromeUnit, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .foregroundStyle(WidgetTheme.primary)
                        .padding(.horizontal, 9 * chromeUnit)
                        .padding(.vertical, 2 * chromeUnit)
                        .background(WidgetTheme.red, in: Capsule())
                        .padding(size.rows == 1 ? 5 * unit : 12 * unit)
                        .allowsHitTesting(false)
                }
            }
            // The press tracker is not a `Button`, so the tile gives VoiceOver its role, name and actions itself.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: TileSpeech.buttonName(
                label: appearance.label, action: config.action, appName: appName(config.action))))
            .accessibilityValue(Text(verbatim: TileSpeech.buttonValue(badge: appearance.badge) ?? ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .accessibilityActions {
                if let holdAction = config.holdAction {
                    Button(TileSpeech.actionName(holdAction, appName: appName(holdAction))) { run(holdAction) }
                }
            }
            .task {
                await observer?.run()
            }
    }

    private func appName(_ action: Action) -> String? {
        guard case .openApp(let bundleID?, _) = action else { return nil }
        return apps.name(bundleID: bundleID)
    }

    /// A square tile keeps a 1:1 shape. A wide tile fills all of its cells.
    /// An aspect ratio of nil is not correct for a wide tile: it takes the ratio of the content.
    @ViewBuilder private func shaped(_ tile: some View) -> some View {
        if ButtonWidget.isSquare(size) {
            tile.aspectRatio(1, contentMode: .fit)
        } else {
            tile
        }
    }

    private func tile(_ content: some View) -> some View {
        PressTracker(onTap: tap, onHold: hold, onCancel: { pulsing = false }) { isPressed in
            content.modifier(TileLook(base: tileColor, unit: chromeUnit, isPressed: isPressed, isPulsing: pulsing))
        }
    }

    private func content(icon: ButtonWidget.TileIcon?, labelText: String?) -> some View {
        let wide = !ButtonWidget.isSquare(size)
        let layout = wide
            ? AnyLayout(HStackLayout(spacing: 16 * unit * scale))
            : AnyLayout(VStackLayout(spacing: 8 * unit * scale))
        let tint = appearance.colorHex == nil && !failed ? WidgetTheme.highlight : WidgetTheme.primary
        return layout {
            switch icon {
            case .symbol(let name)?:
                Image(systemName: name)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 74 * unit * scale, height: 74 * unit * scale)
                    .background(tint.opacity(0.12), in: Circle())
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
                    .font(.system(size: (icon == nil ? 28 : 21) * unit * scale, weight: .semibold))
                    .lineLimit(size.rows == 1 && icon != nil ? 1 : 2)
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(WidgetTheme.primary)
        .padding(size.rows == 1 ? 5 * unit : 12 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func tap() { run(config.action) }

    private func hold() async {
        guard let action = config.holdAction else { return }
        run(action)
        pulsing = true
        try? await Task.sleep(for: .milliseconds(100))
        pulsing = false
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
