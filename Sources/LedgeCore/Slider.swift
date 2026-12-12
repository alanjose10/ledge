import CoreGraphics
import Foundation

public struct SliderConfig: Decodable, Sendable, Equatable {
    public static let maxLabelLength = 40

    public var control: LevelControl
    public var label: String
    public var muteTap: Bool

    public init(control: LevelControl, label: String? = nil, muteTap: Bool? = nil) {
        self.control = control
        self.label = label.map { BoundedText.cut($0, max: Self.maxLabelLength) } ?? control.defaultLabel
        self.muteTap = muteTap ?? (control == .volume)
    }

    private enum CodingKeys: String, CodingKey { case control, label, muteTap }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let control = try c.decode(LevelControl.self, forKey: .control)
        let muteTap = try c.decodeIfPresent(Bool.self, forKey: .muteTap)
        // Only the volume has a mute. The Edge brightness has no off state to toggle.
        if control == .edgeBrightness, muteTap == true {
            throw DecodingError.dataCorruptedError(
                forKey: .muteTap, in: c, debugDescription: "muteTap needs the volume control")
        }
        self.init(control: control, label: try c.decodeIfPresent(String.self, forKey: .label), muteTap: muteTap)
    }
}

public enum SliderAxis: Sendable, Equatable {
    case horizontal, vertical
}

public enum SliderMath {
    /// A tile taller than wide is vertical. Any other tile is horizontal.
    public static func axis(for size: CGSize) -> SliderAxis {
        size.height > size.width ? .vertical : .horizontal
    }

    /// The movement along the axis, positive in the direction that raises the value. The origin is top left, so up
    /// is a smaller y.
    public static func along(_ from: CGPoint, _ to: CGPoint, axis: SliderAxis) -> CGFloat {
        switch axis {
        case .horizontal: to.x - from.x
        case .vertical: from.y - to.y
        }
    }


    /// The level after a drag of `dx` points from `start`. The dead zone comes off the distance, so the value does
    /// not jump when the drag leaves it.
    public static func level(start: Double, dx: CGFloat, trackLength: CGFloat, deadZone: CGFloat) -> Double {
        guard trackLength.isFinite, trackLength > 0, dx.isFinite else { return start }
        let moved = max(0, abs(dx) - deadZone) / trackLength
        let sign: Double = dx < 0 ? -1 : 1
        return min(1, max(0, start + sign * Double(moved)))
    }

    public static func isTap(from: CGPoint, to: CGPoint, deadZone: CGFloat) -> Bool {
        hypot(to.x - from.x, to.y - from.y) <= deadZone
    }
}

extension PlacedWidget {
    /// The config of a slider with no placed problem, or nil.
    fileprivate var sliderConfig: SliderConfig? {
        guard spec.type == "core.slider", problem == nil else { return nil }
        return try? spec.config.decode(SliderConfig.self)
    }
}

public enum DragTargets {
    /// `point` has a top-left origin in the panel content.
    public static func contains(_ point: CGPoint, layout: ValidatedLayout?, pageIndex: Int, metrics: GridMetrics) -> Bool {
        guard let layout, layout.pages.indices.contains(pageIndex) else { return false }
        return layout.pages[pageIndex].widgets.contains {
            $0.sliderConfig != nil && metrics.rect(for: $0.spec.frame).contains(point)
        }
    }
}

public enum LevelServices {
    public static func wanted(_ layout: ValidatedLayout?) -> Set<LevelControl> {
        guard let layout else { return [] }
        return layout.pages.reduce(into: Set<LevelControl>()) { result, page in
            for widget in page.widgets where widget.problem == nil {
                if let config = widget.sliderConfig {
                    result.insert(config.control)
                } else if widget.spec.type == "core.button" {
                    for key in ["action", "holdAction"] {
                        if let action = try? widget.spec.config[key]?.decode(Action.self) {
                            collect(action, into: &result)
                        }
                    }
                }
            }
        }
    }

    public static func sliders(onPage index: Int, of layout: ValidatedLayout?) -> Set<LevelControl> {
        guard let layout, layout.pages.indices.contains(index) else { return [] }
        return Set(layout.pages[index].widgets.compactMap { $0.sliderConfig?.control })
    }

    private static func collect(_ action: Action, into result: inout Set<LevelControl>) {
        switch action {
        case .level(let control, _): result.insert(control)
        case .multi(let actions, _): for inner in actions { collect(inner, into: &result) }
        default: break
        }
    }
}
