import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

private let geocodingLondon = """
{"results":[{"id":1,"name":"London","latitude":51.50853,"longitude":-0.12574,"country_code":"GB","country":"United Kingdom"},\
{"id":2,"name":"London","latitude":42.98339,"longitude":-81.23304,"country_code":"CA","country":"Canada"}]}
"""
private let geocodingNone = #"{"generationtime_ms":0.09}"#
private let forecast = """
{"current":{"time":1797005700,"interval":900,"temperature_2m":5.7,"weather_code":0,"is_day":0},\
"hourly":{"time":[1797008400],"temperature_2m":[5.3],"weather_code":[0],"is_day":[0]},\
"daily":{"time":[1796947200],"temperature_2m_max":[10.2],"temperature_2m_min":[1.7],"precipitation_probability_max":[40]}}
"""

private struct Offline: Error {}

/// Answers by host from the fixtures, records each URL, and can fail.
private final class FakeFetcher: WeatherFetching {
    private struct State {
        var urls: [URL] = []
        var fails = false
        var geocoding = geocodingLondon
    }

    private let state = Mutex(State())

    var urls: [URL] { state.withLock { $0.urls } }
    var geocodingURLs: [URL] { urls.filter { $0.host == "geocoding-api.open-meteo.com" } }
    var forecastURLs: [URL] { urls.filter { $0.host == "api.open-meteo.com" } }
    var fails: Bool {
        get { state.withLock { $0.fails } }
        set { state.withLock { $0.fails = newValue } }
    }
    var geocoding: String {
        get { state.withLock { $0.geocoding } }
        set { state.withLock { $0.geocoding = newValue } }
    }

    func data(from url: URL) async throws -> Data {
        let reply: String? = state.withLock { state in
            state.urls.append(url)
            if state.fails { return nil }
            return url.host == "geocoding-api.open-meteo.com" ? state.geocoding : forecast
        }
        guard let reply else { throw Offline() }
        return Data(reply.utf8)
    }
}

private let london = WeatherCity(key: "london-gb", city: "London", country: "GB")!

private func queryItems(_ url: URL) -> [String] {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
}

/// A service whose clock moves on at each read and whose sleep waits until the task ends (a fake long pause).
private func makeService(_ store: StateStore, _ fetcher: FakeFetcher) -> WeatherService {
    let clock = Mutex(0.0)
    return WeatherService(
        store: store, fetcher: fetcher,
        sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
        now: { Date(timeIntervalSince1970: 1_797_000_000 + clock.withLock { $0 += 1; return $0 }) })
}

/// Holds every request until `release`; later requests pass at once.
private final class GatedFetcher: WeatherFetching {
    private struct State {
        var released = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    var waiting: Int { state.withLock { $0.waiting.count } }

    func release() {
        let waiting = state.withLock { state in
            state.released = true
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }

    func data(from url: URL) async throws -> Data {
        await withCheckedContinuation { continuation in
            let pass = state.withLock { state in
                if !state.released { state.waiting.append(continuation) }
                return state.released
            }
            if pass { continuation.resume() }
        }
        return Data((url.host == "geocoding-api.open-meteo.com" ? geocodingLondon : forecast).utf8)
    }
}

@Suite struct WeatherServiceTests {
    // Checks that a weather request has a fixed User-Agent and Accept-Language, with no app, system or locale data.
    @Test func requestHeadersAreFixed() {
        let headers = URLSessionWeatherFetcher.makeConfiguration().httpAdditionalHeaders as? [String: String]
        #expect(headers == ["User-Agent": "Ledge", "Accept-Language": "en"])
    }

    // Checks that each wake gets its own retries, also after the retries of an earlier outage ran out.
    @Test func wakeRestoresRetries() async {
        let fetcher = FakeFetcher()
        fetcher.fails = true
        let service = WeatherService(store: StateStore(), fetcher: fetcher, sleep: { _ in await Task.yield() })
        await service.apply(cities: [london])
        _ = await waitUntil { fetcher.geocodingURLs.count >= 4 }
        #expect(fetcher.geocodingURLs.count == 4)
        await service.didWake()
        _ = await waitUntil { fetcher.geocodingURLs.count >= 8 }
        // Absence check: no signal shows that a ninth request will not come, so wait a short time.
        try? await Task.sleep(for: .milliseconds(50))
        #expect(fetcher.geocodingURLs.count == 8)
        await service.stop()
    }

    // Checks that a city with a not-found value is not geocoded again by a wake.
    @Test func notFoundIsNotGeocodedAgain() async {
        let fetcher = FakeFetcher()
        fetcher.geocoding = geocodingNone
        let service = makeService(StateStore(), fetcher)
        await service.apply(cities: [london])
        await service.didWake()
        #expect(fetcher.geocodingURLs.count == 1)
        // The city leaves and returns: the removal deleted the value, so it geocodes again.
        await service.apply(cities: [])
        await service.apply(cities: [london])
        #expect(fetcher.geocodingURLs.count == 2)
        await service.stop()
    }

