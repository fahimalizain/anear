import AnearCore
import AppKit
import SwiftUI

/// The pill content: one line of text on a HUD-material capsule, tinted with
/// this show's accent. Text wraps up to `OverlayGeometry.maxWidth` instead of
/// running on one endless line.
///
/// The arrival is deliberately not a fade. The pill starts small and a touch
/// tilted, springs past full size and settles: a looming onset the peripheral
/// vision cannot filter out the way it filters a soft fade. The accent ring
/// pulses out once on top of it, and hovering brightens the tint to hint that
/// the pill is pressable.
///
/// Acknowledging is a press-and-hold, not a click: while the button is down the
/// words light up left to right and a thin accent line grows underneath. The
/// pill needs no hint copy — the progress makes the affordance obvious.
struct PillView: View {
    let text: String
    let accent: PillAccent
    let entryTilt: Double
    @ObservedObject var hold: HoldModel

    @State private var scale: CGFloat = 0.82
    @State private var tilt: Double = 0
    @State private var ringScale: CGFloat = 0.94
    @State private var ringOpacity: Double = 0.9
    @State private var hovered = false

    var body: some View {
        readAlongText(
            text,
            progress: hold.progress,
            baseOpacity: 0.5,
            color: .primary
        )
        .font(.system(size: 13, weight: .medium))
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: OverlayGeometry.maxWidth)
        .background {
            Capsule().fill(.ultraThinMaterial)
            Capsule().fill(Color(accent).opacity(hovered ? 0.30 : 0.16))
            Capsule().strokeBorder(
                Color(accent).opacity(hovered ? 0.85 : 0.5),
                lineWidth: 1
            )
        }
        .overlay(alignment: .bottom) {
            progressBar.offset(y: -2)
        }
        .overlay {
            Capsule()
                .strokeBorder(Color(accent), lineWidth: 2)
                .scaleEffect(ringScale)
                .opacity(ringOpacity)
                .allowsHitTesting(false)
        }
        .shadow(color: Color(accent).opacity(0.45), radius: 14, y: 2)
        .scaleEffect(scale)
        .rotationEffect(.degrees(tilt))
        .onHover { hovered = $0 }
        .onAppear(perform: arrive)
    }

    /// A thin accent line under the words: the hold's progress, drawn where the
    /// reading ends.
    private var progressBar: some View {
        Capsule()
            .fill(Color(accent))
            .frame(height: 2)
            .scaleEffect(x: holdBarScale(hold.progress), anchor: .leading)
            .padding(.horizontal, 20)
            .opacity(hold.progress > 0.001 ? 1 : 0)
    }

    private func arrive() {
        scale = 0.82
        tilt = entryTilt
        ringScale = 0.94
        ringOpacity = 0.9
        withAnimation(.spring(response: 0.18, dampingFraction: 0.52)) {
            scale = 1.045
            tilt = 0
            ringScale = 1.18
            ringOpacity = 0
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.74).delay(0.16)) {
            scale = 1
        }
    }
}

extension Color {
    /// The pill's accent as a SwiftUI colour. Kept here, not in `AnearCore`: the
    /// palette stores components, the app owns the rendering.
    init(_ accent: PillAccent) {
        self.init(red: accent.red, green: accent.green, blue: accent.blue)
    }
}

/// Borderless, non-activating panel that hosts the pill. Never becomes key or
/// main and never activates the app. The whole pill is the hold target: a press
/// held long enough acknowledges the line without pulling keyboard focus from
/// the app underneath.
final class OverlayPanel: NSPanel {
    let hostingView: NSHostingView<PillView>
    let holdModel: HoldModel
    private let holdTarget = HoldTargetView()
    /// Called once a press has been held long enough.
    var onAcknowledge: (() -> Void)?
    /// Called when a press ends without completing: released early or dragged
    /// off. The delivery loop uses it to re-check a deadline that came due
    /// while the press was down.
    var onHoldEnded: (() -> Void)?

    /// True while the pill is being held.
    var isPressing: Bool {
        holdTarget.isPressing
    }

    init() {
        let model = HoldModel()
        holdModel = model
        let hostingView = NSHostingView(
            rootView: PillView(
                text: "",
                accent: PillPalette.fallback,
                entryTilt: 0,
                hold: model
            )
        )
        self.hostingView = hostingView
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = false  // the press is the acknowledgement
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        animationBehavior = .utilityWindow
        contentView = holdTarget
        holdTarget.addSubview(hostingView)
        hostingView.frame = holdTarget.bounds
        hostingView.autoresizingMask = [.width, .height]
        // The acknowledgement exit animates the hosting layer's scale, so the
        // layer must exist even before SwiftUI decides to make one.
        hostingView.wantsLayer = true
        holdTarget.onProgress = { [weak self] progress in
            self?.holdModel.progress = progress
        }
        holdTarget.onComplete = { [weak self] in self?.onAcknowledge?() }
        holdTarget.onCancel = { [weak self] in
            self?.holdModel.cancelProgress()
            self?.onHoldEnded?()
        }
        excludeFromCapture()
    }

    /// The pill asks for the base hold; the dim doubles it.
    func configureHold(baseSeconds: TimeInterval) {
        holdTarget.requiredSeconds =
            HoldGesture(baseSeconds: baseSeconds, surface: .pill).requiredSeconds
    }

    /// Drops an in-flight press: the panel is being hidden by something that
    /// outranks the acknowledgement. Never resets the drawn progress — a
    /// completed hold is meant to stay fully lit through its exit.
    func cancelHold() {
        holdTarget.cancelHold()
    }

    /// Best effort, never the gate. Apple documents `.none` as a legacy value
    /// and ScreenCaptureKit often ignores it, so this only helps captures that
    /// still honour the flag; `CaptureHold` is what actually keeps a line off a
    /// shared screen. Re-applied on every show because AppKit can clear it when
    /// a panel is ordered front.
    func excludeFromCapture() {
        sharingType = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
