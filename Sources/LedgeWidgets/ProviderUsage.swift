import LedgeCore
import SwiftUI

extension UsageWidget {
    struct ModelUsage {
        let name: String
        let tokens: Double
        let cost: Double?
    }

    struct Provider {
        let name: String
        let windows: [Window]
        let models: [ModelUsage]
        let stale: Bool
    }

    static func providers(_ value: JSONValue, now: Date) -> [Provider]? {
        guard case .object(let inputs)? = value["providers"] else { return nil }
        return ["Claude", "Codex"].map { name in
            let input = inputs[name.lowercased()]
            let limits = content(from: input)?.windows.filter { window in
                (window.resetsAt ?? .distantFuture) > now
            } ?? []
            var models: [ModelUsage] = []
            if case .array(let rows)? = input?["models"] {
                for row in rows.prefix(12) {
                    guard let label = row["name"]?.stringValue, !label.isEmpty,
                        let tokens = row["tokens"]?.numberValue, (0...1e15).contains(tokens) else { continue }
                    let cost = row["cost"]?.numberValue.flatMap { (0...1e9).contains($0) ? $0 : nil }
                    models.append(ModelUsage(name: BoundedText.cut(label, max: maxLabel), tokens: tokens, cost: cost))
                    if models.count == 3 { break }
                }
            }
            return Provider(name: name, windows: limits, models: models, stale: input?["stale"] == .bool(true))
        }
    }

    static func forecast(_ window: Window, now: Date) -> String {
        let rate = pace(window, now: now)
        if rate == .onTrack, let elapsed = elapsedFraction(window, now: now) {
            return "\(Int((100 - window.used / elapsed).rounded()))% spare at reset"
        }
        if case .over(let end) = rate {
            return "Limit in \(durationText(end.timeIntervalSince(now)))"
        }
        return paceText(rate, now: now) ?? "—"
    }
}

struct ProviderUsageView: View {
    let entry: StateEntry
    let now: Date
    let unit: CGFloat

