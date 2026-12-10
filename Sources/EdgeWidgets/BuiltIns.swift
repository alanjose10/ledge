@MainActor public func registerBuiltIns(_ registry: WidgetRegistry) {
    registry.register(ClockWidget.self)
    registry.register(ButtonWidget.self)
}
