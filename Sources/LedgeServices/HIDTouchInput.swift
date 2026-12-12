import LedgeCore
import Foundation
import IOKit.hid

@MainActor
public protocol TouchService: AnyObject {
    var onSample: ((TouchSample) -> Void)? { get set }
    var onDeviceRemoved: (() -> Void)? { get set }
    /// True when the input has a touch device of the Edge, false when it has none. No call before the input opens.
    var onDevicePresence: ((Bool) -> Void)? { get set }
    func start()
    func stop()
}

/// Reads the touch controller of the Edge and seizes it, so that a touch does not move the cursor.
@MainActor
public final class HIDTouchInput: TouchService {
    public var onSample: ((TouchSample) -> Void)?
    public var onDeviceRemoved: (() -> Void)?
    public var onDevicePresence: ((Bool) -> Void)?

    private var manager: IOHIDManager?
    /// The report buffer of each registered device. IOKit writes into it until the device is unregistered.
    private var buffers: [IOHIDDevice: UnsafeMutablePointer<UInt8>] = [:]
    private var requested = false

    static let vendorID = 0x27C0
    static let productID = 0x0859
    static let bufferSize = 64

    public init() {}

    public func start() {
        guard manager == nil else { return }
        let status = InputMonitoringPermission.status
        LedgeLog.touch.info("input monitoring status=\(String(describing: status), privacy: .public)")

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(
            manager, [kIOHIDVendorIDKey: Self.vendorID, kIOHIDProductIDKey: Self.productID] as CFDictionary)
        switch status {
        case .granted:
            break
        case .undetermined:
            // Ask only when the Edge is connected, so a Mac without it never sees the prompt.
            let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
            if !requested, !devices.isEmpty {
                requested = true
                LedgeLog.touch.info("input monitoring request")
                InputMonitoringPermission.request()
            }
            return
        case .denied:
            return
        }

        // The manager keeps this object alive while it runs. stop() gives the reference back.
        let context = Unmanaged.passRetained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, deviceMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, deviceRemoved, context)
        // The common modes include event tracking. A view in a mouse-tracking loop waits for the
        // mouse up, and only this callback can deliver it.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        LedgeLog.touch.info("seize result=\(Self.hex(result), privacy: .public)")
        guard result == kIOReturnSuccess else {
            // The open can fail for one interface after it seized another, so close all.
            close(manager)
            Unmanaged<HIDTouchInput>.fromOpaque(context).release()
            return
        }
        self.manager = manager
        // Without this line, a missing USB link of the Edge looks like a fault of the app.
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        if devices.isEmpty { logNoDevice() }
        onDevicePresence?(!devices.isEmpty)
    }

    private func logNoDevice() {
        let vendor = String(Self.vendorID, radix: 16)
        let product = String(Self.productID, radix: 16)
        LedgeLog.touch.info("no touch device vendor=0x\(vendor, privacy: .public) product=0x\(product, privacy: .public)")
    }

    public func stop() {
        guard let manager else { return }
        close(manager)
        self.manager = nil
        LedgeLog.touch.info("touch input stopped")
        Unmanaged.passUnretained(self).release()
    }

    private func close(_ manager: IOHIDManager) {
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        for buffer in buffers.values { buffer.deallocate() }
        buffers.removeAll()
    }

    fileprivate func matched(_ device: IOHIDDevice) {
        LedgeLog.touch.info("device match \(Self.describe(device), privacy: .public)")
        onDevicePresence?(true)
        guard buffers[device] == nil else { return }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.bufferSize)
        buffers[device] = buffer
        IOHIDDeviceRegisterInputReportCallback(
            device, buffer, Self.bufferSize, reportReceived, Unmanaged.passUnretained(self).toOpaque())
    }

    fileprivate func removed(_ device: IOHIDDevice) {
        LedgeLog.touch.info("device removal \(Self.describe(device), privacy: .public)")
        if let buffer = buffers.removeValue(forKey: device) {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.bufferSize, nil, nil)
            buffer.deallocate()
        }
        if buffers.isEmpty {
            logNoDevice()
            onDevicePresence?(false)
        }
        onDeviceRemoved?()
    }

    fileprivate func received(_ bytes: [UInt8], time: TimeInterval) {
        guard let sample = TouchReport.parse(bytes, time: time) else { return }
        onSample?(sample)
    }

    private static func describe(_ device: IOHIDDevice) -> String {
        let page = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? Int ?? -1
        let usage = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int ?? -1
        return "page=0x\(String(page, radix: 16)) usage=\(usage)"
    }

    private static func hex(_ code: IOReturn) -> String {
        "0x" + String(UInt32(bitPattern: code), radix: 16)
    }
}

// IOKit calls these on the main run loop, where the manager is scheduled.

private func deviceMatched(
    context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, device: IOHIDDevice
) {
    guard let context else { return }
    let input = Unmanaged<HIDTouchInput>.fromOpaque(context).takeUnretainedValue()
    // The callback runs on the main thread, so the device does not cross an isolation boundary.
    nonisolated(unsafe) let device = device
    MainActor.assumeIsolated { input.matched(device) }
}

private func deviceRemoved(
    context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?, device: IOHIDDevice
) {
    guard let context else { return }
    let input = Unmanaged<HIDTouchInput>.fromOpaque(context).takeUnretainedValue()
    // The callback runs on the main thread, so the device does not cross an isolation boundary.
    nonisolated(unsafe) let device = device
    MainActor.assumeIsolated { input.removed(device) }
}

private func reportReceived(
    context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType, reportID: UInt32, report: UnsafeMutablePointer<UInt8>, length: CFIndex
) {
    let time = ProcessInfo.processInfo.systemUptime
    guard let context else { return }
    // The buffer starts with the report ID, because the device uses report IDs.
    let bytes = Array(UnsafeBufferPointer(start: report, count: max(length, 0)))
    let input = Unmanaged<HIDTouchInput>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated { input.received(bytes, time: time) }
}
