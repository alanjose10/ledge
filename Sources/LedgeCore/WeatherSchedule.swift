/// The timing of the weather refresh. Pure: the service loop uses it.
public enum WeatherSchedule {
    public static let interval: Duration = .seconds(900)
    public static let retryDelay: Duration = .seconds(60)
    public static let maxRetries = 3

    /// The wait before the next retry after `failures` failures in a row, or nil when the retries are used up.
    public static func retryDelay(failures: Int, base: Duration = retryDelay) -> Duration? {
        (1...maxRetries).contains(failures) ? base : nil
    }
}
