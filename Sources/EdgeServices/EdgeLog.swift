import os

public enum EdgeLog {
    private static let subsystem = "io.github.alanjose10.EdgeDashboard"
    public static let layout = Logger(subsystem: subsystem, category: "layout")
    public static let action = Logger(subsystem: subsystem, category: "action")
    public static let display = Logger(subsystem: subsystem, category: "display")
}
