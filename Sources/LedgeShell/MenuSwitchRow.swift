import AppKit
import LedgeWidgets
import SwiftUI

/// A menu row with a title on the left and a small switch on the right, as the Tailscale item has.
/// The row sets its state from the owner each time the menu opens, so the owner stays the one source of truth.
@MainActor final class MenuSwitchRow: NSView {
    private let toggle: PillSwitch
    private let label: NSTextField
    private let onChange: (Bool) -> Void

    // Menu titles start after the state column of the check marks. The system gives no API for this x, so
    // the value is the title x of the other items, measured on macOS 15: 14 pt inset plus a 13 pt column.
    private static let titleInset: CGFloat = 27
    // The right edge of the submenu arrows and of the key equivalents.
    private static let rightInset: CGFloat = 14
    private static let rowHeight: CGFloat = 22

    init(title: String, isOn: Bool, width: CGFloat = 220, onChange: @escaping (Bool) -> Void) {
        label = NSTextField(labelWithString: title)
        toggle = PillSwitch(isOn: isOn)
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.rowHeight))
        autoresizingMask = [.width]

        label.font = NSFont.menuFont(ofSize: 0)
        label.frame = NSRect(x: Self.titleInset, y: 0, width: width - Self.titleInset - 60, height: Self.rowHeight)
        label.autoresizingMask = [.width]
        label.cell?.usesSingleLineMode = true
        addSubview(label)

        toggle.frame.origin = NSPoint(
            x: width - Self.rightInset - toggle.frame.width,
            y: (Self.rowHeight - toggle.frame.height) / 2)
        toggle.autoresizingMask = [.minXMargin]
        addSubview(toggle)

        // One element for the row, so VoiceOver reads the title with the state and can press it.
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        label.setAccessibilityElement(false)
        toggle.setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    // Every point of the row is the row, so a click on the title or the switch has one target.
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    // The toggle runs on mouse up only, so one click gives one toggle, also after a drag from the status item.
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        flip()
    }

    override func accessibilityValue() -> Any? { toggle.isOn ? "on" : "off" }

    override func accessibilityPerformPress() -> Bool {
        flip()
        return true
    }

    private func flip() {
        toggle.isOn.toggle()
        onChange(toggle.isOn)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A switch that draws itself. An `NSSwitch` in a menu view draws the inactive look until the first click,
/// so it shows grey when the menu opens, also when it is on.
@MainActor private final class PillSwitch: NSView {
    var isOn: Bool { didSet { needsDisplay = true } }

    init(isOn: Bool) {
        self.isOn = isOn
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 19))
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        (isOn ? NSColor(WidgetTheme.highlight) : NSColor.tertiaryLabelColor).setFill()
        track.fill()
        let inset: CGFloat = 2
        let diameter = bounds.height - 2 * inset
        let x = isOn ? bounds.width - inset - diameter : inset
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: inset, width: diameter, height: diameter)).fill()
    }
}
