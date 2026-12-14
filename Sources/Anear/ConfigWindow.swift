import AnearCore
import AppKit
import SwiftUI

/// Which preview the Config window asked for: the line alone, or the line plus
/// the dim straight away.
enum PreviewKind: Sendable {
    case line
    case dim
}

/// The Config window: a real titled, closable, resizable window — not a
/// non-activating panel — so the user can actually type. Edits the ambient
/// lines, the interval and activity window, where and how a line arrives, and
/// the escalation rules, shows the JSON config file path and the last week's
/// noticing stats, and persists everything on Save. Save also closes the window
/// (a deliberate change from the old Edit Lines window); Preview and Preview dim
/// show the last non-empty draft line without saving or closing. Reused for the
/// process lifetime: closing it via the red traffic light only hides it.
final class ConfigWindow: NSWindow {
    private let fileURL: URL
    private let onSave: (AnearConfig) -> Void
    private let onPreview: (String, AnearConfig, PreviewKind) -> Void
    /// Created on first use, owned for the process lifetime. The window's
    /// closures hold us weakly, so there is no cycle. Lazy so `persist` can
    /// reference `self` to close the window on Save.
    private lazy var model = ConfigModel(
        filePath: fileURL.path,
        fileExists: FileManager.default.fileExists(atPath: fileURL.path),
        onSave: { [weak self] config in self?.persist(config) },
        onPreview: onPreview
    )
    private lazy var hostingView = NSHostingView(rootView: ConfigView(model: model))