    // Checks that a value that arrives after the city left the list is not published.
    @Test func lateValueIsDropped() async {
        let store = StateStore()
        let fetcher = GatedFetcher()
        let service = WeatherService(store: store, fetcher: fetcher, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        let first = Task { await service.apply(cities: [london]) }
        _ = await waitUntil { fetcher.waiting > 0 }
        #expect(fetcher.waiting > 0)
        await service.apply(cities: [])
        fetcher.release()
        await first.value
        #expect(await store.get(london.topic) == nil)
        await service.stop()
    }

    // Checks that a new city gets a value with its position, after one geocoding and one forecast request.
    @Test func newCityGetsValue() async throws {
        let store = StateStore()
        let fetcher = FakeFetcher()
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        let entry = try #require(await store.get(london.topic))
        guard case .object(let object) = entry.value else { Issue.record("not an object"); return }
        #expect(object["latitude"] == .number(51.50853))
        #expect(object["city"] == .string("London"))
        #expect(fetcher.geocodingURLs.count == 1)
        #expect(fetcher.forecastURLs.count == 1)
        await service.stop()
    }

    // Checks that a second refresh uses the stored position and makes no geocoding request.
    @Test func positionReused() async {
        let store = StateStore()
        let fetcher = FakeFetcher()
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        await service.didWake()
        #expect(fetcher.geocodingURLs.count == 1)
        #expect(fetcher.forecastURLs.count == 2)
        await service.stop()
    }

    // Checks that a stored latitude out of range never reaches the forecast URL: the service looks the city up again.
    @Test func storedPositionOutOfRange() async throws {
        let store = StateStore()
        try await store.publish(
            london.topic, .object(["city": .string("London"), "latitude": .number(1e300), "longitude": .number(-0.12574)]))
        let fetcher = FakeFetcher()
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        #expect(fetcher.geocodingURLs.count == 1)
        #expect(fetcher.forecastURLs == [OpenMeteo.forecastURL(latitude: 51.50853, longitude: -0.12574)])
        await service.stop()
    }

    // Checks that a request carries only the Task 3 query items: the city name, or the position of the value.
    @Test func requestsCarryOnlyNameOrPosition() async {
        let store = StateStore()
        let fetcher = FakeFetcher()
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        let geocoding = fetcher.geocodingURLs[0]
        #expect(geocoding == OpenMeteo.geocodingURL(city: "London"))
        #expect(queryItems(geocoding) == ["name", "count", "language", "format"])
        let forecastURL = fetcher.forecastURLs[0]
        #expect(forecastURL == OpenMeteo.forecastURL(latitude: 51.50853, longitude: -0.12574))
        #expect(queryItems(forecastURL).first == "latitude")
        await service.stop()
    }

    // Checks that a geocoding reply with no result gives the not-found value and no forecast request.
    @Test func notFoundValue() async throws {
        let store = StateStore()
        let fetcher = FakeFetcher()
        fetcher.geocoding = geocodingNone
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        let entry = try #require(await store.get(london.topic))
        #expect(entry.value == OpenMeteo.notFoundValue(city: "London"))
        #expect(fetcher.forecastURLs.isEmpty)
        await service.stop()
    }

    // Checks that a failed request writes nothing, so the entry and its updatedAt stay the same.
    @Test func failureKeepsValue() async throws {
        let store = StateStore()
        let fetcher = FakeFetcher()
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        let before = try #require(await store.get(london.topic))
        fetcher.fails = true
        await service.didWake()
        #expect(fetcher.forecastURLs.count == 2)
        #expect(await store.get(london.topic) == before)
        await service.stop()
    }

    // Checks that a city that leaves the list loses its topic, and an old topic that is not in the list goes too.
    @Test func removedCityLosesTopic() async throws {
        let oslo = Topic("weather.oslo")!
        let store = StateStore()
        try await store.publish(oslo, .object(["city": .string("Oslo")]))
        let service = makeService(store, FakeFetcher())
        await service.apply(cities: [london])
        #expect(await store.get(oslo) == nil)
        #expect(await store.get(london.topic) != nil)
        await service.apply(cities: [])
        #expect(await store.get(london.topic) == nil)
        await service.stop()
    }

    // Checks that a layout that does not load keeps the topics and sends no request.
    @Test func nilListKeepsTopics() async {
        let store = StateStore()
        let fetcher = FakeFetcher()
        let service = makeService(store, fetcher)
        await service.apply(cities: [london])
        let count = fetcher.urls.count
        await service.apply(cities: nil)
        #expect(await store.get(london.topic) != nil)
        #expect(fetcher.urls.count == count)
        await service.stop()
    }

    // Checks that the city name in the value is cut with the text bound.
    @Test func longCityNameIsCut() async throws {
        let long = try #require(WeatherCity(key: "x", city: String(repeating: "a", count: 500), country: nil))
        let store = StateStore()
        let service = makeService(store, FakeFetcher())
        await service.apply(cities: [long])
        let entry = try #require(await store.get(long.topic))
        guard case .object(let object) = entry.value, case .string(let name)? = object["city"] else {
            Issue.record("no city"); return
        }
        #expect(name.count == WeatherConfig.maxCityLength)
        await service.stop()
    }

    // Checks that a stopped service makes no request, also at a wake, and a new start requests the forecast at once.
    @Test func restartAfterStopRefreshes() async {
        let fetcher = FakeFetcher()
        let service = makeService(StateStore(), fetcher)
        await service.apply(cities: [london])
        // The first start, as in the app: the stop must then end a loop that runs.
        await service.start()
        let started = await waitUntil { fetcher.forecastURLs.count == 2 }
        #expect(started, "The first start made no request in 2 s.")
        await service.stop()
        await service.didWake()
        #expect(fetcher.forecastURLs.count == 2)
        await service.start()
        let refreshed = await waitUntil { fetcher.forecastURLs.count == 3 }
        #expect(refreshed, "The new start made no request in 2 s.")
        await service.stop()
    }
}
