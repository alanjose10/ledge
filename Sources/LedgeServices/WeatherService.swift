import LedgeCore
import Foundation

/// The network call of the weather service. Tests give a fake, so no automatic test uses the network.
public protocol WeatherFetching: Sendable {
    func data(from url: URL) async throws -> Data
}

struct WeatherRequestFailed: Error {}

/// An ephemeral session with no cookies, no cache and fixed headers: a request carries only its URL.
public struct URLSessionWeatherFetcher: WeatherFetching {
    private let session: URLSession

    public init() {
        session = URLSession(configuration: Self.makeConfiguration())
    }

    static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        // Fixed values replace the default User-Agent (app, CFNetwork and Darwin versions) and the user's languages.
        // CFNetwork always adds an Accept-Language, so a fixed one is the only way to keep the locale off the request.
        configuration.httpAdditionalHeaders = ["User-Agent": "Ledge", "Accept-Language": "en"]
        return configuration
    }

    public func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw WeatherRequestFailed() }
        return data
    }
}

/// Publishes `weather.<city key>` for each city of the layout, on a schedule.
///
/// A refresh awaits the network, so the actor is reentrant there. The set `running` lets one refresh of a city
/// run at a time, and a refresh checks after its awaits that the city is still wanted.
public actor WeatherService {
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    private let store: StateStore
    private let fetcher: any WeatherFetching
    private let interval: Duration
    private let retryDelay: Duration
    private let sleep: Sleep
    private let now: @Sendable () -> Date

    private var cities: [WeatherCity] = []
    private var running: Set<String> = []
    private var failures: [String: Int] = [:]
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var loopTask: Task<Void, Never>?
    private var stopped = false

    public init(
        store: StateStore, fetcher: any WeatherFetching = URLSessionWeatherFetcher(),
        interval: Duration = WeatherSchedule.interval, retryDelay: Duration = WeatherSchedule.retryDelay,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.fetcher = fetcher
        self.interval = interval
        self.retryDelay = retryDelay
        self.sleep = sleep
        self.now = now
    }

    /// Starts the loop: refresh all cities, then sleep `interval`. A second call while the loop runs does nothing.
    public func start() {
        guard loopTask == nil else { return }
        stopped = false
        let interval = self.interval
        let sleep = self.sleep
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAll()
                do {
                    try await sleep(interval)
                } catch {
                    return
                }
            }
        }
    }

    /// Stops the loop and the retries and waits for the loop. The topics stay: the last value is still the last known weather.
    public func stop() async {
        stopped = true
        retryTasks.values.forEach { $0.cancel() }
        retryTasks = [:]
        guard let task = loopTask else { return }
        loopTask = nil
        task.cancel()
        await task.value
    }

    /// Sets the cities. Nil means no layout loaded: the topics stay and no request goes out.
    /// A topic of a city that is not in the list goes, also one from an earlier run. Returns after the refreshes of the new cities.
    public func apply(cities list: [WeatherCity]?) async {
        guard let list else { return }
        let known = Set(cities.map(\.key))
        let wanted = Set(list.map(\.key))
        cities = list
        for key in failures.keys where !wanted.contains(key) { failures[key] = nil }
        for key in retryTasks.keys where !wanted.contains(key) {
            retryTasks[key]?.cancel()
            retryTasks[key] = nil
        }
        var removed = 0
        for entry in await store.list(prefix: "weather.") {
            let key = String(entry.topic.name.dropFirst("weather.".count))
            if !wanted.contains(key) {
                _ = await store.delete(entry.topic)
                removed += 1
            }
        }
        LedgeLog.weather.info("Weather cities: \(list.count, privacy: .public) wanted, \(removed, privacy: .public) removed.")
        for city in list where !known.contains(city.key) { await refresh(city, geocodesNotFound: true) }
    }

    /// The system woke up: refreshes all cities at once. The network may need a moment, so each wake gets its own retries.
    public func didWake() async {
        failures = [:]
        await refreshAll()
    }

    private func refreshAll() async {
        for city in cities { await refresh(city) }
    }

    /// `geocodesNotFound` is true only for a city that is new to the service: the schedule never repeats a failed search.
    private func refresh(_ city: WeatherCity, geocodesNotFound: Bool = false) async {
        guard !stopped, !running.contains(city.key) else { return }
        if !geocodesNotFound, await isNotFound(city) { return }
        guard !running.contains(city.key) else { return }
        running.insert(city.key)
        defer { running.remove(city.key) }
        LedgeLog.weather.debug("Refresh of \(city.city, privacy: .private)")

        switch await fetchValue(for: city) {
        case .failed:
            LedgeLog.weather.info("Weather refresh: failed.")
            scheduleRetry(city)
        case .value(let value, let outcome):
            // A stop or a layout change during the awaits means that nobody wants this value.
            guard !stopped, cities.contains(where: { $0.key == city.key }) else { return }
            failures[city.key] = nil
            retryTasks[city.key]?.cancel()
            retryTasks[city.key] = nil
            do {
                try await store.publish(city.topic, value)
                LedgeLog.weather.info("Weather refresh: \(outcome, privacy: .public).")
            } catch {
                LedgeLog.weather.error("Cannot store the weather value.")
            }
        }
    }

    private enum Fetched {
        case failed
        case value(JSONValue, outcome: String)
    }

    private func fetchValue(for city: WeatherCity) async -> Fetched {
        var position = await storedPosition(city)
        if position == nil {
            guard let data = try? await fetcher.data(from: OpenMeteo.geocodingURL(city: city.city)),
                  let results = OpenMeteo.parseGeocoding(data) else { return .failed }
            guard let pick = OpenMeteo.pick(results, country: city.country) else {
                return .value(OpenMeteo.notFoundValue(city: BoundedText.cut(city.city, max: WeatherConfig.maxCityLength)), outcome: "not found")
            }
            position = (pick.latitude, pick.longitude)
        }
        guard let (latitude, longitude) = position,
              let data = try? await fetcher.data(from: OpenMeteo.forecastURL(latitude: latitude, longitude: longitude)),
              let forecast = OpenMeteo.parseForecast(data, now: now()) else { return .failed }
        let value = OpenMeteo.value(
            city: BoundedText.cut(city.city, max: WeatherConfig.maxCityLength), latitude: latitude, longitude: longitude,
            forecast: forecast, updatedAt: now())
        return .value(value, outcome: "ok")
    }

    private func isNotFound(_ city: WeatherCity) async -> Bool {
        guard case .object(let object)? = await store.get(city.topic)?.value else { return false }
        return object["problem"] == .string("not-found")
    }

    private func storedPosition(_ city: WeatherCity) async -> (Double, Double)? {
        guard case .object(let object)? = await store.get(city.topic)?.value,
              case .number(let latitude)? = object["latitude"], case .number(let longitude)? = object["longitude"],
              OpenMeteo.isValidPosition(latitude: latitude, longitude: longitude) else { return nil }
        return (latitude, longitude)
    }

    private func scheduleRetry(_ city: WeatherCity) {
        let count = (failures[city.key] ?? 0) + 1
        failures[city.key] = count
        guard !stopped, retryTasks[city.key] == nil,
              let delay = WeatherSchedule.retryDelay(failures: count, base: retryDelay) else { return }
        let sleep = self.sleep
        retryTasks[city.key] = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            await self?.retry(city)
        }
    }

    private func retry(_ city: WeatherCity) async {
        retryTasks[city.key] = nil
        guard cities.contains(where: { $0.key == city.key }) else { return }
        await refresh(city)
    }
}
