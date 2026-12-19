import LedgeCore
import SwiftUI

/// Brings an app that already runs to the front. An implementation never launches an app and never opens a URL or a path.
@MainActor public protocol AppActivating: AnyObject {
    /// Does nothing when no app with this bundle identifier runs.
    func activateRunningApp(bundleID: String)
}

@MainActor public protocol PaneActivating: AppActivating {
    func activatePane(_ pane: String, terminal: String)
}

@MainActor public struct WidgetContext {
    public let instanceID: String
    public let config: JSONValue
    public let size: GridSize
    public let metrics: GridMetrics
    public let actions: any ActionDispatching
    public let state: StateStore
    /// nil means that a widget cannot bring an app to the front.
    public let apps: (any AppActivating)?

    public init(
        instanceID: String, config: JSONValue, size: GridSize, metrics: GridMetrics,
        actions: any ActionDispatching, state: StateStore, apps: (any AppActivating)? = nil
    ) {
        self.instanceID = instanceID
        self.config = config
        self.size = size
        self.metrics = metrics
        self.actions = actions
        self.state = state
        self.apps = apps
    }
}

public struct WidgetDescriptor: Sendable {
    public let type: String
    public let displayName: String
    public let sizeRule: SizeRule
    /// Checks the widget id before the config, so a check can find a bad id with no window. Nil means no check.
    public let checkID: (@Sendable (String) throws -> Void)?
    /// Decodes the config and makes no view, so a check can find a bad config with no window.
    /// Nil means that only `make` finds a bad config.
    public let checkConfig: (@Sendable (JSONValue) throws -> Void)?
    public let make: @MainActor @Sendable (WidgetContext) throws -> AnyView
    /// When true, the view of the widget stays in the view tree, hidden, while another page shows.
    public let keepsLoaded: Bool

    public init(
        type: String, displayName: String, sizeRule: SizeRule,
        checkID: (@Sendable (String) throws -> Void)? = nil,
        checkConfig: (@Sendable (JSONValue) throws -> Void)? = nil,
        keepsLoaded: Bool = false,
        make: @escaping @MainActor @Sendable (WidgetContext) throws -> AnyView
    ) {
        self.type = type
        self.displayName = displayName
        self.sizeRule = sizeRule
        self.checkID = checkID
        self.checkConfig = checkConfig
        self.keepsLoaded = keepsLoaded
        self.make = make
    }
}

public protocol BuiltInWidget: Sendable {
    associatedtype Config: Decodable & Sendable
    associatedtype Body: View
    static var type: String { get }
    static var displayName: String { get }
    static var sizeRule: SizeRule { get }
    /// True when the view must live on while another page shows. The default is false.
    static var keepsLoaded: Bool { get }
    /// Throws when the widget id is not valid for this type. The default accepts each id.
    static func checkID(_ id: String) throws
    @MainActor static func body(config: Config, context: WidgetContext) -> Body
}

extension BuiltInWidget {
    public static func checkID(_ id: String) throws {}
    public static var keepsLoaded: Bool { false }
}

@MainActor public final class WidgetRegistry {
    private var descriptors: [String: WidgetDescriptor] = [:]

    public init() {}

    /// A second registration of a type replaces the first.
    public func register(_ descriptor: WidgetDescriptor) {
        descriptors[descriptor.type] = descriptor
    }

    public func register<W: BuiltInWidget>(_ widget: W.Type) {
        register(WidgetDescriptor(
            type: W.type, displayName: W.displayName, sizeRule: W.sizeRule,
            checkID: { try W.checkID($0) },
            checkConfig: { _ = try $0.decode(W.Config.self) },
            keepsLoaded: W.keepsLoaded
        ) { context in
            AnyView(W.body(config: try context.config.decode(W.Config.self), context: context))
        })
    }

    public func keepsLoaded(type: String) -> Bool {
        descriptors[type]?.keepsLoaded ?? false
    }

    public func sizeRule(for type: String) -> SizeRule? {
        descriptors[type]?.sizeRule
    }

    /// A Sendable copy for the LayoutStore closure.
    public var sizeRules: [String: SizeRule] {
        descriptors.mapValues(\.sizeRule)
    }

    public func makeView(
        for widget: PlacedWidget, metrics: GridMetrics, actions: any ActionDispatching, state: StateStore,
        apps: (any AppActivating)? = nil
    ) -> Result<AnyView, WidgetProblem> {
        let descriptor: WidgetDescriptor
        switch self.descriptor(for: widget) {
        case .failure(let problem): return .failure(problem)
        case .success(let found): descriptor = found
        }
        let context = WidgetContext(
            instanceID: widget.spec.id,
            config: widget.spec.config,
            size: widget.spec.frame.size,
            metrics: metrics,
            actions: actions,
            state: state,
            apps: apps)
        do {
            try descriptor.checkID?(widget.spec.id)
            return .success(try descriptor.make(context))
        } catch {
            return .failure(Self.configProblem(error))
        }
    }

    /// The problem that the error tile of this widget shows, or nil. It makes no view.
    /// A descriptor with no `checkConfig` can still fail later in `makeView`.
    public func problem(for widget: PlacedWidget) -> WidgetProblem? {
        switch descriptor(for: widget) {
        case .failure(let problem):
            return problem
        case .success(let descriptor):
            do {
                try descriptor.checkID?(widget.spec.id)
                try descriptor.checkConfig?(widget.spec.config)
                return nil
            } catch {
                return Self.configProblem(error)
            }
        }
    }

    private func descriptor(for widget: PlacedWidget) -> Result<WidgetDescriptor, WidgetProblem> {
        if let problem = widget.problem { return .failure(problem) }
        // The registry can change after validation, so a type can be missing here too.
        guard let descriptor = descriptors[widget.spec.type] else {
            return .failure(.unknownType(widget.spec.type))
        }
        return .success(descriptor)
    }

    private static func configProblem(_ error: any Error) -> WidgetProblem {
        if let error = error as? DecodingError { return .badConfig(error.summary) }
        return .badConfig(String(describing: error))
    }
}
