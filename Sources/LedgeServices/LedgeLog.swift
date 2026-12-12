import os

public enum LedgeLog {
    private static let subsystem = "io.github.alanjose10.EdgeDashboard"
    public static let layout = Logger(subsystem: subsystem, category: "layout")
    public static let action = Logger(subsystem: subsystem, category: "action")
    public static let display = Logger(subsystem: subsystem, category: "display")
    public static let state = Logger(subsystem: subsystem, category: "state")
    public static let socket = Logger(subsystem: subsystem, category: "socket")
    public static let claude = Logger(subsystem: subsystem, category: "claude")
    public static let media = Logger(subsystem: subsystem, category: "media")
    public static let weather = Logger(subsystem: subsystem, category: "weather")
    public static let calendar = Logger(subsystem: subsystem, category: "calendar")
    public static let timer = Logger(subsystem: subsystem, category: "timer")
    public static let volume = Logger(subsystem: subsystem, category: "volume")
    public static let touch = Logger(subsystem: subsystem, category: "touch")
    public static let brightness = Logger(subsystem: subsystem, category: "brightness")
}
