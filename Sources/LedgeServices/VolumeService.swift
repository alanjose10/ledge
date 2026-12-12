import LedgeCore
import Foundation

/// Runs a `level` action. Tests of the action runner give a fake.
public protocol LevelControlling: Sendable {
    func perform(_ op: LevelOp) async throws
}

/// The system audio output. `CoreAudioOutput` is the real one, and tests give a fake.
/// Element 0 is the main element. Elements 1 and 2 are the left and right channels.
public protocol AudioOutput: Sendable {
    func defaultOutputDevice() -> UInt32?
    func hasVolume(device: UInt32, element: UInt32) -> Bool
    func isVolumeSettable(device: UInt32, element: UInt32) -> Bool
    func volume(device: UInt32, element: UInt32) -> Float?
    func setVolume(_ value: Float, device: UInt32, element: UInt32) -> Bool
    func isMuted(device: UInt32) -> Bool?
    func setMuted(_ muted: Bool, device: UInt32) -> Bool
    func deviceName(_ device: UInt32) -> String?
    func observeDefaultDevice(_ onChange: @escaping @Sendable () -> Void)
    func observe(device: UInt32, elements: [UInt32], _ onChange: @escaping @Sendable () -> Void)
    func stopObserving(device: UInt32)
}

struct VolumeFailure: FixedCauseError {
    let cause: String
    static let noControl = VolumeFailure(cause: "no volume control")
    static let noMute = VolumeFailure(cause: "no mute")
}

/// Publishes `core.volume` for the default output device, and sets its volume and mute.
///
/// The listeners of the device run on a queue of the output. Each one hops onto the actor. The actor reads the default
/// device again before a set, so a set never reaches a device that is no longer the default.
public actor VolumeService: LevelControlling {
    private let store: StateStore
    private let output: any AudioOutput
    private var started = false
    private var device: UInt32?
    private var elements: [UInt32] = []
    private var settable = false

    public init(store: StateStore, output: any AudioOutput) {
        self.store = store
        self.output = output
    }

    public func start() async {
        guard !started else { return }
        started = true
        output.observeDefaultDevice { [weak self] in
            Task { await self?.defaultDeviceChanged() }
        }
        await bind()
    }

    public func stop() async {
        guard started else { return }
        started = false
        if let device { output.stopObserving(device: device) }
        device = nil
    }

    public func perform(_ op: LevelOp) async throws {
        guard started else { throw VolumeFailure.noControl }
        if output.defaultOutputDevice() != device { await bind() }
        guard let device, settable else { throw VolumeFailure.noControl }
        switch op {
        case .set(let value, _):
            let clamped = Float(min(1, max(0, value.isFinite ? value : 0)))
            var allSet = true
            for element in elements where !output.setVolume(clamped, device: device, element: element) { allSet = false }
            if output.isMuted(device: device) == true { _ = output.setMuted(false, device: device) }
            await publish()
            if !allSet { throw VolumeFailure.noControl }
        case .toggleMute:
            guard let muted = output.isMuted(device: device) else { throw VolumeFailure.noMute }
            guard output.setMuted(!muted, device: device) else { throw VolumeFailure.noMute }
            await publish()
        }
    }

    private func defaultDeviceChanged() async {
        guard started else { return }
        if output.defaultOutputDevice() != device { await bind() } else { await publish() }
    }

    private func deviceChanged() async {
        guard started else { return }
        if output.defaultOutputDevice() != device { await bind() } else { await publish() }
    }

    /// Moves the observation to the current default device, then publishes.
    private func bind() async {
        if let old = device { output.stopObserving(device: old) }
        device = output.defaultOutputDevice()
        elements = []
        settable = false
        if let device {
            elements = Self.elements(of: device, output: output)
            settable = !elements.isEmpty && elements.allSatisfy { output.isVolumeSettable(device: device, element: $0) }
            output.observe(device: device, elements: elements.isEmpty ? [0, 1, 2] : elements) { [weak self] in
                Task { await self?.deviceChanged() }
            }
            LedgeLog.volume.info("The output device changed. settable=\(self.settable, privacy: .public)")
            if let name = output.deviceName(device) { LedgeLog.volume.debug("Output device: \(name, privacy: .private)") }
        } else {
            LedgeLog.volume.info("The Mac has no output device.")
        }
        await publish()
    }

    private static func elements(of device: UInt32, output: any AudioOutput) -> [UInt32] {
        if output.hasVolume(device: device, element: 0) { return [0] }
        return [1, 2].filter { output.hasVolume(device: device, element: $0) }
    }

    private func publish() async {
        let value = reading()
        do {
            try await store.publish(LevelControl.volume.topic, value)
        } catch {
            LedgeLog.volume.error("Cannot publish the volume topic.")
        }
    }

    private func reading() -> JSONValue {
        guard let device, settable else { return LevelTopicValue.noVolumeControl }
        let values = elements.compactMap { output.volume(device: device, element: $0).map(Double.init) }
        guard values.count == elements.count, values.allSatisfy({ !$0.isNaN }) else { return LevelTopicValue.noVolumeControl }
        let mean = values.reduce(0, +) / Double(values.count)
        return LevelTopicValue.volume(level: min(1, max(0, mean)), muted: output.isMuted(device: device) ?? false)
    }
}
