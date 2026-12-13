import AnearCore
import AppKit
import QuartzCore
import SwiftUI

/// The wash behind the line: a dark wash with a breathing vignette and no
/// content. A press here must not acknowledge, so the whole view is inert and
/// the `PressTargetView` above it owns those presses.
struct DimWash: View {
    /// The target display gets the deeper wash so the eye goes there.
    let deep: Bool

    @State private var pulse = false

    var body: some View {
        ZStack {
            Color.black.opacity(deep ? 0.62 : 0.45)
            RadialGradient(
                gradient: Gradient(colors: [.clear, .black.opacity(0.75)]),
                center: .center,
                startRadius: 160,
                endRadius: 900
            )
            .opacity(pulse ? 0.78 : 1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            // A slow breathing vignette: motion is what peripheral vision
            // catches, and it keeps pulling the eye without a strobe.
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// The line re-presented large and centered: a card that is also the only place
/// the dim can be acknowledged. The hold lights the words left to right and
/// fills the accent line; a press on the wash shakes the card and brightens the
/// hint instead, so the eye is pointed at the thing that has to be held.
struct LineCard: View {
    let text: String
    let accent: PillAccent
    @ObservedObject var hold: HoldModel

    @State private var nudgeOffset: CGFloat = 0
    @State private var hintOpacity: Double = 0.55

    var body: some View {
        VStack(spacing: 18) {
            Capsule()
                .fill(Color(accent))
                .frame(width: 54, height: 4)
            readAlongText(
                text,
                progress: hold.progress,
                baseOpacity: 0.42,
                color: .white
            )
            .font(.system(size: 30, weight: .medium))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 640)
            progressTrack
            Text("Press and hold the line to let it go")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(hintOpacity))
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .background {
            RoundedRectangle(cornerRadius: 22).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 22).fill(Color.black.opacity(0.25))
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(
                    Color(accent).opacity(0.35 + 0.5 * hold.progress),
                    lineWidth: 1.5
                )
        }
        .offset(x: nudgeOffset)
        .allowsHitTesting(false)
        .onChange(of: hold.nudgeCount) { _, _ in nudge() }
    }

    private var progressTrack: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.12))
            Capsule()
                .fill(Color(accent))
                .scaleEffect(x: holdBarScale(hold.progress), anchor: .leading)
                .opacity(hold.progress > 0.001 ? 1 : 0.6)
        }
        .frame(width: 240, height: 3)
    }

    private func nudge() {
        withAnimation(.easeOut(duration: 0.08)) {
            nudgeOffset = 9
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.42).delay(0.08)) {
            nudgeOffset = 0
        }
        withAnimation(.easeOut(duration: 0.1)) {
            hintOpacity = 1
        }
        // Back to a hint after the shake, so it points rather than shouts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            withAnimation(.easeInOut(duration: 0.5)) {
                hintOpacity = 0.55
            }
        }
    }
}

/// A borderless, non-activating, full-screen panel that carries one screen's
/// share of the dim. Never becomes key or main and never activates the app.
///
/// Only the centered card acknowledges; everywhere else on the wash nudges.
/// That is the point of the escalation: the user has to find the line and hold
/// it, not reflexively click the first thing they see.
final class DimPanel: NSPanel {
    private let holdModel: HoldModel
    private let washHosting: NSHostingView<DimWash>
    private let pressTarget = PressTargetView()
    private let cardTarget: HoldTargetView?
    /// Called once the card has been held long enough.
    var onAcknowledge: (() -> Void)?
    /// A press on the wash. The controller points this at the target display's
    /// panel, so a press on a side screen still points the eye at the line.
    var onNudge: (() -> Void)?
    /// Called when a card press ends without completing. The safety cap uses it
    /// to let go once the press is over.
    var onHoldEnded: (() -> Void)?

    /// True while the card is being held.
    var isPressing: Bool {
        cardTarget?.isPressing ?? false
    }

    init(
        screen: NSScreen,
        text: String,
        accent: PillAccent,
        showsLine: Bool,
        holdSeconds: TimeInterval
    ) {
        let model = HoldModel()
        holdModel = model
        let washHosting = NSHostingView(rootView: DimWash(deep: showsLine))
        self.washHosting = washHosting

        var target: HoldTargetView?
        if showsLine {
            let card = NSHostingView(
                rootView: LineCard(text: text, accent: accent, hold: model)
            )
            card.layoutSubtreeIfNeeded()
            var size = card.fittingSize
            size.width = min(max(size.width, 320), 720)
            // A zero-height fitting size would leave nothing to hold; the card
            // is always at least this tall.
            size.height = max(size.height, 140)
            let hold = HoldTargetView()
            hold.requiredSeconds =
                HoldGesture(baseSeconds: holdSeconds, surface: .dim).requiredSeconds
            // Size the target before adding the card: resizing it afterwards
            // would autoresize the card by the same delta, doubling it off
            // center.
            hold.frame = NSRect(origin: .zero, size: size)
            hold.addSubview(card)
            card.frame = hold.bounds
            card.autoresizingMask = [.width, .height]
            target = hold
        }
        cardTarget = target

        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Above the menu bar and over full-screen apps: if this does not pull
        // attention, nothing does. `.canJoinAllSpaces` + `.fullScreenAuxiliary`
        // is what puts it on the Space the user is looking at.
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false  // the wash is a nudge target, the card a hold
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none

        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        contentView = container

        washHosting.frame = container.bounds
        washHosting.autoresizingMask = [.width, .height]
        container.addSubview(washHosting)

        pressTarget.frame = container.bounds
        pressTarget.autoresizingMask = [.width, .height]
        pressTarget.onPress = { [weak self] in self?.onNudge?() }
        container.addSubview(pressTarget)

        if let cardTarget {
            container.addSubview(cardTarget)
            cardTarget.setFrameOrigin(
                NSPoint(
                    x: (container.bounds.width - cardTarget.frame.width) / 2,
                    y: (container.bounds.height - cardTarget.frame.height) / 2
                )
            )
            cardTarget.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            cardTarget.onProgress = { [weak self] progress in
                self?.holdModel.progress = progress
            }
            cardTarget.onComplete = { [weak self] in self?.onAcknowledge?() }
            cardTarget.onCancel = { [weak self] in
                self?.holdModel.cancelProgress()
                self?.onHoldEnded?()
            }
        }

        setFrame(screen.frame, display: false)
        excludeFromCapture()
    }

