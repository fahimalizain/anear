import AnearCore
import AppKit
import QuartzCore

/// Owns one delivery from arrival to outcome: the pill, the click that
/// acknowledges it, the dim that takes over when the click does not come, and
/// the outcome reported back to the attention log.
///
/// The panels are non-activating; the Config window is still the only place the
/// app activates itself. The pill and the dim are click targets — that is how a
/// line is answered — but a click never pulls keyboard focus from the app
/// underneath.
final class OverlayController {
    private let panel = OverlayPanel()
    private let dim = DimController()
    /// Rotates the arrival tint between shows and never repeats the last one.
    private var lastAccent: PillAccent?

    /// Bumped on every `show` and on every hard cut, so stale timers and
    /// animation completions can never touch the current delivery.
    private var generation = UUID()
    private var escalateWork: DispatchWorkItem?
    private var releaseWork: DispatchWorkItem?
    private var holdWork: DispatchWorkItem?
    private var dimIsUp = false

    /// One delivery in flight. `onOutcome` is nil for previews, and
    /// `isPreview` keeps them out of the log even when they do report.
    private struct Delivery {
        var shownAt: Date
        var accent: PillAccent
        var text: String
        var display: PlacementDisplay
        var allScreens: Bool
        var isPreview: Bool
        var timeline: AttentionTimeline
        var onOutcome: ((AttentionRecord) -> Void)?
    }
    private var delivery: Delivery?

    /// Asked right before the dim goes up: a capture or a pause that began
    /// after the line was shown must win over the escalation. Presence is not
    /// part of this — `isHumanPresent` covers it, and previews are exempt from
    /// both.
    var canEscalate: () -> Bool = { true }

    /// The live presence sample, asked again on the escalation deadline so a
    /// machine left alone can never get a wash from a timer that fired late.
    var isHumanPresent: () -> Bool = { true }

    private enum ExitStyle {
        /// The click: a quick pop, then gone.
        case answered
        /// The old fade: pause, presence gone, escalation-off hold, and the
        /// away dismissal.
        case dismissed
        /// The safety cap letting go: the dim fades, the pill is already gone.
        case released
        /// One frame, gone. Capture.
        case cut
    }

    /// Cursor-tracking event monitors, installed only while `followCursor` is
    /// on. Both a local and a global monitor: the local one sees moves over this
    /// app's own windows (the Config window activates the app), the global one
    /// sees moves over every other app.
    private var localMonitor: Any?
    private var globalMonitor: Any?

    deinit {
        stopTracking()
    }

