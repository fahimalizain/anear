import Foundation

/// The user-editable Anear configuration: the ambient lines, the sparse
/// scheduler's interval bounds in minutes and activity window, where and how a
/// line arrives, and what happens when it is not acknowledged. Persisted as
/// pretty-printed JSON at `~/Library/Application Support/Anear/config.json`
/// (see `ConfigStore`). The pause and login-item flags are runtime state and
/// deliberately live in UserDefaults, not here.
public struct AnearConfig: Sendable, Equatable, Codable {
    public var lines: [Line]
    public var minIntervalMinutes: Int
    public var maxIntervalMinutes: Int
    /// Whether the pill tracks the pointer while visible. Only meaningful with
    /// the `.nearPointer` anchor; every other anchor pins the pill in place.
    public var followCursor: Bool
    /// Integer seconds the pill stays fully visible before the fade begins when
    /// escalation is off. With escalation on, the pill instead waits for a
    /// press-and-hold. The fade duration is a product constant
    /// (`OverlayTiming.fadeDuration`) and is not part of this field.
    public var holdSeconds: Int
    /// Seconds the mouse button must be held down to acknowledge a line. The
    /// dim asks for twice this. Clicking alone is deliberately not enough: a
    /// reflex click is the habit the hold is meant to break.
    public var holdToAcknowledgeSeconds: Double
    /// How recently the user must have touched the machine for a line to land.
    /// Idling past this window freezes the countdown and closes a waiting line
    /// as `.away`, so an overnight Mac never nags an empty chair.
    public var activeWithinMinutes: Int
    /// Which display and which anchor on it.
    public var placement: Placement
    /// The system sound played at arrival, or `.none`.
    public var arrivalSound: ArrivalSound
    /// A trackpad tap at arrival; harmless on a Mac without one.
    public var hapticTap: Bool
    /// Whether an unacknowledged line escalates to the dim.
    public var escalationEnabled: Bool
    /// Seconds the pill waits for a hold before the dim takes over.
    public var escalateAfterSeconds: Int
    /// Dim every screen, or only the display the line landed on.
    public var dimAllScreens: Bool

    public init(
        lines: [Line] = StarterPack.lines,
        minIntervalMinutes: Int = 8,
        maxIntervalMinutes: Int = 20,
        followCursor: Bool = false,
        holdSeconds: Int = Int(OverlayTiming.holdDuration),
        holdToAcknowledgeSeconds: Double = 10,
        activeWithinMinutes: Int = 2,
        placement: Placement = Placement(),
        arrivalSound: ArrivalSound = .defaultValue,
        hapticTap: Bool = true,
        escalationEnabled: Bool = true,
        escalateAfterSeconds: Int = 20,
        dimAllScreens: Bool = true
    ) {
        self.lines = lines
        self.minIntervalMinutes = minIntervalMinutes
        self.maxIntervalMinutes = maxIntervalMinutes
        self.followCursor = followCursor
        self.holdSeconds = holdSeconds
        self.holdToAcknowledgeSeconds = holdToAcknowledgeSeconds
        self.activeWithinMinutes = activeWithinMinutes
        self.placement = placement
        self.arrivalSound = arrivalSound
        self.hapticTap = hapticTap
        self.escalationEnabled = escalationEnabled
        self.escalateAfterSeconds = escalateAfterSeconds
        self.dimAllScreens = dimAllScreens
    }