    /// - `onSave`: called with the parsed, validated config when the user
    ///   clicks Save. The window closes immediately afterwards.
    /// - `onPreview`: called with the last non-empty line of the draft and the
    ///   whole draft config when the user clicks Preview (or Preview dim), so
    ///   every new placement, arrival, and escalation setting can be tried
    ///   before Save. Not called when the draft has no lines.
    init(
        fileURL: URL, onSave: @escaping (AnearConfig) -> Void,
        onPreview: @escaping (String, AnearConfig, PreviewKind) -> Void
    ) {
        self.fileURL = fileURL
        self.onSave = onSave
        self.onPreview = onPreview
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 660),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        title = "Config"
        isReleasedWhenClosed = false  // reuse: hide, never release
        contentView = hostingView
        center()
    }

    /// Handles Save: persist, refresh the file-exists state (Save may have
    /// just created the file), then close the window.
    private func persist(_ config: AnearConfig) {
        onSave(config)
        model.fileExists = FileManager.default.fileExists(atPath: fileURL.path)
        orderOut(nil)
    }

    /// Loads `config` and the current stats line into the editor, then brings
    /// the window forward. This is the one place the app activates itself; the
    /// HUD never does.
    func show(config: AnearConfig, stats: String) {
        model.load(config, stats: stats)
        model.fileExists = FileManager.default.fileExists(atPath: fileURL.path)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

/// Editor state shared between the window and its SwiftUI content.
final class ConfigModel: ObservableObject {
    @Published var text: String = ""
    @Published var minMinutes: String = ""
    @Published var maxMinutes: String = ""
    /// Draft hold, in whole seconds, as typed. Only used when escalation is
    /// off: with escalation on, the pill waits for a press instead of fading.
    @Published var holdSeconds: String = ""
    /// Draft press-and-hold length for the pill, as typed. The dim doubles it.
    @Published var holdToAcknowledgeSeconds: String = ""
    /// Draft activity window, in whole minutes, as typed; a line may only land
    /// if there was input within this window.
    @Published var activeWithinMinutes: String = ""
    /// Whether the pill should follow the pointer while visible. Only
    /// meaningful with the Near Pointer anchor.
    @Published var followCursor: Bool = false
    /// The picker's display options; rebuilt when displays change.
    @Published var screens: [ScreenOption] = []
    /// The selected display, by picker key (`pointer`, `main`, `screen:<id>`).
    @Published var displayKey: String = ScreenResolver.pointerKey
    @Published var anchor: OverlayAnchor = .topCenter
    @Published var arrivalSound: ArrivalSound = .defaultValue
    @Published var hapticTap: Bool = true
    @Published var escalationEnabled: Bool = true
    @Published var escalateAfterSeconds: String = ""
    @Published var dimAllScreens: Bool = true
    /// The last week's noticing line, read from the attention log on show.
    @Published var statsLine: String = ""
    /// Whether the config file exists right now; drives the Reveal button
    /// and the "Created on Save." caption.
    @Published var fileExists: Bool
    let filePath: String
    private let onSave: (AnearConfig) -> Void
    private let onPreview: (String, AnearConfig, PreviewKind) -> Void
    private var screenObserver: NSObjectProtocol?

    init(
        filePath: String,
        fileExists: Bool,
        onSave: @escaping (AnearConfig) -> Void,
        onPreview: @escaping (String, AnearConfig, PreviewKind) -> Void
    ) {
        self.filePath = filePath
        self.fileExists = fileExists
        self.onSave = onSave
        self.onPreview = onPreview
        // A display plugged in or unplugged while the window is open must show
        // up in the picker without a reopen.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshScreens()
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    /// Loads a saved config and the stats line into the draft.
    func load(_ config: AnearConfig, stats: String) {
        text = LineDraft.render(config.lines)
        minMinutes = String(config.minIntervalMinutes)
        maxMinutes = String(config.maxIntervalMinutes)
        holdSeconds = String(config.holdSeconds)
        holdToAcknowledgeSeconds = String(config.holdToAcknowledgeSeconds)
        activeWithinMinutes = String(config.activeWithinMinutes)
        followCursor = config.followCursor
        anchor = config.placement.anchor
        arrivalSound = config.arrivalSound
        hapticTap = config.hapticTap
        escalationEnabled = config.escalationEnabled
        escalateAfterSeconds = String(config.escalateAfterSeconds)
        dimAllScreens = config.dimAllScreens
        statsLine = stats
        refreshScreens(selecting: config.placement.display)
    }

    /// Parses the draft into a config and hands it to the caller, which
    /// persists and closes the window. Unparseable number fields fall back to
    /// the product defaults; `ConfigStore.save` clamps anything invalid.
    func save() {
        onSave(draft())
    }

    /// Shows the last non-empty line of the current draft — the selected-ish,
    /// most recently meaningful row — through the full draft delivery, so the
    /// placement, arrival, and escalation settings can be tried before Save.
    /// No-op with no lines.
    func preview() {
        guard let last = LineDraft.parse(text).last else { return }
        onPreview(last.text, draft(), .line)
    }

    /// Opens the dim immediately with the same draft line, to test the
    /// escalation without waiting out the deadline.
    func previewDim() {
        guard let last = LineDraft.parse(text).last else { return }
        onPreview(last.text, draft(), .dim)
    }

    /// Plays the selected arrival sound, so the choice can be heard before Save.
    func playArrivalSound() {
        ArrivalCues.play(arrivalSound)
    }

    /// Reveals the config file in Finder. Only meaningful when the file
    /// exists (the button is disabled otherwise).
    func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: filePath)])
    }

    /// Rebuilds the display picker, keeping the current selection.
    func refreshScreens() {
        refreshScreens(selecting: selectedDisplay)
    }

    /// Rebuilds the display picker around `display`. A screen that is saved but
    /// not connected stays in the list — marked as such — because the persisted
    /// id is what brings the line back to that display when it returns.
    private func refreshScreens(selecting display: PlacementDisplay) {
        screens = ScreenResolver.options(including: display)
        displayKey = ScreenResolver.key(for: display)
    }

    private var selectedDisplay: PlacementDisplay {
        screens.first { $0.id == displayKey }?.display ?? .pointer
    }

    private func draft() -> AnearConfig {
        AnearConfig(
            lines: LineDraft.parse(text),
            minIntervalMinutes: Int(minMinutes) ?? 8,
            maxIntervalMinutes: Int(maxMinutes) ?? 20,
            followCursor: followCursor,
            holdSeconds: Int(holdSeconds) ?? Int(OverlayTiming.holdDuration),
            holdToAcknowledgeSeconds: Double(holdToAcknowledgeSeconds)
                ?? AnearConfig.defaultHoldToAcknowledgeSeconds,
            activeWithinMinutes: Int(activeWithinMinutes) ?? AnearConfig.defaultActiveWithinMinutes,
            placement: Placement(display: selectedDisplay, anchor: anchor),
            arrivalSound: arrivalSound,
            hapticTap: hapticTap,
            escalationEnabled: escalationEnabled,
            escalateAfterSeconds: Int(escalateAfterSeconds)
                ?? AnearConfig.defaultEscalateAfterSeconds,
            dimAllScreens: dimAllScreens
        )
    }
}