    /// Points the eye at the card: a shake and a brighter hint.
    func nudge() {
        holdModel.nudge()
    }

    /// Drops an in-flight press: the dim is being dismissed.
    func cancelHold() {
        cardTarget?.cancelHold()
    }

    /// Best effort, never the gate — the same rule as the pill's panel.
    /// `CaptureHold` is what keeps the dim off a shared screen; re-applied on
    /// every present because ordering a panel front can clear it.
    func excludeFromCapture() {
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the per-screen dim panels for one escalation. A fresh set is built for
/// each escalation and torn down on dismissal, so a display that changed between
/// escalations cannot leave a stale panel behind.
final class DimController {
    private var panels: [DimPanel] = []

    var isVisible: Bool { !panels.isEmpty }

    /// True while any screen's card is being held.
    var isPressing: Bool {
        panels.contains { $0.isPressing }
    }

    func present(
        text: String,
        accent: PillAccent,
        on target: NSScreen?,
        allScreens: Bool,
        holdSeconds: TimeInterval,
        onHoldEnded: @escaping () -> Void,
        onAcknowledge: @escaping () -> Void
    ) {
        replacePanels(
            text: text,
            accent: accent,
            on: target,
            allScreens: allScreens,
            holdSeconds: holdSeconds,
            alpha: 0,
            onHoldEnded: onHoldEnded,
            onAcknowledge: onAcknowledge
        )
        guard !panels.isEmpty else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for panel in panels {
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Rebuilds the panels for a screen change without restarting the
    /// escalation: fresh frames for the current displays, snapped in because
    /// the dim was already up, and any in-flight card press dropped. A rebuild
    /// is not a release, so the drop does not report to the delivery loop; the
    /// caller re-checks the safety cap afterwards.
    func rebuild(
        text: String,
        accent: PillAccent,
        on target: NSScreen?,
        allScreens: Bool,
        holdSeconds: TimeInterval,
        onHoldEnded: @escaping () -> Void,
        onAcknowledge: @escaping () -> Void
    ) {
        replacePanels(
            text: text,
            accent: accent,
            on: target,
            allScreens: allScreens,
            holdSeconds: holdSeconds,
            alpha: 1,
            onHoldEnded: onHoldEnded,
            onAcknowledge: onAcknowledge
        )
    }

    /// Tears the current set down and builds a fresh one. The caller picks the
    /// starting alpha: zero for a new escalation (fade in), one for a rebuild.
    private func replacePanels(
        text: String,
        accent: PillAccent,
        on target: NSScreen?,
        allScreens: Bool,
        holdSeconds: TimeInterval,
        alpha: CGFloat,
        onHoldEnded: @escaping () -> Void,
        onAcknowledge: @escaping () -> Void
    ) {
        for panel in panels {
            // These panels are being replaced, so a press ending on one is a
            // discard, not a release the delivery loop should hear about.
            panel.onHoldEnded = nil
            panel.cancelHold()
            panel.orderOut(nil)
        }
        panels = []
        guard let target else { return }

        let screens = allScreens ? NSScreen.screens : [target]
        var targetPanel: DimPanel?
        for screen in screens {
            let showsLine = sameDisplay(screen, target)
            let panel = DimPanel(
                screen: screen,
                text: text,
                accent: accent,
                showsLine: showsLine,
                holdSeconds: holdSeconds
            )
            panel.onAcknowledge = onAcknowledge
            panel.onHoldEnded = onHoldEnded
            if showsLine {
                targetPanel = panel
            }
            panel.alphaValue = alpha
            panel.orderFrontRegardless()
            panel.excludeFromCapture()
            panels.append(panel)
        }

        // Every wash points the eye at the one card that can acknowledge.
        for panel in panels {
            panel.onNudge = { [weak targetPanel] in targetPanel?.nudge() }
        }
    }

    func dismiss(animated: Bool) {
        let panels = self.panels
        self.panels = []
        guard !panels.isEmpty else { return }
        for panel in panels {
            panel.cancelHold()
        }
        guard animated else {
            for panel in panels {
                panel.orderOut(nil)
            }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            for panel in panels {
                panel.animator().alphaValue = 0
            }
        } completionHandler: {
            for panel in panels {
                panel.orderOut(nil)
            }
        }
    }

    private func sameDisplay(_ screen: NSScreen, _ target: NSScreen) -> Bool {
        if screen === target || screen.frame == target.frame {
            return true
        }
        guard let a = ScreenResolver.identifier(for: screen),
            let b = ScreenResolver.identifier(for: target)
        else { return false }
        return a == b
    }
}