    /// Config files written by older Anear versions predate most of these keys.
    /// A missing key must decode to a safe default — the new attention
    /// behaviour — rather than fail the whole decode, which would otherwise
    /// silently discard the user's lines and interval for the starter pack. The
    /// enum-typed keys additionally read an unknown raw value as their default.
    /// `encode(to:)` always writes every key.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lines = try container.decode([Line].self, forKey: .lines)
        minIntervalMinutes = try container.decode(Int.self, forKey: .minIntervalMinutes)
        maxIntervalMinutes = try container.decode(Int.self, forKey: .maxIntervalMinutes)
        followCursor = try container.decodeIfPresent(Bool.self, forKey: .followCursor) ?? false
        holdSeconds =
            try container.decodeIfPresent(Int.self, forKey: .holdSeconds)
            ?? Int(OverlayTiming.holdDuration)
        holdToAcknowledgeSeconds =
            try container.decodeIfPresent(Double.self, forKey: .holdToAcknowledgeSeconds)
            ?? AnearConfig.defaultHoldToAcknowledgeSeconds
        activeWithinMinutes =
            try container.decodeIfPresent(Int.self, forKey: .activeWithinMinutes)
            ?? AnearConfig.defaultActiveWithinMinutes
        let anchor =
            try container.decodeIfPresent(OverlayAnchor.self, forKey: .placementAnchor)
            ?? .defaultValue
        placement = Placement(display: Self.display(from: container), anchor: anchor)
        arrivalSound =
            try container.decodeIfPresent(ArrivalSound.self, forKey: .arrivalSound)
            ?? .defaultValue
        hapticTap = try container.decodeIfPresent(Bool.self, forKey: .hapticTap) ?? true
        escalationEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .escalationEnabled) ?? true
        escalateAfterSeconds =
            try container.decodeIfPresent(Int.self, forKey: .escalateAfterSeconds)
            ?? AnearConfig.defaultEscalateAfterSeconds
        dimAllScreens = try container.decodeIfPresent(Bool.self, forKey: .dimAllScreens) ?? true
    }

    /// Written by hand, not synthesized, because the display choice is one
    /// value flattened into three keys. Every key is always written.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(lines, forKey: .lines)
        try container.encode(minIntervalMinutes, forKey: .minIntervalMinutes)
        try container.encode(maxIntervalMinutes, forKey: .maxIntervalMinutes)
        try container.encode(followCursor, forKey: .followCursor)
        try container.encode(holdSeconds, forKey: .holdSeconds)
        try container.encode(holdToAcknowledgeSeconds, forKey: .holdToAcknowledgeSeconds)
        try container.encode(activeWithinMinutes, forKey: .activeWithinMinutes)
        try container.encode(placement.anchor, forKey: .placementAnchor)
        try container.encode(placement.display.kindValue, forKey: .placementDisplay)
        if case .screen(let id, let name) = placement.display {
            try container.encode(id, forKey: .placementDisplayID)
            try container.encode(name, forKey: .placementDisplayName)
        }
        try container.encode(arrivalSound, forKey: .arrivalSound)
        try container.encode(hapticTap, forKey: .hapticTap)
        try container.encode(escalationEnabled, forKey: .escalationEnabled)
        try container.encode(escalateAfterSeconds, forKey: .escalateAfterSeconds)
        try container.encode(dimAllScreens, forKey: .dimAllScreens)
    }

    /// Clamps the numbers so the app is always sane: `min` is at least 1 and
    /// `max` is never below `min`, `holdSeconds` is at least 1 so the pill is
    /// never spawned invisible, `activeWithinMinutes` is at least 1 (a zero
    /// window would read every moment as away), and `escalateAfterSeconds` is
    /// at least 5 so the dim cannot pounce. `holdToAcknowledgeSeconds` is held
    /// to 0.5…30: under half a second is a click in disguise, and the dim then
    /// asks for twice whatever the pill asks. A specific display with no id
    /// falls back to the pointer's screen. Applied on both load and save. Empty
    /// `lines` is *not* touched here: saving an empty list is allowed (the next
    /// load restores the starter pack).
    public mutating func validate() {
        minIntervalMinutes = max(1, minIntervalMinutes)
        maxIntervalMinutes = max(minIntervalMinutes, maxIntervalMinutes)
        holdSeconds = max(1, holdSeconds)
        holdToAcknowledgeSeconds = min(30, max(0.5, holdToAcknowledgeSeconds))
        activeWithinMinutes = max(1, activeWithinMinutes)
        escalateAfterSeconds = max(5, escalateAfterSeconds)
        if case .screen(let id, _) = placement.display, id.isEmpty {
            placement.display = .pointer
        }
    }

    public static let defaultActiveWithinMinutes = 2
    public static let defaultEscalateAfterSeconds = 20
    public static let defaultHoldToAcknowledgeSeconds: Double = 10

    /// Declared by hand because both `init(from:)` and `encode(to:)` are, so
    /// the compiler would not synthesize the key set.
    private enum CodingKeys: String, CodingKey {
        case lines
        case minIntervalMinutes
        case maxIntervalMinutes
        case followCursor
        case holdSeconds
        case holdToAcknowledgeSeconds
        case activeWithinMinutes
        case placementAnchor
        case placementDisplay
        case placementDisplayID
        case placementDisplayName
        case arrivalSound
        case hapticTap
        case escalationEnabled
        case escalateAfterSeconds
        case dimAllScreens
    }

    public var minIntervalSeconds: TimeInterval {
        TimeInterval(minIntervalMinutes * 60)
    }

    public var maxIntervalSeconds: TimeInterval {
        TimeInterval(maxIntervalMinutes * 60)
    }

    /// The pill stays fully visible for this long before the fade begins.
    public var holdDuration: TimeInterval {
        TimeInterval(holdSeconds)
    }

    /// How long the pill must be held to acknowledge. The dim doubles it.
    public var holdToAcknowledgeDuration: TimeInterval {
        TimeInterval(holdToAcknowledgeSeconds)
    }

    /// How long without input counts as away.
    public var activeWithinDuration: TimeInterval {
        TimeInterval(activeWithinMinutes * 60)
    }

    /// How long the pill waits for a hold before the dim takes over.
    public var escalateAfterDuration: TimeInterval {
        TimeInterval(escalateAfterSeconds)
    }

    /// The display choice, which is flattened on disk.
    private static func display(from container: KeyedDecodingContainer<CodingKeys>)
        -> PlacementDisplay
    {
        guard let kind = try? container.decodeIfPresent(String.self, forKey: .placementDisplay)
        else { return .defaultValue }
        switch kind {
        case "main":
            return .main
        case "screen":
            // A screen with no id cannot be resolved later; the pointer's
            // screen is the documented fallback, so use it now.
            guard let id = try? container.decodeIfPresent(String.self, forKey: .placementDisplayID),
                !id.isEmpty
            else {
                return .defaultValue
            }
            let name = try? container.decodeIfPresent(String.self, forKey: .placementDisplayName)
            return .screen(id: id, name: name ?? "Display")
        default:
            return .defaultValue
        }
    }
}