/// The config content: placement, arrival, escalation, interval and activity,
/// the line editor, the stats line, the config file path, and Preview /
/// Preview dim (left) / Save (right). The settings scroll; the buttons stay
/// pinned so Save is always reachable.
struct ConfigView: View {
    @ObservedObject var model: ConfigModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    placementSection
                    arrivalSection
                    acknowledgeSection
                    escalationSection
                    intervalSection
                    activitySection
                    holdSection
                    linesSection
                    statsSection
                    pathSection
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            buttonRow.padding(16)
        }
        .frame(minWidth: 440, minHeight: 460)
    }

    /// Where the line lands: display, anchor, and the legacy follow-cursor
    /// toggle, which only applies to the Near Pointer anchor.
    private var placementSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Placement")
                .font(.headline)
            HStack(spacing: 8) {
                Text("Display")
                Spacer(minLength: 8)
                Picker("", selection: $model.displayKey) {
                    ForEach(model.screens) { option in
                        Text(option.title).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 240)
            }
            HStack(spacing: 8) {
                Text("Anchor")
                Spacer(minLength: 8)
                Picker("", selection: $model.anchor) {
                    ForEach(OverlayAnchor.allCases, id: \.self) { anchor in
                        Text(anchor.title).tag(anchor)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 240)
            }
            Toggle("Follow cursor", isOn: $model.followCursor)
                .disabled(model.anchor != .nearPointer)
            Text("Each line lands in a slightly different spot on the anchor.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// The arrival cues: the rotating tint is not configurable, the sound and
    /// the haptic tap are.
    private var arrivalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Arrival")
                .font(.headline)
            HStack(spacing: 8) {
                Text("Sound")
                Spacer(minLength: 8)
                Picker("", selection: $model.arrivalSound) {
                    ForEach(ArrivalSound.allCases, id: \.self) { sound in
                        Text(sound.title).tag(sound)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: 200)
                Button("Play") { model.playArrivalSound() }
                    .disabled(model.arrivalSound == .none)
            }
            Toggle("Trackpad haptic tap", isOn: $model.hapticTap)
        }
    }

    /// How long the line must be held. The dim asks for twice this, and the
    /// wording says so: a reflex click is the habit the hold is breaking.
    private var acknowledgeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Acknowledge")
                .font(.headline)
            HStack(spacing: 6) {
                Text("Hold to acknowledge")
                TextField("10", text: $model.holdToAcknowledgeSeconds)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 56)
                Text("s (twice as long on the dim)")
            }
            Text("Clicking is not enough: hold the line until it lets go.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// What happens when the line is not clicked: the dim, its deadline, and
    /// whether it covers every screen.
    private var escalationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Escalation")
                .font(.headline)
            Toggle("Dim the screen if not acknowledged", isOn: $model.escalationEnabled)
            HStack(spacing: 6) {
                Text("Dim after")
                TextField("20", text: $model.escalateAfterSeconds)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 52)
                Text("seconds")
                Spacer(minLength: 8)
                Toggle("All screens", isOn: $model.dimAllScreens)
            }
            .disabled(!model.escalationEnabled)
            Text("Hold the card to let it go. It releases on its own after 60 seconds.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// “Every [min] to [max] minutes” — the sparse scheduler's interval.
    private var intervalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Interval")
                .font(.headline)
            HStack(spacing: 6) {
                Text("Every")
                TextField("8", text: $model.minMinutes)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 52)
                Text("to")
                TextField("20", text: $model.maxMinutes)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 52)
                Text("minutes")
            }
        }
    }

    /// How recently the user must have touched the machine. Idling past this
    /// window freezes the countdown and closes a waiting line quietly.
    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Activity")
                .font(.headline)
            HStack(spacing: 6) {
                Text("Only show if I've been active in the last")
                TextField("2", text: $model.activeWithinMinutes)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 52)
                Text("min")
            }
            Text("Lines stay silent while you are away; the wait freezes, never backs up.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// How long the pill holds before fading when escalation is off (with it on,
    /// the pill waits for a click instead).
    private var holdSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Hold")
                .font(.headline)
            HStack(spacing: 6) {
                Text("Show for")
                TextField("4", text: $model.holdSeconds)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 52)
                Text("seconds")
            }
            .disabled(model.escalationEnabled)
            Text("Only used when escalation is off.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var linesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Lines")
                .font(.headline)
            Text("One first-person line per row.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $model.text)
                .font(.system(size: 13))
                .frame(height: 150)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                )
        }
    }

    /// The last week's noticing line, read from the attention log.
    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Noticing")
                .font(.headline)
            Text(model.statsLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The absolute config file path, selectable for copying. Shown even
    /// before the file exists (Save creates it).
    private var pathSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Config file")
                .font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.filePath)
                    .font(.caption)
                    .monospaced()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Reveal") { model.reveal() }
                    .disabled(!model.fileExists)
            }
            if !model.fileExists {
                Text("Created on Save.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var buttonRow: some View {
        HStack {
            Button("Preview") { model.preview() }
            Button("Preview dim") { model.previewDim() }
            Spacer()
            Button("Save") { model.save() }
        }
    }
}