    /// Delivers one line: picks the tint, places the pill, plays the cues, then
    /// waits for a click. With escalation on, the dim takes over at
    /// `escalateAfterSeconds`; without it, the pill holds and fades after
    /// `holdDuration`. A preview runs the same flow — escalation included — but
    /// is never reported, so previews never enter the log.
    ///
    /// - `escalateNow` skips the pill and opens the dim on the line straight
    ///   away; the Config window's Preview dim uses it.
    func show(
        text: String,
        config: AnearConfig,
        isPreview: Bool = false,
        escalateNow: Bool = false,
        onOutcome: ((AttentionRecord) -> Void)? = nil
    ) {
        // A new line supersedes whatever is up (a preview, mostly). The old one
        // ended without an answer and must not linger as pending in the log.
        recordIfPending(.interrupted)
        cancelWork()
        generation = UUID()
        stopTracking()
        dim.dismiss(animated: true)
        dimIsUp = false

        var generator = SystemRandomNumberGenerator()
        let accent = PillPalette.next(excluding: lastAccent, using: &generator)
        lastAccent = accent

        let now = Date()
        let timeline = AttentionTimeline(
            shownAt: now,
            escalationEnabled: config.escalationEnabled,
            escalateAfterSeconds: config.escalateAfterDuration
        )
        delivery = Delivery(
            shownAt: now,
            accent: accent,
            text: text,
            display: config.placement.display,
            allScreens: config.dimAllScreens,
            isPreview: isPreview,
            timeline: timeline,
            onOutcome: onOutcome
        )
        ArrivalCues.play(config.arrivalSound)
        if config.hapticTap {
            ArrivalCues.haptic()
        }

        let token = generation
        if escalateNow {
            escalate(token: token)
            return
        }

        presentPill(text: text, config: config, accent: accent)

        if let escalateAt = timeline.escalateAt {
            let work = DispatchWorkItem { [weak self] in self?.escalate(token: token) }
            escalateWork = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + max(0, escalateAt.timeIntervalSinceNow),
                execute: work
            )
        } else {
            // Escalation off: the old hold-then-fade. The pill is still a click
            // target, and an unacknowledged one is logged as ignored.
            let work = DispatchWorkItem { [weak self] in self?.holdExpired(token: token) }
            holdWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + config.holdDuration, execute: work)
        }
    }

    /// Fed once a second by the app's tick. Presence is what gates escalation
    /// and what ends a waiting line when the user walks away: a line nobody was
    /// there to answer is `.away`, never `.ignored`, and it never grows into a
    /// full-screen wash on an empty chair. Previews are exempt — an on-demand
    /// preview is a deliberate test, and the person who asked for it is there.
    func presenceChanged(isPresent: Bool) {
        guard !isPresent, let delivery, !delivery.isPreview else { return }
        finish(outcome: AttentionPolicy.awayOutcome, exit: .dismissed, token: generation)
    }

    /// Pause path: the line and the dim are cut short and fade out now, so a
    /// line on screen does not outlive the pause. Logged as interrupted. A
    /// no-op when nothing is on screen.
    func dismiss() {
        guard delivery != nil || panel.isVisible || dimIsUp else { return }
        finish(outcome: .interrupted, exit: .dismissed, token: generation)
    }

    /// Capture path: one frame, gone — the pill and the dim. A fade is still on
    /// the shared screen, which is the whole thing capture suppression is for.
    func hideNow() {
        generation = UUID()
        cancelWork()
        recordIfPending(.interrupted)
        cutEverything()
    }

    private func presentPill(text: String, config: AnearConfig, accent: PillAccent) {
        let token = generation
        panel.onAcknowledge = { [weak self] in self?.acknowledge(token: token) }
        panel.hostingView.rootView = PillView(
            text: text,
            accent: accent,
            entryTilt: PillPalette.arrivalTilt(for: accent)
        )
        panel.hostingView.layoutSubtreeIfNeeded()
        var size = panel.hostingView.fittingSize
        size.width = min(size.width, OverlayGeometry.maxWidth)
        panel.setContentSize(size)
        panel.alphaValue = 1
        positionPanel(config: config)
        // Ordering a panel front can clear the capture exclusion, so it is
        // re-applied here rather than only in the panel's init.
        panel.excludeFromCapture()
        panel.orderFrontRegardless()

        // Only the legacy beside-the-pointer anchor follows the pointer; an
        // anchored pill stays where it landed.
        if config.placement.anchor == .nearPointer && config.followCursor {
            startTracking()
        }
    }

    /// Places the panel for one show: the configured anchor on the configured
    /// display, with a small jitter so the line never lands twice in the same
    /// spot. A saved display that is not connected falls back to the pointer's
    /// screen inside `ScreenResolver`.
    private func positionPanel(config: AnearConfig) {
        let cursor = NSEvent.mouseLocation
        guard let screen = ScreenResolver.screen(for: config.placement.display, cursor: cursor)
        else { return }

        var jitter = CGVector.zero
        if config.placement.anchor != .nearPointer {
            var generator = SystemRandomNumberGenerator()
            jitter = AnchorPlacement.jitter(using: &generator)
        }
        let origin = AnchorPlacement.place(
            anchor: config.placement.anchor,
            panelSize: panel.frame.size,
            visibleFrame: screen.visibleFrame,
            cursor: cursor,
            jitter: jitter
        )
        panel.setFrameOrigin(origin)
    }

    /// The escalation: re-present the line large on the target display and wash
    /// every screen (or just the target, per config) to dark. The pill is cut,
    /// not faded — the eye should follow the line, not a dissolve.
    private func escalate(token: UUID) {
        guard token == generation, let delivery else { return }
        guard delivery.isPreview || canEscalate() else {
            finish(outcome: .interrupted, exit: .cut, token: token)
            return
        }

        if !delivery.isPreview {
            switch AttentionPolicy.decision(
                timeline: delivery.timeline,
                isPresent: isHumanPresent(),
                at: Date()
            ) {
            case .escalate:
                break
            case .away:
                finish(outcome: AttentionPolicy.awayOutcome, exit: .dismissed, token: token)
                return
            case .wait:
                // The work item fired at or past its deadline, so `.wait` means
                // a clock that jumped backwards. Re-check shortly rather than
                // leave the line waiting forever.
                let work = DispatchWorkItem { [weak self] in self?.escalate(token: token) }
                escalateWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
                return
            }
        }

        cancelEscalationWork()
        panel.alphaValue = 0
        panel.orderOut(nil)
        stopTracking()

        dimIsUp = true
        dim.present(
            text: delivery.text,
            accent: delivery.accent,
            on: ScreenResolver.screen(for: delivery.display),
            allScreens: delivery.allScreens,
            onAcknowledge: { [weak self] in self?.acknowledge(token: token) }
        )

        let escalatedAt = Date()
        let releaseAt = delivery.timeline.releaseDeadline(escalatedAt: escalatedAt)
        let work = DispatchWorkItem { [weak self] in self?.releaseDim(token: token) }
        releaseWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + max(0, releaseAt.timeIntervalSinceNow),
            execute: work
        )
    }

    /// A click on the pill, or anywhere on the dim. Which one decides the
    /// outcome: the dim only exists once the pill gave up waiting.
    private func acknowledge(token: UUID) {
        guard token == generation, delivery != nil else { return }
        finish(
            outcome: dimIsUp ? .acknowledgedAfterDim : .acknowledgedInPill,
            exit: .answered,
            token: token
        )
    }

    /// The safety cap: present but unanswered for the whole window, so the dim
    /// lets go and the outcome is the honest ignored.
    private func releaseDim(token: UUID) {
        guard token == generation, dimIsUp else { return }
        finish(outcome: .ignored, exit: .released, token: token)
    }

    /// Escalation off: the pill's hold ran out and the old fade starts now.
    private func holdExpired(token: UUID) {
        guard token == generation else { return }
        finish(outcome: .ignored, exit: .dismissed, token: token)
    }

    /// The one exit path. Reports the outcome exactly once — previews report
    /// nothing — then runs the matching animation.
    private func finish(outcome: AttentionOutcome, exit: ExitStyle, token: UUID) {
        guard token == generation else { return }
        let delivery = self.delivery
        self.delivery = nil
        cancelWork()
        if let delivery, !delivery.isPreview {
            report(outcome, for: delivery)
        }

        switch exit {
        case .answered:
            if dimIsUp {
                dim.dismiss(animated: true)
            } else {
                popPill()
            }
        case .dismissed:
            fadePill()
            dim.dismiss(animated: true)
        case .released:
            panel.orderOut(nil)
            dim.dismiss(animated: true)
        case .cut:
            cutEverything()
        }
        dimIsUp = false
    }

    private func report(_ outcome: AttentionOutcome, for delivery: Delivery) {
        let record: AttentionRecord
        switch outcome {
        case .acknowledgedInPill, .acknowledgedAfterDim:
            record = AttentionRecord(
                outcome: outcome,
                secondsToAcknowledge: Date().timeIntervalSince(delivery.shownAt)
            )
        case .ignored, .away, .interrupted:
            record = AttentionRecord(outcome: outcome)
        }
        delivery.onOutcome?(record)
    }

    /// Ends a pending delivery without an animation, for the paths that
    /// supersede it (a new show, a capture).
    private func recordIfPending(_ outcome: AttentionOutcome) {
        guard let delivery else { return }
        self.delivery = nil
        if !delivery.isPreview {
            report(outcome, for: delivery)
        }
    }

    private func cutEverything() {
        panel.alphaValue = 0
        panel.orderOut(nil)
        dim.dismiss(animated: false)
        stopTracking()
        dimIsUp = false
    }

    /// The acknowledgement exit: a quick pop, then gone. Short enough to feel
    /// like the line was answered rather than dismissed.
    private func popPill() {
        let token = generation
        if let layer = panel.hostingView.layer {
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [1.0, 1.12, 0.96]
            pop.keyTimes = [0, 0.35, 1]
            pop.duration = 0.22
            pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(pop, forKey: "acknowledge")
        }
        NSAnimationContext.runAnimationGroup { [weak self] context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self?.panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, token == self.generation else { return }
            self.panel.alphaValue = 0
            self.panel.orderOut(nil)
            self.stopTracking()
        }
    }

    /// The old fade, kept for the endings that are not an acknowledgement:
    /// pause, presence gone, and the escalation-off hold.
    private func fadePill() {
        guard panel.isVisible else { return }
        let token = generation
        NSAnimationContext.runAnimationGroup { [weak self] context in
            context.duration = OverlayTiming.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self?.panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, token == self.generation else { return }
            self.panel.alphaValue = 0
            self.panel.orderOut(nil)
            self.stopTracking()
        }
    }

    private func cancelWork() {
        escalateWork?.cancel()
        escalateWork = nil
        releaseWork?.cancel()
        releaseWork = nil
        holdWork?.cancel()
        holdWork = nil
    }

    private func cancelEscalationWork() {
        escalateWork?.cancel()
        escalateWork = nil
    }

    /// Places the panel next to the current cursor position, using the screen
    /// under it and that screen's visible frame (menu bar / Dock excluded),
    /// never its full frame. Called at spawn and, while tracking, on every
    /// mouse move.
    private func pinToCursor() {
        let cursor = NSEvent.mouseLocation
        guard let screen = ScreenResolver.screen(for: .pointer, cursor: cursor) else { return }
        let origin = AnchorPlacement.place(
            anchor: .nearPointer,
            panelSize: panel.frame.size,
            visibleFrame: screen.visibleFrame,
            cursor: cursor
        )
        panel.setFrameOrigin(origin)
    }

    /// Installs the local and global cursor-tracking monitors. The local
    /// monitor only sees events this app handles, so the global one is
    /// needed too: the pill must follow the pointer even while the user
    /// works in another app.
    private func startTracking() {
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged,
        ]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.pinToCursor()
            return event  // unchanged: the app must still receive it
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.pinToCursor()
        }
    }

    /// Removes the tracking monitors. Idempotent, so it is safe to call
    /// whether or not tracking is active.
    private func stopTracking() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }
}
