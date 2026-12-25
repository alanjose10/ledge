import LedgeCore
import Foundation

/// The I2C calls to one display. 0 is success (`kIOReturnSuccess`). `IOAVConnector` makes the real one, and tests give a fake.
public protocol DDCTransport: Sendable {
    func write(address: UInt32, offset: UInt32, bytes: [UInt8]) -> Int32
    func read(address: UInt32, offset: UInt32, count: Int) -> (result: Int32, bytes: [UInt8])
}

/// Finds the I2C service of the display with `ids`. Nil when no display matches or a private symbol is absent.
public protocol DDCConnecting: Sendable {
    func connect(ids: DisplayIDs) -> (any DDCTransport)?
}

struct BrightnessFailure: FixedCauseError {
    let cause: String
    static let noAnswer = BrightnessFailure(cause: "no answer")
    static let noMute = BrightnessFailure(cause: "no mute")
}

/// Publishes `core.edge-brightness` and sets the brightness of the Edge over DDC/CI.
///
/// All I2C work runs in one serial job chain, so a write never comes between the request and the reply of a read.
/// The actor is reentrant at each sleep; the chain, not the actor, keeps the I2C calls in order.
public actor EdgeBrightnessService: LevelControlling {
    static let readWait: Duration = .milliseconds(40)
    static let retryWait: Duration = .milliseconds(30)
    static let readBackWait: Duration = .milliseconds(70)
    static let readTries = 3

    private let store: StateStore
    private let connector: any DDCConnecting
    private let edge: @Sendable () async -> EdgeDisplay?
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> TimeInterval

    private var transport: (any DDCTransport)?
    /// The Edge at the last connect, also when that connect failed. Nil when no Edge screen was there.
    private var known: EdgeDisplay?
    private var reading: VCPReading?
    private var throttle = LevelThrottle<Int>(gap: LevelGaps.edgeBrightnessGap)
    private var writerQueued = false
    private var tail: Task<Void, Never>?

    public init(
        store: StateStore, connector: any DDCConnecting, edge: @escaping @Sendable () async -> EdgeDisplay?,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.store = store
        self.connector = connector
        self.edge = edge
        self.sleep = sleep
        self.now = now
    }

    public func start() async {
        await enqueue { await $0.connectAndRead() }.value
    }

    public func refresh() async {
        await enqueue { await $0.connectAndRead() }.value
    }

    /// The Edge can lose its brightness setting or its DDC service during a sleep.
    public func didWake() async {
        await enqueue { service in
            service.dropDeadTransport()
            await service.connectAndRead()
        }.value
    }

    /// The screen parameters changed. The service connects again only when the Edge is not the same display, or when
    /// its connection is dead. A change of a different display thus sends no DDC command to the Edge.
    public func displayChanged() async {
        await enqueue { await $0.applyDisplayChange() }.value
    }

    public func perform(_ op: LevelOp) async throws {
        switch op {
        case .toggleMute:
            throw BrightnessFailure.noMute
        case .set(let value, let final):
            guard let reading else { throw BrightnessFailure.noAnswer }
            let level = value.isFinite ? min(1, max(0, value)) : 0
            let raw = min(reading.max, max(0, Int((level * Double(reading.max)).rounded())))
            throttle.offer(raw, final: final)
            if !writerQueued {
                writerQueued = true
                enqueue { await $0.writeWaiting() }
            }
        }
    }

    /// Adds a job at the end of the chain. The job starts when the job before it ends.
    @discardableResult
    private func enqueue(_ job: @escaping @Sendable (isolated EdgeBrightnessService) async -> Void) -> Task<Void, Never> {
        let previous = tail
        let task = Task {
            await previous?.value
            await job(self)
        }
        tail = task
        return task
    }

    private func applyDisplayChange() async {
        let current = await edge()
        switch EdgeDisplayChange.step(known: known, current: current, connected: transport != nil) {
        case .keep:
            return
        case .check:
            dropDeadTransport()
            guard transport == nil else { return }
        case .reconnect:
            transport = nil
        }
        await connectAndRead()
    }

    /// Drops a transport that does not give the EDID of the Edge.
    /// The display ID can stay the same after an unplug and a plug, so the service asks the display itself.
    private func dropDeadTransport() {
        guard let transport else { return }
        if let known {
            let edid = transport.read(address: DDCPacket.edidAddress, offset: 0, count: IOAVConnector.edidHeaderLength)
            if edid.result == 0, EDIDIdentity.headerMatches(edid.bytes, ids: known.ids) { return }
        }
        LedgeLog.brightness.info("The Edge display service does not answer. The service finds the Edge again.")
        self.transport = nil
    }

    private func connectAndRead() async {
        if transport == nil {
            known = await edge()
            guard let known else {
                LedgeLog.brightness.info("No Edge screen is connected.")
                return await fail()
            }
            transport = connector.connect(ids: known.ids)
            guard transport != nil else {
                LedgeLog.brightness.info("The Edge has no DDC service.")
                return await fail()
            }
        }
        await readAndPublish()
    }

    /// Sends the waiting values at the times of the throttle, until no value waits.
    private func writeWaiting() async {
        defer { writerQueued = false }
        while let next = throttle.nextTime() {
            let wait = max(0, next - now())
            if wait > 0 { try? await sleep(.seconds(wait)) }
            guard let item = throttle.take(now: now()) else { continue }
            guard let transport, let packet = DDCPacket.set(vcp: DDCPacket.brightness, value: item.value) else { continue }
            LedgeLog.brightness.debug("Set the Edge brightness to \(item.value, privacy: .public).")
            let result = transport.write(address: DDCPacket.chipAddress, offset: DDCPacket.dataAddress, bytes: packet)
            if result != 0 { Self.logFailure("set", result) }
            if item.final { await readBack(sent: item.value, packet: packet) }
        }
    }

    /// Reads the value after a final set. A different value gets one more set, and never a third.
    private func readBack(sent: Int, packet: [UInt8]) async {
        try? await sleep(Self.readBackWait)
        guard await readAndPublish(), let reading, reading.current != sent else { return }
        // A newer value replaces the old one, so a second set of the old value is of no use.
        guard throttle.nextTime() == nil, let transport else { return }
        LedgeLog.brightness.info("The Edge brightness differs from the set value. The service sets it once more.")
        let result = transport.write(address: DDCPacket.chipAddress, offset: DDCPacket.dataAddress, bytes: packet)
        if result != 0 { Self.logFailure("set", result) }
        try? await sleep(Self.readBackWait)
        await readAndPublish()
    }

    /// Reads VCP 0x10 with up to `readTries` tries. A failure of all tries publishes no-answer and drops the transport.
    @discardableResult
    private func readAndPublish() async -> Bool {
        guard let transport, let request = DDCPacket.get(vcp: DDCPacket.brightness) else {
            await fail()
            return false
        }
        for attempt in 0..<Self.readTries {
            if attempt > 0 { try? await sleep(Self.retryWait) }
            let written = transport.write(address: DDCPacket.chipAddress, offset: DDCPacket.dataAddress, bytes: request)
            guard written == 0 else {
                Self.logFailure("get", written)
                continue
            }
            try? await sleep(Self.readWait)
            let reply = transport.read(
                address: DDCPacket.chipAddress, offset: DDCPacket.dataAddress, count: DDCPacket.replyLength)
            guard reply.result == 0 else {
                Self.logFailure("read", reply.result)
                continue
            }
            guard let value = DDCPacket.parseReply(reply.bytes) else {
                LedgeLog.brightness.info("The Edge sent a reply that is not valid.")
                continue
            }
            reading = value
            LedgeLog.brightness.debug(
                "The Edge brightness is \(value.current, privacy: .public) of \(value.max, privacy: .public).")
            await publish(LevelTopicValue.edgeBrightness(value))
            return true
        }
        LedgeLog.brightness.info("The Edge did not answer a read of the brightness.")
        await fail()
        return false
    }

    private func fail() async {
        transport = nil
        reading = nil
        await publish(LevelTopicValue.noAnswer)
    }

    private func publish(_ value: JSONValue) async {
        do {
            try await store.publish(LevelControl.edgeBrightness.topic, value)
        } catch {
            LedgeLog.brightness.error("Cannot publish the Edge brightness topic.")
        }
    }

    private static func logFailure(_ call: String, _ code: Int32) {
        let text = "0x" + String(UInt32(bitPattern: code), radix: 16, uppercase: true)
        LedgeLog.brightness.info("The DDC \(call, privacy: .public) failed: \(text, privacy: .public)")
    }
}
