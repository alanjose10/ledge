import Foundation
import Synchronization
import Testing
import LedgeCore
@testable import LedgeServices

private final class FakeAudio: AudioOutput, @unchecked Sendable {
    struct Device {
        var volumes: [UInt32: Float] = [:]
        var settable = true
        var muted: Bool? = false
    }

    private struct State {
        var defaultDevice: UInt32?
        var devices: [UInt32: Device] = [:]
        var calls: [String] = []
        var defaultCallback: (@Sendable () -> Void)?
        var callbacks: [UInt32: @Sendable () -> Void] = [:]
    }

    private let state = Mutex(State())

    init(defaultDevice: UInt32?, devices: [UInt32: Device]) {
        state.withLock {
            $0.defaultDevice = defaultDevice
            $0.devices = devices
        }
    }

    var calls: [String] { state.withLock { $0.calls } }
    func device(_ id: UInt32) -> Device? { state.withLock { $0.devices[id] } }
    func change(_ id: UInt32, _ body: (inout Device) -> Void) { state.withLock { body(&$0.devices[id]!) } }
    func setDefault(_ id: UInt32?) { state.withLock { $0.defaultDevice = id } }
    func fireDefault() { state.withLock { $0.defaultCallback }?() }
    func fire(_ id: UInt32) { state.withLock { $0.callbacks[id] }?() }

    func defaultOutputDevice() -> UInt32? { state.withLock { $0.defaultDevice } }
    func hasVolume(device: UInt32, element: UInt32) -> Bool {
        state.withLock { $0.devices[device]?.volumes[element] != nil }
    }
    func isVolumeSettable(device: UInt32, element: UInt32) -> Bool { state.withLock { $0.devices[device]?.settable ?? false } }
    func volume(device: UInt32, element: UInt32) -> Float? { state.withLock { $0.devices[device]?.volumes[element] } }
    func setVolume(_ value: Float, device: UInt32, element: UInt32) -> Bool {
        state.withLock {
            $0.calls.append("set(\(device),\(element),\(value))")
            guard $0.devices[device]?.volumes[element] != nil else { return false }
            $0.devices[device]?.volumes[element] = value
            return true
        }
    }
    func isMuted(device: UInt32) -> Bool? { state.withLock { $0.devices[device]?.muted } }
    func setMuted(_ muted: Bool, device: UInt32) -> Bool {
        state.withLock {
            $0.calls.append("mute(\(device),\(muted))")
            guard $0.devices[device]?.muted != nil else { return false }
            $0.devices[device]?.muted = muted
            return true
        }
    }
    func deviceName(_ device: UInt32) -> String? { "Fake \(device)" }
    func observeDefaultDevice(_ onChange: @escaping @Sendable () -> Void) {
        state.withLock {
            $0.calls.append("observeDefault")
            $0.defaultCallback = onChange
        }
    }
    func observe(device: UInt32, elements: [UInt32], _ onChange: @escaping @Sendable () -> Void) {
        state.withLock {
            $0.calls.append("observe(\(device))")
            $0.callbacks[device] = onChange
        }
    }
    func stopObserving(device: UInt32) {
        state.withLock {
            $0.calls.append("stopObserving(\(device))")
            $0.callbacks[device] = nil
        }
    }
}

private let topic = LevelControl.volume.topic

private func level(_ value: Double, muted: Bool = false) -> JSONValue {
    LevelTopicValue.volume(level: value, muted: muted)
}

private func published(_ store: StateStore) async -> JSONValue? { await store.get(topic)?.value }

private func waitForTopic(_ store: StateStore, _ expected: JSONValue) async -> Bool {
    await waitUntil { await published(store) == expected }
}

