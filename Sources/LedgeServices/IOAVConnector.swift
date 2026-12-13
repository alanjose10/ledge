import LedgeCore
import Foundation
import IOKit

/// The three private `IOAVService` functions of `IOKit.framework`.
/// They load with `dlsym` at the first use, so a macOS update that removes one never stops the app at launch.
private struct AVFunctions: @unchecked Sendable {
    typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias I2C = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    let create: Create
    let read: I2C
    let write: I2C

    /// Nil when one symbol is absent. A global `let` runs this once, at the first use.
    static let shared: AVFunctions? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let create = dlsym(defaultHandle, "IOAVServiceCreateWithService"),
              let read = dlsym(defaultHandle, "IOAVServiceReadI2C"),
              let write = dlsym(defaultHandle, "IOAVServiceWriteI2C")
        else {
            LedgeLog.brightness.info("A private IOAVService symbol is absent. The Edge brightness is not available.")
            return nil
        }
        return AVFunctions(
            create: unsafeBitCast(create, to: Create.self),
            read: unsafeBitCast(read, to: I2C.self),
            write: unsafeBitCast(write, to: I2C.self))
    }()
}

/// Finds the `DCPAVServiceProxy` of the display with the given IDs, as in the MonitorControl method.
/// It gives a transport only when the EDID header that the display itself sends matches the IDs.
public struct IOAVConnector: DDCConnecting {
    static let edidHeaderLength = 12

    public init() {}

    public func connect(ids: DisplayIDs) -> (any DDCTransport)? {
        guard let functions = AVFunctions.shared else { return nil }
        guard let service = Self.findProxy(ids: ids) else {
            LedgeLog.brightness.info("No external display service matches the Edge.")
            return nil
        }
        defer { IOObjectRelease(service) }
        guard let avService = functions.create(kCFAllocatorDefault, service)?.takeRetainedValue() else {
            LedgeLog.brightness.info("Cannot make the display service of the Edge.")
            return nil
        }
        let transport = IOAVTransport(service: avService, functions: functions)
        let edid = transport.read(address: DDCPacket.edidAddress, offset: 0, count: Self.edidHeaderLength)
        guard edid.result == 0, EDIDIdentity.headerMatches(edid.bytes, ids: ids) else {
            let code = "0x" + String(UInt32(bitPattern: edid.result), radix: 16, uppercase: true)
            LedgeLog.brightness.info("The EDID of the matched display is not the Edge. Result: \(code, privacy: .public)")
            return nil
        }
        LedgeLog.brightness.info("The Edge display service is found.")
        return transport
    }

    /// Walks the service plane and returns the picked proxy, retained. The caller releases it.
    private static func findProxy(ids: DisplayIDs) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IORegistryCreateIterator(
            kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var entries: [AVServiceMatch.Entry] = []
        var proxies: [Int: io_service_t] = [:]
        defer { for proxy in proxies.values { IOObjectRelease(proxy) } }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            let className = IOObjectCopyClass(entry)?.takeRetainedValue() as String?
            switch className {
            case "IOMobileFramebufferShim", "AppleCLCD2":
                let uuid = IORegistryEntryCreateCFProperty(entry, "EDID UUID" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String
                entries.append(.framebuffer(edidUUID: uuid))
                IOObjectRelease(entry)
            case "DCPAVServiceProxy":
                let location = IORegistryEntrySearchCFProperty(
                    entry, kIOServicePlane, "Location" as CFString, kCFAllocatorDefault, 0) as? String
                proxies[entries.count] = entry
                entries.append(.proxy(external: location == "External"))
            default:
                entries.append(.other)
                IOObjectRelease(entry)
            }
        }
        guard let index = AVServiceMatch.pick(entries, ids: ids), let picked = proxies.removeValue(forKey: index)
        else { return nil }
        return picked
    }
}

/// The I2C calls to one `IOAVService`. A write goes only to the DDC/CI address, and only as a VCP 0x10 get or set.
private final class IOAVTransport: DDCTransport, @unchecked Sendable {
    private static let badArgument = Int32(bitPattern: 0xE00002C2)
    private static let maxReadCount = 256
    private let service: CFTypeRef
    private let functions: AVFunctions

    init(service: CFTypeRef, functions: AVFunctions) {
        self.service = service
        self.functions = functions
    }

    func write(address: UInt32, offset: UInt32, bytes: [UInt8]) -> Int32 {
        guard address == DDCPacket.chipAddress, offset == DDCPacket.dataAddress,
              bytes.count >= 3, bytes[0] == 0x82 || bytes[0] == 0x84, bytes[2] == DDCPacket.brightness
        else { return Self.badArgument }
        var buffer = bytes
        return buffer.withUnsafeMutableBytes { raw in
            functions.write(service, address, offset, raw.baseAddress!, UInt32(raw.count))
        }
    }

    func read(address: UInt32, offset: UInt32, count: Int) -> (result: Int32, bytes: [UInt8]) {
        guard (1...Self.maxReadCount).contains(count) else { return (Self.badArgument, []) }
        var buffer = [UInt8](repeating: 0, count: count)
        let result = buffer.withUnsafeMutableBytes { raw in
            functions.read(service, address, offset, raw.baseAddress!, UInt32(raw.count))
        }
        return (result, buffer)
    }
}
