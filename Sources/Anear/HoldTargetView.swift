import AnearCore
import AppKit
import SwiftUI

/// The live state of an acknowledgement hold, shared between the AppKit view
/// that owns the press and the SwiftUI content that draws it. The press is the
/// only writer; the views read.
final class HoldModel: ObservableObject {
    /// 0…1 through the hold. Continuous while pressing.
    @Published var progress: Double = 0
    /// Bumped by a press on the dim's wash to ask the card for attention.
    @Published var nudgeCount = 0

    /// A cancelled press springs back instead of snapping: the line should feel
    /// like it let go, not like it was never held.
    func cancelProgress() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
            progress = 0
        }
    }

    func reset() {
        progress = 0
    }

    func nudge() {
        nudgeCount += 1
    }
}

/// An NSView that turns a press into a timed hold. It owns the mouse while the
/// button is down, so a release outside the view — or a drag off the target —
/// is still seen. The ~60 Hz timer exists only while a press is in flight, and
/// completing is the timer's job: a press that reaches the deadline is an
/// acknowledgement even before the button comes up.
final class HoldTargetView: NSView {
    /// The surface-specific hold, set before every presentation.
    var requiredSeconds: TimeInterval = HoldGesture.minimumSeconds
    /// Continuous 0…1 while pressing.
    var onProgress: ((Double) -> Void)?
    var onComplete: (() -> Void)?
    /// The press ended early. The owner resets the drawn progress, usually with
    /// a spring, so the cancel is visible.
    var onCancel: (() -> Void)?

    private var gesture: HoldGesture?
    private var timer: Timer?

    override var acceptsFirstResponder: Bool { false }

    /// True while a press is in flight. The delivery loop asks before a
    /// deadline fires: acknowledging must never be cut off by the clock.
    var isPressing: Bool {
        gesture != nil
    }

    /// The panel never becomes key, so every press arrives as a first-mouse
    /// event; without this the view would never see it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The press belongs to this view, not to the SwiftUI content inside it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return self }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        begin()
    }

    override func mouseDragged(with event: NSEvent) {
        guard gesture != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        // A few points of slack for a shaky hand; leaving the target means
        // leaving, and a press that comes back does not resume.
        guard bounds.insetBy(dx: -4, dy: -4).contains(point) else {
            end()
            return
        }
        tick()
    }

    override func mouseUp(with event: NSEvent) {
        // A release before the deadline is a cancel; the timer owns completion.
        guard gesture != nil else { return }
        end()
    }

    deinit {
        timer?.invalidate()
    }

    /// Drops an in-flight press without an acknowledgement: the panel is being
    /// dismissed by a pause, a capture, presence, or a new line.
    func cancelHold() {
        guard gesture != nil || timer != nil else { return }
        end()
    }

    private func begin() {
        guard gesture == nil else { return }
        var hold = HoldGesture(requiredSeconds: requiredSeconds)
        hold.start(at: Date())
        gesture = hold
        onProgress?(0)
        startTimer()
    }

    private func tick() {
        guard let gesture else { return }
        let now = Date()
        onProgress?(gesture.progress(at: now))
        if gesture.isComplete(at: now) {
            complete()
        }
    }

    private func complete() {
        stopTimer()
        gesture = nil
        onProgress?(1)
        onComplete?()
    }

    private func end() {
        stopTimer()
        gesture = nil
        onCancel?()
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

/// A transparent target that turns a press on the dim's wash into a nudge: the
/// acknowledgement has to happen on the line, so a press elsewhere only points
/// the eye at it.
final class PressTargetView: NSView {
    var onPress: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onPress?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return self }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }
}

/// The line drawn as one run per word, lit left to right by `progress`. It is
/// the read-along: acknowledging means the eyes have crossed the whole line,
/// so the hold cannot be spent looking somewhere else.
func readAlongText(
    _ text: String,
    progress: Double,
    baseOpacity: Double,
    color: Color
) -> Text {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.isEmpty else { return Text(text) }
    let lit = Double(words.count) * min(1, max(0, progress))
    var line = Text("")
    for (index, word) in words.enumerated() {
        let amount = min(1, max(0, lit - Double(index)))
        let opacity = baseOpacity + (1 - baseOpacity) * amount
        line =
            line
            + Text(word + (index == words.count - 1 ? "" : " "))
            .foregroundStyle(color.opacity(opacity))
    }
    return line
}

/// Scale for a left-anchored progress capsule. Zero is a hairline rather than a
/// degenerate transform, which some renderers dislike.
func holdBarScale(_ progress: Double) -> CGFloat {
    CGFloat(min(1, max(0.001, progress)))
}
