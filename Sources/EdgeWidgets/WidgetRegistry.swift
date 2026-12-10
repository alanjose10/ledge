import EdgeCore
import SwiftUI

/// Brings an app that already runs to the front. An implementation never launches an app and never opens a URL or a path.
@MainActor public protocol AppActivating: AnyObject {
    /// Does nothing when no app with this bundle identifier runs.
    func activateRunningApp(bundleID: String)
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
    public let make: @MainActor @Sendable (WidgetContext) throws -> AnyView

    public init(
        type: String, displayName: String, sizeRule: SizeRule,
        make: @escaping @MainActor @Sendable (WidgetContext) throws -> AnyView
    ) {
        self.type = type
        self.displayName = displayName
        self.sizeRule = sizeRule
        self.make = make
    }
}

public protocol BuiltInWidget: Sendable {
    associatedtype Config: Decodable & Sendable
    associatedtype Body: View
    static var type: String { get }
    static var displayName: String { get }
    static var sizeRule: SizeRule { get }
    @MainActor static func body(config: Config, context: WidgetContext) -> Body
}

@MainActor public final class WidgetRegistry {
    private var descriptors: [String: WidgetDescriptor] = [:]

    public init() {}

    /// A second registration of a type replaces the first.
    public func register(_ descriptor: WidgetDescriptor) {
        descriptors[descriptor.type] = descriptor
    }

    public func register<W: BuiltInWidget>(_ widget: W.Type) {
        register(WidgetDescriptor(type: W.type, displayName: W.displayName, sizeRule: W.sizeRule) { context in
            AnyView(W.body(config: try context.config.decode(W.Config.self), context: context))
        })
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
        if let problem = widget.problem { return .failure(problem) }
        // The registry can change after validation, so a type can be missing here too.
        guard let descriptor = descriptors[widget.spec.type] else {
            return .failure(.unknownType(widget.spec.type))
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
            return .success(try descriptor.make(context))
        } catch let error as DecodingError {
            return .failure(.badConfig(error.summary))
        } catch {
            return .failure(.badConfig(String(describing: error)))
        }
    }
}
