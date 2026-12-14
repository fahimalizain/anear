import AnearCore
import AppKit
import QuartzCore

/// Owns one delivery from arrival to outcome: the pill, the press-and-hold that
/// acknowledges it, the dim that takes over when the hold does not come, and
/// the outcome reported back to the attention log.
///
/// The panels are non-activating; the Config window is still the only place the
/// app activates itself. The pill and the dim's card are hold targets — that is
/// how a line is answered — but a press never pulls keyboard focus from the app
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
    /// When the dim went up; the 60 s safety cap is measured from here so a
    /// deferred release can re-check the same deadline after a press ends.
    private var dimEscalatedAt: Date?
    /// Guards `escalate` against a re-entrant call from a hold's end callback
    /// while the dim is being presented.
    private var isEscalating = false

    /// One delivery in flight. `onOutcome` is nil for previews, and
    /// `isPreview` keeps them out of the log even when they do report.
    private struct Delivery {
        var shownAt: Date
        var accent: PillAccent
        var text: String
        var placement: Placement
        var allScreens: Bool
        var isPreview: Bool
        var holdSeconds: TimeInterval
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
        /// The answer: a quick pop, then gone.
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

    /// How long a burst of screen-change notifications settles before one
    /// handling pass: the system often posts several for a single change.
    private static let screenChangeDebounce: TimeInterval = 0.25
    private var screenObserver: NSObjectProtocol?
    private var screenChangeWork: DispatchWorkItem?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleScreenChangeHandling()
        }
    }

    deinit {
        stopTracking()
        screenChangeWork?.cancel()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    /// Delivers one line: picks the tint, places the pill, plays the cues, then
    /// waits for a press-and-hold. With escalation on, the dim takes over at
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
        dimEscalatedAt = nil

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
            placement: config.placement,
            allScreens: config.dimAllScreens,
            isPreview: isPreview,
            holdSeconds: config.holdToAcknowledgeDuration,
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
            // Escalation off: the old hold-then-fade. The pill is still a hold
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
        panel.holdModel.reset()
        panel.configureHold(baseSeconds: config.holdToAcknowledgeDuration)
        panel.onAcknowledge = { [weak self] in self?.acknowledge(token: token) }
        panel.onHoldEnded = { [weak self] in self?.pillHoldEnded(token: token) }
        panel.hostingView.rootView = PillView(
            text: text,
            accent: accent,
            entryTilt: PillPalette.arrivalTilt(for: accent),
            hold: panel.holdModel
        )
        panel.hostingView.layoutSubtreeIfNeeded()
        var size = panel.hostingView.fittingSize
        size.width = min(size.width, OverlayGeometry.maxWidth)
        panel.setContentSize(size)
        panel.alphaValue = 1
        positionPanel(placement: config.placement)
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
    /// screen inside `ScreenResolver`; when there are no screens at all the
    /// frame is left alone and the next notification tries again.
    private func positionPanel(placement: Placement) {
        let cursor = NSEvent.mouseLocation
        guard let screen = ScreenResolver.screen(for: placement.display, cursor: cursor) else {
            return
        }

        var jitter = CGVector.zero
        if placement.anchor != .nearPointer {
            var generator = SystemRandomNumberGenerator()
            jitter = AnchorPlacement.jitter(using: &generator)
        }
        let origin = AnchorPlacement.place(
            anchor: placement.anchor,
            panelSize: panel.frame.size,
            visibleFrame: screen.visibleFrame,
            cursor: cursor,
            jitter: jitter
        )
        panel.setFrameOrigin(origin)
    }

    /// Coalesces a burst of screen-change notifications into one pass. The
    /// system posts several for a resolution switch or a monitor plug, and a
    /// rebuild per notification would flicker.
    private func scheduleScreenChangeHandling() {
        screenChangeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.handleScreenChange() }
        screenChangeWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.screenChangeDebounce,
            execute: work
        )
    }

    /// A display changed while a line is on screen: a resolution switch, a
    /// cable, a clamshell, a re-arrangement. The delivery itself is untouched —
    /// the timeline, the escalation deadline and any in-flight hold keep
    /// running — only the frames move.
    private func handleScreenChange() {
        screenChangeWork = nil
        guard delivery != nil else { return }
        if dimIsUp {
            rebuildDim()
        } else {
            repositionPill()
        }
    }

    /// Re-places the pill on the re-resolved display. A fresh jitter is fine;
    /// only the frame changes.
    private func repositionPill() {
        guard let delivery, panel.isVisible else { return }
        positionPanel(placement: delivery.placement)
    }

    /// Rebuilds the dim at the current display frames, keeping the safety-cap
    /// clock (`dimEscalatedAt` and the pending release timer) exactly where it
    /// was. A press that was in flight is dropped by the rebuild; if the cap had
    /// already come due under that press, it is honoured now.
    private func rebuildDim() {
        guard dimIsUp, let delivery else { return }
        let token = generation
        dim.rebuild(
            text: delivery.text,
            accent: delivery.accent,
            on: ScreenResolver.screen(for: delivery.placement.display),
            allScreens: delivery.allScreens,
            holdSeconds: delivery.holdSeconds,
            onHoldEnded: { [weak self] in self?.dimHoldEnded(token: token) },
            onAcknowledge: { [weak self] in self?.acknowledge(token: token) }
        )
        releaseDim(token: token)
    }

    /// The escalation: re-present the line large on the target display and wash
    /// every screen (or just the target, per config) to dark. The pill is cut,
    /// not faded — the eye should follow the line, not a dissolve.
    private func escalate(token: UUID) {
        guard !isEscalating else { return }
        isEscalating = true
        defer { isEscalating = false }

        guard token == generation, let delivery else { return }
        guard delivery.isPreview || canEscalate() else {
            finish(outcome: .interrupted, exit: .cut, token: token)
            return
        }

        if !delivery.isPreview {
            switch AttentionPolicy.decision(
                timeline: delivery.timeline,
                isPresent: isHumanPresent(),
                isPressing: panel.isPressing,
                at: Date()
            ) {
            case .escalate:
                break
            case .away:
                finish(outcome: AttentionPolicy.awayOutcome, exit: .dismissed, token: token)
                return
            case .deferToHold:
                // The deadline came due under a press. The hold's end decides
                // what happens next: completion acknowledges, a release brings
                // us straight back here.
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
        panel.cancelHold()
        panel.alphaValue = 0
        panel.orderOut(nil)
        stopTracking()

        dimIsUp = true
        dim.present(
            text: delivery.text,
            accent: delivery.accent,
            on: ScreenResolver.screen(for: delivery.placement.display),
            allScreens: delivery.allScreens,
            holdSeconds: delivery.holdSeconds,
            onHoldEnded: { [weak self] in self?.dimHoldEnded(token: token) },
            onAcknowledge: { [weak self] in self?.acknowledge(token: token) }
        )

        let escalatedAt = Date()
        dimEscalatedAt = escalatedAt
        let releaseAt = delivery.timeline.releaseDeadline(escalatedAt: escalatedAt)
        let work = DispatchWorkItem { [weak self] in self?.releaseDim(token: token) }
        releaseWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + max(0, releaseAt.timeIntervalSinceNow),
            execute: work
        )
    }

    /// A completed hold on the pill, or on the dim's card. Which one decides
    /// the outcome: the dim only exists once the pill gave up waiting.
    private func acknowledge(token: UUID) {
        guard token == generation, delivery != nil else { return }
        finish(
            outcome: dimIsUp ? .acknowledgedAfterDim : .acknowledgedInPill,
            exit: .answered,
            token: token
        )
    }

    /// The safety cap: present but unanswered for the whole window, so the dim
    /// lets go and the outcome is the honest ignored. A press on the card that
    /// is still in flight defers the release; the card's press end asks again.
    private func releaseDim(token: UUID) {
        guard token == generation, dimIsUp, let delivery, let escalatedAt = dimEscalatedAt
        else { return }
        let decision = AttentionPolicy.dimRelease(
            timeline: delivery.timeline,
            escalatedAt: escalatedAt,
            isPressing: dim.isPressing,
            at: Date()
        )
        guard decision == .release else { return }
        finish(outcome: .ignored, exit: .released, token: token)
    }

    /// A pill press ended without completing. If the escalation deadline came
    /// due while the press was down, fire it now rather than leaving the line
    /// waiting for a timer that already ran.
    private func pillHoldEnded(token: UUID) {
        guard token == generation, !dimIsUp, let delivery else { return }
        guard delivery.timeline.shouldEscalate(at: Date()) else { return }
        escalate(token: token)
    }

    /// The same for the dim: the safety cap is due, but the card was still
    /// being held when it passed.
    private func dimHoldEnded(token: UUID) {
        guard token == generation, dimIsUp else { return }
        releaseDim(token: token)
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
        panel.cancelHold()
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
        dimEscalatedAt = nil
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
        panel.cancelHold()
        panel.alphaValue = 0
        panel.orderOut(nil)
        dim.dismiss(animated: false)
        stopTracking()
        dimIsUp = false
        dimEscalatedAt = nil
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
