import AppKit

/// Hosts an overlay's SwiftUI content and turns any click on the panel into an
/// acknowledgement callback. Hit-testing returns this view rather than the
/// content, so a click anywhere on the pill — or anywhere on the dim — counts.
/// The panels are non-activating and never key, so the click answers the line
/// without pulling focus from the app underneath.
final class ClickTargetView: NSView {
    var onMouseDown: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return self }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var acceptsFirstResponder: Bool { false }
}
