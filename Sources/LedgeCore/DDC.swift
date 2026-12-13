/// A VCP reading from a monitor: the current value and the largest value.
public struct VCPReading: Sendable, Equatable {
    public var current: Int
    public var max: Int

    public init(current: Int, max: Int) {
        self.current = current
        self.max = max
    }
}

/// DDC/CI packets for VCP code 0x10 (brightness). No other code can be built.
public enum DDCPacket {
    public static let chipAddress: UInt32 = 0x37
    public static let dataAddress: UInt32 = 0x51
    public static let edidAddress: UInt32 = 0x50
    public static let brightness: UInt8 = 0x10
    public static let replyLength = 11

    // The host address 0x6E and the data address 0x51 start every request checksum.
    private static func packet(_ payload: [UInt8]) -> [UInt8] {
        let head = [UInt8(0x80 | payload.count)] + payload
        return head + [head.reduce(0x6E ^ 0x51, ^)]
    }

    public static func set(vcp: UInt8, value: Int) -> [UInt8]? {
        guard vcp == brightness, (0...0xFFFF).contains(value) else { return nil }
        return packet([0x03, vcp, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    public static func get(vcp: UInt8) -> [UInt8]? {
        guard vcp == brightness else { return nil }
        return packet([0x01, vcp])
    }

    /// Reads the reply of a get request. The reply comes from the monitor: each field is checked.
    public static func parseReply(_ bytes: [UInt8]) -> VCPReading? {
        guard bytes.count == replyLength,
              bytes[1] == 0x88, bytes[2] == 0x02, bytes[3] == 0, bytes[4] == brightness,
              bytes[0..<10].reduce(0x50, ^) == bytes[10]
        else { return nil }
        let max = Int(bytes[6]) << 8 | Int(bytes[7])
        let current = Int(bytes[8]) << 8 | Int(bytes[9])
        guard max > 0, current <= max else { return nil }
        return VCPReading(current: current, max: max)
    }
}

/// The vendor and product IDs of a display.
public struct DisplayIDs: Sendable, Hashable {
    public var vendor: UInt32
    public var product: UInt32

    public init(vendor: UInt32, product: UInt32) {
        self.vendor = vendor
        self.product = product
    }
}

public enum EDIDIdentity {
    public static let edge = DisplayIDs(vendor: 0x0E58, product: 0xED00)

    /// Reads the IDs from an `EDID UUID` text: `VVVVPPPP-xxxx-xxxx-xxxx-xxxxxxxxxxxx`.
    /// The two bytes of the product ID are swapped in the text.
    public static func ids(fromUUID text: String) -> DisplayIDs? {
        let chars = Array(text.utf8)
        guard chars.count == 36 else { return nil }
        var digits: [UInt32] = []
        for (index, char) in chars.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard char == UInt8(ascii: "-") else { return nil }
                continue
            }
            guard let digit = hexValue(char) else { return nil }
            digits.append(digit)
        }
        func number(_ range: Range<Int>) -> UInt32 { digits[range].reduce(0) { $0 << 4 | $1 } }
        let vendor = number(0..<4)
        let swapped = number(4..<8)
        return DisplayIDs(vendor: vendor, product: (swapped & 0xFF) << 8 | swapped >> 8)
    }

    /// Checks the start of an EDID block: the fixed header, the vendor (big-endian) and the product (little-endian).
    public static func headerMatches(_ bytes: [UInt8], ids: DisplayIDs) -> Bool {
        guard bytes.count >= 12, Array(bytes[0..<8]) == [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]
        else { return false }
        let vendor = UInt32(bytes[8]) << 8 | UInt32(bytes[9])
        let product = UInt32(bytes[11]) << 8 | UInt32(bytes[10])
        return vendor == ids.vendor && product == ids.product
    }

    private static func hexValue(_ char: UInt8) -> UInt32? {
        switch char {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): UInt32(char - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"): UInt32(char - UInt8(ascii: "a")) + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): UInt32(char - UInt8(ascii: "A")) + 10
        default: nil
        }
    }
}

/// Picks the display service of a registry walk, in walk order.
public enum AVServiceMatch {
    public enum Entry: Sendable, Equatable {
        case framebuffer(edidUUID: String?)
        case proxy(external: Bool)
        case other
    }

    /// A framebuffer saves its UUID. The next proxy takes the saved UUID and clears it.
    /// The result is the index of the first external proxy whose UUID gives `ids`.
    public static func pick(_ entries: [Entry], ids: DisplayIDs) -> Int? {
        var saved: String?
        for (index, entry) in entries.enumerated() {
            switch entry {
            case .framebuffer(let uuid):
                saved = uuid
            case .proxy(let external):
                let taken = saved
                saved = nil
                if external, let taken, EDIDIdentity.ids(fromUUID: taken) == ids { return index }
            case .other:
                break
            }
        }
        return nil
    }
}
