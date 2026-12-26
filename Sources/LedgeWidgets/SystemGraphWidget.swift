import Darwin
import LedgeCore
import SwiftUI

/// The CPU load and the memory in use of this Mac, as two moving lines (`guides/widgets.md`, "System graph").
public enum SystemGraphWidget: BuiltInWidget {
    public static let type = "core.system-graph"
    public static let displayName = "System graph"
    public static let sizeRule = SizeRule.atLeast(GridSize(columns: 4, rows: 2))
    /// The history lives in the view, so the view stays while another page shows.
    public static let keepsLoaded = true

    /// No fields. Unknown fields are ignored.
    public struct Config: Decodable, Sendable {
        public init() {}
        public init(from decoder: any Decoder) throws {}
    }

    /// Both values are in `0...1`.
    public struct Sample: Equatable, Sendable {
        public var cpu: Double
        public var memory: Double
    }

    public struct CPUTicks: Equatable, Sendable {
        public var busy: UInt64
        public var total: UInt64
    }

    /// One sample in a second, and one minute on the tile.
    static let interval: Duration = .seconds(1)
    static let capacity = 60

    /// The busy part of the time between two readings. A counter that did not move, or went back, gives nil.
    static func cpuFraction(previous: CPUTicks, current: CPUTicks) -> Double? {
        guard current.total > previous.total, current.busy >= previous.busy else { return nil }
        let fraction = Double(current.busy - previous.busy) / Double(current.total - previous.total)
        return min(max(fraction, 0), 1)
    }

    /// Adds a sample and drops the oldest ones above the capacity.
    static func appended(_ history: [Sample], _ sample: Sample, capacity: Int = capacity) -> [Sample] {
        Array((history + [sample]).suffix(max(capacity, 1)))
    }

    /// The points of one line. The newest sample is at the right edge, also while the history is short.
    static func points(_ values: [Double], capacity: Int = capacity, in size: CGSize) -> [CGPoint] {
        guard capacity > 1 else { return [] }
        let step = size.width / CGFloat(capacity - 1)
        let offset = capacity - values.count
        return values.enumerated().map { index, value in
            CGPoint(x: CGFloat(offset + index) * step, y: size.height * (1 - min(max(value, 0), 1)))
        }
    }

    static func percentText(_ value: Double?) -> String {
        value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"
    }

    @MainActor public static func body(config: Config, context: WidgetContext) -> some View {
        SystemGraphTile(unit: context.metrics.unit, sampler: HostSampler.shared)
    }
}

/// Reads the load of this Mac. A reading that fails gives nil.
@MainActor protocol SystemSampling: AnyObject {
    func sample() -> SystemGraphWidget.Sample?
}

/// Reads the counters of the kernel. It starts no process and needs no permission.
@MainActor final class HostSampler: SystemSampling {
    static let shared = HostSampler()

    private var previous: SystemGraphWidget.CPUTicks?
    private var last: (sample: SystemGraphWidget.Sample, at: ContinuousClock.Instant)?

    /// Two tiles share this object, so a second call in a short time gets the same sample again.
    /// Without this, the second call would measure the CPU over almost no time.
    func sample() -> SystemGraphWidget.Sample? {
        let now = ContinuousClock.now
        if let last, now - last.at < .milliseconds(500) { return last.sample }
        guard let sample = read() else { return nil }
        last = (sample, now)
        return sample
    }

    private func read() -> SystemGraphWidget.Sample? {
        guard let ticks = Self.cpuTicks(), let memory = Self.memoryFraction() else { return nil }
        // The first reading has no earlier reading to compare with, so it gives no sample.
        guard let previous else {
            self.previous = ticks
            return nil
        }
        // With no time between two readings there is no CPU value yet. The earlier reading stays.
        guard let cpu = SystemGraphWidget.cpuFraction(previous: previous, current: ticks) else { return nil }
        self.previous = ticks
        return SystemGraphWidget.Sample(cpu: cpu, memory: memory)
    }

    private static func cpuTicks() -> SystemGraphWidget.CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // The order of the ticks is user, system, idle, nice.
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = UInt64(user) + UInt64(system) + UInt64(nice)
        return SystemGraphWidget.CPUTicks(busy: busy, total: busy + UInt64(idle))
    }

    /// App memory, wired memory and compressed memory, as a part of the physical memory.
    private static func memoryFraction() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let pageSize = sysconf(_SC_PAGESIZE)
        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS, pageSize > 0, total > 0 else { return nil }
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
        let pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return min(Double(pages) * Double(pageSize) / Double(total), 1)
    }
}

private struct SystemGraphTile: View {
    let unit: CGFloat
    let sampler: any SystemSampling

    @State private var history: [SystemGraphWidget.Sample] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * unit) {
            HStack(spacing: 12 * unit) {
                legend("CPU", history.last?.cpu, WidgetTheme.highlight)
                Spacer(minLength: 0)
                legend("MEM", history.last?.memory, WidgetTheme.green)
            }
            GeometryReader { proxy in
                ZStack {
                    ForEach(0..<5, id: \.self) { index in
                        let y = proxy.size.height * CGFloat(index) / 4
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                        }
                        .stroke(WidgetTheme.separator.opacity(0.7), style: StrokeStyle(
                            lineWidth: unit, dash: index == 4 ? [] : [4 * unit, 6 * unit]))
                    }
                    line(history.map(\.memory), WidgetTheme.green, proxy.size)
                    line(history.map(\.cpu), WidgetTheme.highlight, proxy.size)
                }
                if proxy.size.height > 110 * unit {
                    HStack {
                        Text("1 min ago")
                        Spacer()
                        Text("Now")
                    }
                    .font(.system(size: 15 * unit, weight: .medium))
                    .foregroundStyle(WidgetTheme.secondary)
                    .offset(y: proxy.size.height + 6 * unit)
                }
            }
            .padding(.bottom, 24 * unit)
        }
        .padding(WidgetTheme.padding * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(unit: unit)
        .task {
            while !Task.isCancelled {
                if let sample = sampler.sample() {
                    history = SystemGraphWidget.appended(history, sample)
                }
                try? await Task.sleep(for: SystemGraphWidget.interval)
            }
        }
    }

    private func legend(_ name: String, _ value: Double?, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8 * unit) {
            Text(verbatim: name)
                .font(.system(size: 17 * unit, weight: .semibold))
                .tracking(1.2 * unit)
                .foregroundStyle(WidgetTheme.secondary)
            Text(verbatim: SystemGraphWidget.percentText(value))
                .font(.system(size: 32 * unit, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder private func line(_ values: [Double], _ color: Color, _ size: CGSize) -> some View {
        let points = SystemGraphWidget.points(values, in: size)
        if let last = points.last {
            Circle()
                .fill(color)
                .overlay(Circle().stroke(WidgetTheme.tileColor, lineWidth: 2 * unit))
                .frame(width: 11 * unit, height: 11 * unit)
                .position(last)
                .zIndex(1)
        }
        if points.count > 1, let first = points.first, let last = points.last {
            let stroke = Path { path in
                path.move(to: first)
                points.dropFirst().forEach { path.addLine(to: $0) }
            }
            let area = Path { path in
                path.addPath(stroke)
                path.addLine(to: CGPoint(x: last.x, y: size.height))
                path.addLine(to: CGPoint(x: first.x, y: size.height))
                path.closeSubpath()
            }
            area.fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0)], startPoint: .top, endPoint: .bottom))
            stroke.stroke(color, style: StrokeStyle(lineWidth: 3 * unit, lineCap: .round, lineJoin: .round))
        }
    }
}
