import Testing
@testable import LedgeCore

@Suite struct WeatherScheduleTests {
    // Checks that a failure retries after the delay, and that the third retry in a row is the last.
    @Test func retriesStopAfterThree() {
        let delay = Duration.seconds(60)
        #expect(WeatherSchedule.retryDelay(failures: 0, base: delay) == nil)
        #expect(WeatherSchedule.retryDelay(failures: 1, base: delay) == delay)
        #expect(WeatherSchedule.retryDelay(failures: 3, base: delay) == delay)
        #expect(WeatherSchedule.retryDelay(failures: 4, base: delay) == nil)
    }

    // Checks the standard timing: a refresh every 15 minutes, a retry after 60 seconds.
    @Test func standardTiming() {
        #expect(WeatherSchedule.interval == .seconds(900))
        #expect(WeatherSchedule.retryDelay == .seconds(60))
    }
}
