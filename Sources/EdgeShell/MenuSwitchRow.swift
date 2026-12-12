import AppKit

/// A menu row with a title on the left and a small switch on the right, as the Tailscale item has.
/// The row sets its state from the owner each time the menu opens, so the owner stays the one source of truth.
@MainActor final class MenuSwitchRow: NSView {
    private let toggle = NSSwitch()
    private let label: NSTextField
    private let onChange: (Bool) -> Void

    // Standard menu metrics: the item title inset, the switch inset and the row height.
    private static let leftInset: CGFloat = 14
    private static let rightInset: CGFloat = 12
    private static let rowHeight: CGFloat = 22

    init(title: String, isOn: Bool, width: CGFloat = 220, onChange: @escaping (Bool) -> Void) {
        label = NSTextField(labelWithString: title)
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.rowHeight))
        autoresizingMask = [.width]

        label.font = NSFont.menuFont(ofSize: 0)
        label.frame = NSRect(x: Self.leftInset, y: 0, width: width - Self.leftInset - 60, height: Self.rowHeight)
        label.autoresizingMask = [.width]
        // Centers the text line in the row.
        label.cell?.usesSingleLineMode = true
        addSubview(label)

        toggle.controlSize = .small
        toggle.sizeToFit()
        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = #selector(switchChanged)
        toggle.frame.origin = NSPoint(
            x: width - Self.rightInset - toggle.frame.width,
            y: (Self.rowHeight - toggle.frame.height) / 2)
        toggle.autoresizingMask = [.minXMargin]
        addSubview(toggle)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func switchChanged() {
        onChange(toggle.state == .on)
    }

    // A click on the title toggles the switch, as a click on the switch does.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !toggle.frame.contains(point) else { return super.mouseDown(with: event) }
        toggle.state = toggle.state == .on ? .off : .on
        switchChanged()
    }
}
