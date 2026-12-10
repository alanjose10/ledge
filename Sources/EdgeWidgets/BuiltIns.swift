@MainActor public func registerBuiltIns(_ registry: WidgetRegistry) {
    registry.register(ClockWidget.self)
    registry.register(ButtonWidget.self)
    registry.register(TextWidget.self)
    registry.register(ProgressWidget.self)
    registry.register(StatusListWidget.self)
    registry.register(ClaudeSessionsWidget.self)
    registry.register(WebWidget.self)
    registry.register(NowPlayingWidget.self)
}
