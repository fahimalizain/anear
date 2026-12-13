import Foundation

/// How one delivered line ended.
public enum AttentionOutcome: String, CaseIterable, Codable, Sendable {
    /// Held on the pill until it let go.
    case acknowledgedInPill
    /// Held on the dim's card, after the pill gave up waiting.
    case acknowledgedAfterDim
    /// The dim ran into its safety cap and let go with nobody answering.
    case ignored
    /// Presence went away before the line was answered, so it was closed
    /// quietly. Not the user's failure: it is left out of the stats.
    case away
    /// A pause or a screen capture cut the line short.
    case interrupted

    public static let defaultValue: AttentionOutcome = .ignored

    /// True for the two endings where the user actually answered the line.
    public var isNoticed: Bool {
        self == .acknowledgedInPill || self == .acknowledgedAfterDim
    }

    /// An unknown raw value — a log written by a newer Anear, say — reads as
    /// ignored rather than failing the whole file, which would wipe the history.
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = AttentionOutcome(rawValue: raw) ?? .defaultValue
    }
}

/// One outcome as the overlay reports it, before it is stamped with a time and
/// put in the log.
public struct AttentionRecord: Equatable, Sendable {
    public var outcome: AttentionOutcome
    /// Seconds from show to the completed hold; `nil` when nobody answered.
    public var secondsToAcknowledge: TimeInterval?

    public init(outcome: AttentionOutcome, secondsToAcknowledge: TimeInterval? = nil) {
        self.outcome = outcome
        self.secondsToAcknowledge = secondsToAcknowledge
    }
}

/// One delivered line in the log.
public struct AttentionEntry: Codable, Equatable, Sendable {
    public var at: Date
    public var outcome: AttentionOutcome
    public var secondsToAcknowledge: TimeInterval?

    public init(at: Date, outcome: AttentionOutcome, secondsToAcknowledge: TimeInterval? = nil) {
        self.at = at
        self.outcome = outcome
        self.secondsToAcknowledge = secondsToAcknowledge
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try container.decode(Date.self, forKey: .at)
        outcome =
            try container.decodeIfPresent(AttentionOutcome.self, forKey: .outcome)
            ?? .defaultValue
        secondsToAcknowledge = try container.decodeIfPresent(
            TimeInterval.self,
            forKey: .secondsToAcknowledge
        )
    }
}

/// The bounded delivery log: newest last, capped at `maxEntries` so the file
/// never grows without a home. Pure and Codable; `AttentionStore` owns the
/// file.
public struct AttentionLog: Codable, Equatable, Sendable {
    public static let maxEntries = 500
    /// The stats window the menu and the Config window report on.
    public static let summaryWindowSeconds: TimeInterval = 7 * 24 * 60 * 60

    public private(set) var entries: [AttentionEntry]

    public init(entries: [AttentionEntry] = []) {
        self.entries = Array(entries.suffix(Self.maxEntries))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try container.decodeIfPresent([AttentionEntry].self, forKey: .entries) ?? []
        entries = Array(stored.suffix(Self.maxEntries))
    }

    /// Appends one outcome, dropping the oldest when the cap is reached.
    public mutating func append(_ entry: AttentionEntry) {
        entries.append(entry)
        let overflow = entries.count - Self.maxEntries
        if overflow > 0 {
            entries.removeFirst(overflow)
        }
    }

    /// The entries inside the last `window` seconds, ending at `now`. Entries
    /// dated after `now` — a clock that moved backwards — are left out rather
    /// than counted as recent.
    public func recent(now: Date, window: TimeInterval = summaryWindowSeconds) -> [AttentionEntry] {
        let cutoff = now.addingTimeInterval(-window)
        return entries.filter { $0.at >= cutoff && $0.at <= now }
    }

    public func summary(
        now: Date,
        window: TimeInterval = summaryWindowSeconds
    ) -> AttentionSummary {
        AttentionSummary(entries: recent(now: now, window: window))
    }
}

/// What the menu and the Config window say about the last week. `away` entries
/// are left out of `shown` entirely: a line nobody was there to see is not a
/// line that was ignored.
public struct AttentionSummary: Equatable, Sendable {
    public let shown: Int
    public let noticedInPill: Int
    public let noticedAfterDim: Int
    public let ignored: Int
    public let away: Int
    public let interrupted: Int
    public let medianSecondsToAcknowledge: TimeInterval?

    public init(entries: [AttentionEntry]) {
        let counted = entries.filter { $0.outcome != .away }
        shown = counted.count
        noticedInPill = counted.filter { $0.outcome == .acknowledgedInPill }.count
        noticedAfterDim = counted.filter { $0.outcome == .acknowledgedAfterDim }.count
        ignored = counted.filter { $0.outcome == .ignored }.count
        interrupted = counted.filter { $0.outcome == .interrupted }.count
        away = entries.count - counted.count

        let acks = counted.compactMap(\.secondsToAcknowledge).sorted()
        if acks.isEmpty {
            medianSecondsToAcknowledge = nil
        } else {
            let middle = acks.count / 2
            medianSecondsToAcknowledge =
                acks.count.isMultiple(of: 2)
                ? (acks[middle - 1] + acks[middle]) / 2
                : acks[middle]
        }
    }

    /// Noticed by either route: in the pill, or after the dim.
    public var noticed: Int {
        noticedInPill + noticedAfterDim
    }

    /// The share of shown lines that were answered at all.
    public var noticedPercent: Int {
        percent(noticed)
    }

    /// The share answered while the pill was still waiting.
    public var pillPercent: Int {
        percent(noticedInPill)
    }

    public var dimPercent: Int {
        percent(noticedAfterDim)
    }

    /// The status menu's one line.
    public var statusLine: String {
        guard shown > 0 else { return "Nothing noticed yet" }
        return "Noticed \(noticed) of \(shown) this week"
    }

    /// The Config window's short stats line.
    public var detailLine: String {
        guard shown > 0 else { return "No lines seen in the last 7 days." }
        var parts = ["\(pillPercent)% noticed in the pill"]
        if noticedAfterDim > 0 {
            parts.append("\(dimPercent)% needed the dim")
        }
        if let medianSecondsToAcknowledge {
            parts.append("median \(Int(medianSecondsToAcknowledge.rounded()))s to notice")
        }
        if away > 0 {
            parts.append("\(away) away")
        }
        return parts.joined(separator: " · ")
    }

    private func percent(_ part: Int) -> Int {
        guard shown > 0 else { return 0 }
        return Int((Double(part) / Double(shown) * 100).rounded())
    }
}