@Suite struct VolumeServiceTests {
    // Checks that start publishes the level and the mute state of the default device.
    @Test func startPublishes() async {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.42])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        #expect(await published(store) == level(Double(Float(0.42))))
        #expect(audio.calls == ["observeDefault", "observe(7)"])
    }

    // Checks that a second start does nothing.
    @Test func secondStartDoesNothing() async {
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5])])
        let service = VolumeService(store: StateStore(), output: audio)
        await service.start()
        await service.start()
        #expect(audio.calls == ["observeDefault", "observe(7)"])
    }

    // Checks that a device with no main volume uses the mean of channels 1 and 2, and a set writes both.
    @Test func channelFallback() async throws {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [1: 0.4, 2: 0.6])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        #expect(await published(store) == level((Double(Float(0.4)) + Double(Float(0.6))) / 2))
        try await service.perform(.set(value: 0.8, final: false))
        #expect(audio.device(7)?.volumes == [1: 0.8, 2: 0.8])
    }

    // Checks that a device with no settable volume publishes the problem, and a set throws.
    @Test func notSettable() async {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5], settable: false)])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        #expect(await published(store) == LevelTopicValue.noVolumeControl)
        await #expect(throws: (any Error).self) { try await service.perform(.set(value: 0.2, final: true)) }
        do {
            try await service.perform(.set(value: 0.2, final: true))
        } catch let error as any FixedCauseError {
            #expect(error.cause == "no volume control")
        } catch {
            Issue.record("The error is not a FixedCauseError.")
        }
        #expect(audio.device(7)?.volumes[0] == 0.5)
    }

    // Checks that no default device publishes the problem.
    @Test func noDevice() async {
        let store = StateStore()
        let service = VolumeService(store: store, output: FakeAudio(defaultDevice: nil, devices: [:]))
        await service.start()
        #expect(await published(store) == LevelTopicValue.noVolumeControl)
    }

    // Checks that a change of the default device moves the observation and publishes the new device.
    @Test func deviceChangeMoves() async {
        let store = StateStore()
        let audio = FakeAudio(
            defaultDevice: 7, devices: [7: .init(volumes: [0: 0.2]), 9: .init(volumes: [0: 0.9])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        audio.setDefault(9)
        audio.fireDefault()
        #expect(await waitForTopic(store, level(Double(Float(0.9)))))
        #expect(audio.calls.suffix(2) == ["stopObserving(7)", "observe(9)"])
    }

    // Checks that a change of the device volume by another app reaches the topic.
    @Test func outsideChangePublishes() async {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        audio.change(7) { $0.volumes[0] = 0.3 }
        audio.fire(7)
        #expect(await waitForTopic(store, level(Double(Float(0.3)))))
    }

    // Checks that a set on a muted device unmutes it.
    @Test func setUnmutes() async throws {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.1], muted: true)])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        try await service.perform(.set(value: 0.6, final: false))
        #expect(audio.device(7)?.volumes[0] == 0.6)
        #expect(audio.device(7)?.muted == false)
        #expect(await published(store) == level(Double(Float(0.6)), muted: false))
    }

    // Checks that toggle mute flips the mute state and publishes it.
    @Test func toggleMute() async throws {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        try await service.perform(.toggleMute)
        #expect(await published(store) == level(0.5, muted: true))
        try await service.perform(.toggleMute)
        #expect(await published(store) == level(0.5, muted: false))
    }

    // Checks that a device with no mute property throws "no mute" and publishes muted false.
    @Test func noMuteProperty() async {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5], muted: nil)])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        #expect(await published(store) == level(0.5, muted: false))
        do {
            try await service.perform(.toggleMute)
            Issue.record("toggleMute did not throw.")
        } catch let error as any FixedCauseError {
            #expect(error.cause == "no mute")
        } catch {
            Issue.record("The error is not a FixedCauseError.")
        }
    }

    // Checks that NaN gives the problem and a value above 1 gives level 1.
    @Test func badValues() async {
        let store = StateStore()
        let audio = FakeAudio(defaultDevice: 7, devices: [7: .init(volumes: [0: .nan])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        #expect(await published(store) == LevelTopicValue.noVolumeControl)
        audio.change(7) { $0.volumes[0] = 1.3 }
        audio.fire(7)
        #expect(await waitForTopic(store, level(1)))
    }

    // Checks that after a default-device change a set moves the new device only.
    @Test func deviceChangeMidDrag() async throws {
        let store = StateStore()
        let audio = FakeAudio(
            defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5]), 9: .init(volumes: [0: 0.5])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        try await service.perform(.set(value: 0.3, final: false))
        audio.setDefault(9)
        audio.fireDefault()
        #expect(await waitForTopic(store, level(Double(Float(0.5)))))
        try await service.perform(.set(value: 0.4, final: false))
        #expect(audio.device(9)?.volumes[0] == 0.4)
        #expect(audio.device(7)?.volumes[0] == 0.3)
    }

    // Checks that a set after a default-device change with no listener call moves the new device only.
    @Test func setReadsDefaultDeviceAgain() async throws {
        let store = StateStore()
        let audio = FakeAudio(
            defaultDevice: 7, devices: [7: .init(volumes: [0: 0.5]), 9: .init(volumes: [0: 0.5])])
        let service = VolumeService(store: store, output: audio)
        await service.start()
        audio.setDefault(9)
        try await service.perform(.set(value: 0.4, final: true))
        #expect(audio.device(9)?.volumes[0] == 0.4)
        #expect(audio.device(7)?.volumes[0] == 0.5)
        #expect(await published(store) == level(Double(Float(0.4))))
    }
}
