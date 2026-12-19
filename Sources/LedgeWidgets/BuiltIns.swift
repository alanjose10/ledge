/// With `loadsWebPages` false, the web widget type keeps its size rule and its config check, but shows a tile with
/// a fixed text and loads no page.
@MainActor public func registerBuiltIns(_ registry: WidgetRegistry, loadsWebPages: Bool = true) {
    registry.register(ClockWidget.self)
    registry.register(ButtonWidget.self)
    registry.register(TextWidget.self)
    registry.register(ProgressWidget.self)
    registry.register(StatusListWidget.self)
    registry.register(UsageWidget.self)
    registry.register(ClaudeSessionsWidget.self)
    registry.register(AttentionWidget.self)
    registry.register(GitHubWidget.self)
    registry.register(SessionPetWidget.self)
    registry.register(SystemGraphWidget.self)
    if loadsWebPages {
        registry.register(WebWidget.self)
    } else {
        registry.register(WebWidget.offDescriptor)
    }
    registry.register(NowPlayingWidget.self)
    registry.register(WeatherWidget.self)
    registry.register(CalendarWidget.self)
    registry.register(TimerWidget.self)
    registry.register(SliderWidget.self)
}