    private var age: TimeInterval { max(0, now.timeIntervalSince(entry.updatedAt)) }

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 912, proxy.size.height / 512)
            let portrait = min(proxy.size.width / 432, proxy.size.height / 672)
            let data = UsageWidget.providers(entry.value, now: now)
            if let providers = data, portrait > scale, portrait >= 0.8 * unit {
                VStack(spacing: 10) {
                    HStack {
                        TileCaption(text: "AI usage", unit: 1)
                        Spacer()
                        Text("Tick = time elapsed")
                        Text("·")
                        Text("Checked \(UsageWidget.durationText(age)) ago")
                    }
                    ForEach(providers, id: \.name) { provider in
                        rule
                        column(provider, compact: true)
                        modelList(provider)
                    }
                    rule
                    HStack {
                        Text(BoundedText.cut(entry.value["historyLabel"]?.stringValue ?? "Model usage", max: 36))
                        Spacer()
                        Text("Tokens  ·  Estimated API cost")
                    }
                }
                .font(.system(size: 16, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(WidgetTheme.secondary)
                .frame(width: 432, height: 672)
                .scaleEffect(portrait, anchor: .topLeading)
                .frame(width: 432 * portrait, height: 672 * portrait, alignment: .topLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let providers = data, scale >= 0.59 * unit {
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        TileCaption(text: "AI usage", unit: 1)
                        Spacer()
                        Rectangle().fill(WidgetTheme.primary).frame(width: 2, height: 16)
                        Text("Tick = time elapsed")
                        Text("·")
                        Text("Checked \(UsageWidget.durationText(age)) ago")
                    }
                    rule
                    HStack(spacing: 23) {
                        column(providers[0])
                        Rectangle().fill(WidgetTheme.separator).frame(width: 1)
                        column(providers[1])
                    }
                    rule
                    HStack {
                        TileCaption(text: BoundedText.cut(entry.value["historyLabel"]?.stringValue ?? "Model usage", max: 36), unit: 1)
                        Spacer()
                        Text("Tokens  ·  Estimated API cost")
                    }
                    HStack(spacing: 47) {
                        ForEach(providers, id: \.name) { provider in
                            modelList(provider)
                        }
                    }
                }
                .font(.system(size: 17, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(WidgetTheme.secondary)
                .frame(width: 912, height: 512)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: 912 * scale, height: 512 * scale, alignment: .topLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PlaceholderText(text: "Use a 6×9 or 8×5 tile", unit: unit)
            }
        }
    }

    private var rule: some View { Rectangle().fill(WidgetTheme.separator).frame(height: 1) }

    private func column(_ provider: UsageWidget.Provider, compact: Bool = false) -> some View {
        let stale = provider.stale || age >= 900
        let rates = provider.windows.map { UsageWidget.pace($0, now: now) }
        let over = rates.contains { if case .over = $0 { return true }; return false }
        let status: String
        if stale { status = "Stale" }
        else if rates.contains(.atLimit) { status = "At limit" }
        else if over { status = "Slow down" }
        else if rates.contains(.onTrack) { status = "On track" }
        else if provider.windows.contains(where: { UsageWidget.elapsedFraction($0, now: now) != nil }) {
            status = "Too early"
        } else { status = "No pace data" }
        let accent = provider.name == "Claude" ? WidgetTheme.brightnessAccent : WidgetTheme.highlight
        let color = stale || rates.allSatisfy({ $0 == .unknown }) ? WidgetTheme.secondary
            : rates.contains(.atLimit) ? WidgetTheme.red : over ? WidgetTheme.orange : WidgetTheme.highlight
        return VStack(spacing: compact ? 7 : 12) {
            HStack {
                Image(systemName: provider.name == "Claude" ? "asterisk" : "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(accent)
                Text(provider.name).foregroundStyle(WidgetTheme.primary)
                Spacer()
                Text(status)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(color.opacity(0.12), in: Capsule())
            }
            .font(.system(size: 27, weight: .semibold))
            ForEach(["5-hour", "Weekly", provider.name == "Claude" ? "Fable" : "Astra"], id: \.self) { label in
                let window = provider.windows.first { $0.label == label }
                if compact {
                    HStack {
                        Text(label)
                            .foregroundStyle(WidgetTheme.primary)
                            .frame(width: 66, alignment: .leading)
                        if let window {
                            VStack(spacing: 6) {
                                HStack {
                                    Text(UsageWidget.resetText(window, now: now) ?? "Reset unknown")
                                    Spacer()
                                    if !stale { Text(UsageWidget.forecast(window, now: now)) }
                                }
                                bar(window, color: stale ? WidgetTheme.secondary : limitColor(window))
                            }
                            Text(window.used.formatted(.number.precision(.fractionLength(0...1))) + "%")
                                .font(.system(size: 21, weight: .semibold).monospacedDigit())
                                .foregroundStyle(WidgetTheme.primary)
                                .frame(width: 74, alignment: .trailing)
                        } else {
                            Text("Not reported")
                            Spacer()
                            Text("—")
                        }
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    limit(label, window: window, stale: stale)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func bar(_ window: UsageWidget.Window?, color: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(WidgetTheme.fill)
            if let window {
                Capsule().fill(color)
                    .frame(width: proxy.size.width * window.used / 100)
                if let elapsed = UsageWidget.elapsedFraction(window, now: now) {
                    Capsule().fill(WidgetTheme.primary).frame(width: 3, height: 17)
                        .position(x: proxy.size.width * elapsed, y: 4)
                }
            }
        }
        .frame(height: 8)
    }

    private func limitColor(_ window: UsageWidget.Window?) -> Color {
        let pace = window.map { UsageWidget.pace($0, now: now) } ?? .unknown
        return switch pace {
        case .atLimit: WidgetTheme.red
        case .over: WidgetTheme.orange
        case .onTrack: WidgetTheme.highlight
        case .unknown: WidgetTheme.secondary
        }
    }

    private func limit(_ label: String, window: UsageWidget.Window?, stale: Bool) -> some View {
        let color = limitColor(window)
        return VStack(spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(label) limit").font(.system(size: 19, weight: .medium))
                Spacer()
                Text(window.map { $0.used.formatted(.number.precision(.fractionLength(0...1))) + "%" } ?? "—")
                    .font(.system(size: 27, weight: .semibold).monospacedDigit())
                if window != nil { Text("used") }
            }
            .foregroundStyle(WidgetTheme.primary)
            bar(window, color: stale ? WidgetTheme.secondary : color)
            HStack {
                Text(window.flatMap { UsageWidget.resetText($0, now: now) } ?? (window == nil ? "Not reported" : "Reset unknown"))
                Spacer()
                if let window, !stale { Text(UsageWidget.forecast(window, now: now)).foregroundStyle(color) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func modelList(_ provider: UsageWidget.Provider) -> some View {
        VStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                HStack(spacing: 12) {
                    if index < provider.models.count {
                        let model = provider.models[index]
                        Circle().fill(index == 0 ? (provider.name == "Claude" ? WidgetTheme.brightnessAccent : WidgetTheme.highlight) : WidgetTheme.gray)
                            .frame(width: 7, height: 7)
                        Text(model.name).foregroundStyle(WidgetTheme.primary)
                        Spacer()
                        Text(model.tokens.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))))
                        Text(model.cost.map { String(format: "$%.2f", $0) } ?? "—")
                            .foregroundStyle(WidgetTheme.primary).frame(width: 92, alignment: .trailing)
                    } else {
                        Text(index == 0 ? "No model data" : " ")
                        Spacer()
                    }
                }
                .frame(height: 23)
            }
        }
        .font(.system(size: 19, weight: .medium).monospacedDigit())
        .frame(maxWidth: .infinity)
    }
}
