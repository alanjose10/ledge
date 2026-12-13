import Testing
@testable import LedgeCore

@Suite struct DDCTests {
    // Builds a reply of 11 bytes with the correct checksum, from the first 10 bytes.
    private func reply(_ head: [UInt8]) -> [UInt8] {
        head + [head.reduce(0x50, ^)]
    }

    private let good: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x5F]
    private let uuid = "0E5800ED-0000-0000-0000-000000000000"

    // Checks the three set packets against the bytes of the spike.
    @Test func setPackets() {
        #expect(DDCPacket.set(vcp: 0x10, value: 0) == [0x84, 0x03, 0x10, 0x00, 0x00, 0xA8])
        #expect(DDCPacket.set(vcp: 0x10, value: 95) == [0x84, 0x03, 0x10, 0x00, 0x5F, 0xF7])
        #expect(DDCPacket.set(vcp: 0x10, value: 100) == [0x84, 0x03, 0x10, 0x00, 0x64, 0xCC])
    }

    // Checks the get packet against the bytes of the spike.
    @Test func getPacket() {
        #expect(DDCPacket.get(vcp: 0x10) == [0x82, 0x01, 0x10, 0xAC])
    }

    // Checks that any code other than 0x10, and a value out of range, builds no packet.
    @Test func onlyBrightnessCode() {
        #expect(DDCPacket.set(vcp: 0x12, value: 50) == nil)
        #expect(DDCPacket.set(vcp: 0xD6, value: 1) == nil)
        #expect(DDCPacket.get(vcp: 0x12) == nil)
        #expect(DDCPacket.set(vcp: 0x10, value: -1) == nil)
        #expect(DDCPacket.set(vcp: 0x10, value: 0x10000) == nil)
    }

    // Checks that the reply of the spike gives 95 of 100.
    @Test func parsesReply() {
        let bytes: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x5F, 0x9F]
        #expect(reply(good) == bytes)
        #expect(DDCPacket.parseReply(bytes) == VCPReading(current: 95, max: 100))
    }

    // Checks that each malformed or untrusted reply gives nil.
    @Test func refusesBadReplies() {
        var badSum = reply(good)
        badSum[10] = 0x9E
        #expect(DDCPacket.parseReply(badSum) == nil)
        var otherCode = good
        otherCode[4] = 0x12
        #expect(DDCPacket.parseReply(reply(otherCode)) == nil)
        var otherOpcode = good
        otherOpcode[2] = 0x03
        #expect(DDCPacket.parseReply(reply(otherOpcode)) == nil)
        #expect(DDCPacket.parseReply(Array(reply(good).dropLast())) == nil)
        var failed = good
        failed[3] = 0x01
        #expect(DDCPacket.parseReply(reply(failed)) == nil)
        var zeroMax = good
        zeroMax[6] = 0
        zeroMax[7] = 0
        #expect(DDCPacket.parseReply(reply(zeroMax)) == nil)
        var over = good
        over[9] = 101
        #expect(DDCPacket.parseReply(reply(over)) == nil)
        #expect(DDCPacket.parseReply([0x6E, 0x80, 0xBE]) == nil)
        #expect(DDCPacket.parseReply([0x6E, 0x80, 0xBE] + [UInt8](repeating: 0, count: 8)) == nil)
        #expect(DDCPacket.parseReply([]) == nil)
    }

    // Checks that a reply with the largest values does not overflow.
    @Test func parsesLargeValues() {
        var big = good
        big[6] = 0xFF
        big[7] = 0xFF
        big[8] = 0xFF
        big[9] = 0xFF
        #expect(DDCPacket.parseReply(reply(big)) == VCPReading(current: 0xFFFF, max: 0xFFFF))
    }

    // Checks that the UUID of the Edge, in both cases, gives the Edge IDs.
    @Test func uuidIDs() {
        #expect(EDIDIdentity.ids(fromUUID: uuid) == EDIDIdentity.edge)
        #expect(EDIDIdentity.ids(fromUUID: uuid.lowercased()) == EDIDIdentity.edge)
    }

    // Checks that a UUID with a wrong length, form or digit gives nil.
    @Test func badUUID() {
        #expect(EDIDIdentity.ids(fromUUID: "") == nil)
        #expect(EDIDIdentity.ids(fromUUID: "0E58") == nil)
        #expect(EDIDIdentity.ids(fromUUID: "0E5800ED000000000000000000000000") == nil)
        #expect(EDIDIdentity.ids(fromUUID: "0E5800EG-0000-0000-0000-000000000000") == nil)
        #expect(EDIDIdentity.ids(fromUUID: uuid + "0") == nil)
        #expect(EDIDIdentity.ids(fromUUID: "0E5800ED_0000-0000-0000-000000000000") == nil)
    }

    // Checks the EDID header match, and the four ways that it fails.
    @Test func edidHeader() {
        let header: [UInt8] = [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x0E, 0x58, 0x00, 0xED]
        #expect(EDIDIdentity.headerMatches(header, ids: EDIDIdentity.edge))
        #expect(EDIDIdentity.headerMatches(header + [0x01, 0x02], ids: EDIDIdentity.edge))
        var wrong = header
        wrong[3] = 0xFE
        #expect(!EDIDIdentity.headerMatches(wrong, ids: EDIDIdentity.edge))
        var swapped = header
        swapped[10] = 0xED
        swapped[11] = 0x00
        #expect(!EDIDIdentity.headerMatches(swapped, ids: EDIDIdentity.edge))
        #expect(!EDIDIdentity.headerMatches(Array(header.dropLast()), ids: EDIDIdentity.edge))
        var vendor = header
        vendor[8] = 0x4C
        vendor[9] = 0x2D
        #expect(!EDIDIdentity.headerMatches(vendor, ids: EDIDIdentity.edge))
    }

    // Checks that the registry walk picks the external proxy that follows the Edge framebuffer.
    @Test func registryPick() {
        let odyssey = AVServiceMatch.Entry.framebuffer(edidUUID: "4C2D0000-0000-0000-0000-000000000000")
        let edge = AVServiceMatch.Entry.framebuffer(edidUUID: uuid)
        let external = AVServiceMatch.Entry.proxy(external: true)
        let internalProxy = AVServiceMatch.Entry.proxy(external: false)
        let ids = EDIDIdentity.edge
        #expect(AVServiceMatch.pick([odyssey, external, edge, external], ids: ids) == 3)
        #expect(AVServiceMatch.pick([edge, internalProxy], ids: ids) == nil)
        #expect(AVServiceMatch.pick([external], ids: ids) == nil)
        #expect(AVServiceMatch.pick([edge, .other, external], ids: ids) == 2)
        #expect(AVServiceMatch.pick([edge, internalProxy, external], ids: ids) == nil)
        #expect(AVServiceMatch.pick([.framebuffer(edidUUID: "bad"), external], ids: ids) == nil)
        #expect(AVServiceMatch.pick([.framebuffer(edidUUID: nil), external], ids: ids) == nil)
        #expect(AVServiceMatch.pick([], ids: ids) == nil)
    }
}
