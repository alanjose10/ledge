import CoreAudio
import Foundation
import Synchronization

/// The system audio output through CoreAudio. It holds no logic: `VolumeService` decides what to read and set.
/// No automatic test runs it, because it reads and writes the real volume of the Mac.
public final class CoreAudioOutput: AudioOutput {
    private struct Listener: @unchecked Sendable {
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let queue = DispatchQueue(label: "io.github.alanjose10.EdgeDashboard.core-audio")
    private let defaultListener = Mutex<Listener?>(nil)
    private let listeners = Mutex<[UInt32: [Listener]]>([:])

    public init() {}

    private static func address(_ selector: AudioObjectPropertySelector, element: UInt32 = 0) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    private static let defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    public func defaultOutputDevice() -> UInt32? {
        var address = Self.defaultDeviceAddress
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    public func hasVolume(device: UInt32, element: UInt32) -> Bool {
        var address = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
        return AudioObjectHasProperty(device, &address)
    }

    public func isVolumeSettable(device: UInt32, element: UInt32) -> Bool {
        var address = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    public func volume(device: UInt32, element: UInt32) -> Float? {
        var address = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    public func setVolume(_ value: Float, device: UInt32, element: UInt32) -> Bool {
        var address = Self.address(kAudioDevicePropertyVolumeScalar, element: element)
        var value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    public func isMuted(device: UInt32) -> Bool? {
        var address = Self.address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    public func setMuted(_ muted: Bool, device: UInt32) -> Bool {
        var address = Self.address(kAudioDevicePropertyMute)
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    public func deviceName(_ device: UInt32) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    public func observeDefaultDevice(_ onChange: @escaping @Sendable () -> Void) {
        var address = Self.defaultDeviceAddress
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        let old = defaultListener.withLock { current -> Listener? in
            let old = current
            current = Listener(address: address, block: block)
            return old
        }
        if var oldAddress = old?.address, let oldBlock = old?.block {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &oldAddress, queue, oldBlock)
        }
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        if status != noErr {
            LedgeLog.volume.info("Cannot observe the default output device. status=\(status, privacy: .public)")
        }
    }

    public func observe(device: UInt32, elements: [UInt32], _ onChange: @escaping @Sendable () -> Void) {
        stopObserving(device: device)
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        var added = elements.map { Listener(address: Self.address(kAudioDevicePropertyVolumeScalar, element: $0), block: block) }
        added.append(Listener(address: Self.address(kAudioDevicePropertyMute), block: block))
        for listener in added {
            var address = listener.address
            let status = AudioObjectAddPropertyListenerBlock(device, &address, queue, listener.block)
            if status != noErr {
                LedgeLog.volume.info(
                    "Cannot observe the output device. selector=\(address.mSelector, privacy: .public) status=\(status, privacy: .public)")
            }
        }
        listeners.withLock { $0[device] = added }
    }

    public func stopObserving(device: UInt32) {
        let removed = listeners.withLock { $0.removeValue(forKey: device) } ?? []
        for listener in removed {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(device, &address, queue, listener.block)
        }
    }
}
