import EdgeCore
import SwiftUI

@MainActor public struct WidgetContext {
    public let instanceID: String
    public let config: JSONValue
    public let size: GridSize
    public let metrics: GridMetrics
    public let actions: any ActionDispatching

    public init(instanceID: String, config: JSONValue, size: GridSize, metrics: GridMetrics, actions: any ActionDispatching) {
        self.instanceID = instanceID
        self.config = config
        self.size = size
        self.metrics = metrics
        self.actions = actions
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
        for widget: PlacedWidget, metrics: GridMetrics, actions: any ActionDispatching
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
            actions: actions)
        do {
            return .success(try descriptor.make(context))
        } catch let error as DecodingError {
            return .failure(.badConfig(Self.describe(error)))
        } catch {
            return .failure(.badConfig(String(describing: error)))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        let context: DecodingError.Context
        switch error {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c):
            context = c
        @unknown default:
            return "The config has the wrong shape."
        }
        let path = context.codingPath.map(\.stringValue).joined(separator: ".")
        return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
    }
}
