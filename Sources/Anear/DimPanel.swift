import AnearCore
import AppKit
import QuartzCore
import SwiftUI

/// The escalation content: a dark wash with a vignette, and the line
/// re-presented large and centered on the target display. No buttons — a click
/// anywhere on the panel is the acknowledgement, so the dim never needs the
/// keyboard and never traps the pointer behind a control.
struct DimView: View {
    let text: String
    let accent: PillAccent
    /// Only the target display carries the line; the others are just a wash.
    let showsLine: Bool

    @State private var pulse = false
    @State private var lineScale: CGFloat = 0.94

    var body: some View {
        ZStack {
            Color.black.opacity(showsLine ? 0.62 : 0.45)
            RadialGradient(
                gradient: Gradient(colors: [.clear, .black.opacity(0.75)]),
                center: .center,
                startRadius: 160,
                endRadius: 900
            )
            .opacity(pulse ? 0.78 : 1)
            if showsLine {
                VStack(spacing: 18) {
                    Capsule()
                        .fill(Color(accent))
                        .frame(width: 54, height: 4)
                    Text(text)
                        .font(.system(size: 30, weight: .medium))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .frame(maxWidth: 640)
                    Text("Click anywhere to dismiss")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .scaleEffect(lineScale)
                .onAppear(perform: arrive)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func arrive() {
        lineScale = 0.94
        withAnimation(.spring(response: 0.28, dampingFraction: 0.66)) {
            lineScale = 1
        }
        // A slow breathing vignette: motion is what the peripheral vision
        // catches, and it keeps pulling the eye without a strobe.
        withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
            pulse = true
        }
    }
}

/// A borderless, non-activating, full-screen panel that carries one screen's
/// share of the dim. Never becomes key or main and never activates the app.
final class DimPanel: NSPanel {
    let hostingView: NSHostingView<DimView>
    private let clickTarget = ClickTargetView()
    var onAcknowledge: (() -> Void)?

    init(screen: NSScreen, text: String, accent: PillAccent, showsLine: Bool) {
        let hostingView = NSHostingView(
            rootView: DimView(text: text, accent: accent, showsLine: showsLine)
        )
        self.hostingView = hostingView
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
        ignoresMouseEvents = false  // a click anywhere is the acknowledgement
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        contentView = clickTarget
        clickTarget.addSubview(hostingView)
        hostingView.frame = clickTarget.bounds
        hostingView.autoresizingMask = [.width, .height]
        clickTarget.onMouseDown = { [weak self] in self?.onAcknowledge?() }
        setFrame(screen.frame, display: false)
        excludeFromCapture()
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

    func present(
        text: String,
        accent: PillAccent,
        on target: NSScreen?,
        allScreens: Bool,
        onAcknowledge: @escaping () -> Void
    ) {
        for panel in panels {
            panel.orderOut(nil)
        }
        panels = []
        guard let target else { return }

        let screens = allScreens ? NSScreen.screens : [target]
        for screen in screens {
            let panel = DimPanel(
                screen: screen,
                text: text,
                accent: accent,
                showsLine: sameDisplay(screen, target)
            )
            panel.onAcknowledge = onAcknowledge
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panel.excludeFromCapture()
            panels.append(panel)
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for panel in panels {
                panel.animator().alphaValue = 1
            }
        }
    }

    func dismiss(animated: Bool) {
        let panels = self.panels
        self.panels = []
        guard !panels.isEmpty else { return }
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
