import Foundation

/// The clock rules for one delivered line: how long the pill waits for an
/// acknowledgement before the dim takes over, and how long the dim may stay up
/// before it lets go on its own. Pure — `now` is injected and nothing here runs
/// a timer.
public struct AttentionTimeline: Equatable, Sendable {
    /// The hard safety cap on the dim. Long enough to pull attention, short
    /// enough that a walk to the kitchen cannot come back to a trapped screen.
    public static let safetyCapSeconds: TimeInterval = 60

    public let shownAt: Date
    public let escalationEnabled: Bool
    public let escalateAfterSeconds: TimeInterval

    public init(shownAt: Date, escalationEnabled: Bool, escalateAfterSeconds: TimeInterval) {
        self.shownAt = shownAt
        self.escalationEnabled = escalationEnabled
        self.escalateAfterSeconds = escalateAfterSeconds
    }

    /// When the dim takes over, or `nil` when escalation is off — the pill then
    /// just holds and fades, the old behaviour.
    public var escalateAt: Date? {
        guard escalationEnabled else { return nil }
        return shownAt.addingTimeInterval(escalateAfterSeconds)
    }

    /// The deadline instant itself already counts, the same strictness as
    /// `PauseState.refreshed` and `CaptureHold`.
    public func shouldEscalate(at now: Date) -> Bool {
        guard let escalateAt else { return false }
        return now >= escalateAt
    }

    public func releaseDeadline(escalatedAt: Date) -> Date {
        escalatedAt.addingTimeInterval(Self.safetyCapSeconds)
    }

    public func shouldReleaseDim(at now: Date, escalatedAt: Date) -> Bool {
        now >= releaseDeadline(escalatedAt: escalatedAt)
    }
}

/// The decisions the delivery loop makes about a line that is waiting to be
/// acknowledged. Pure: the app feeds in presence, whether a press is in flight,
/// and the clock, and gets back what to do, so the rules are testable without a
/// timer or a screen.
public enum AttentionPolicy {
    public enum Decision: Equatable, Sendable {
        /// Keep waiting for the press.
        case wait
        /// The wait is over and the human is still there: dim.
        case escalate
        /// The deadline has arrived, but a press is in flight. Let the hold
        /// finish: cutting a line out from under the one user who is answering
        /// it is the one thing this feature must never do.
        case deferToHold
        /// Nobody is at the machine: close the line as `.away`.
        case away
    }

    /// Whether the dim's safety cap may let go.
    public enum DimRelease: Equatable, Sendable {
        case hold
        case release
    }

    /// One evaluation of a pending line.
    ///
    /// Presence outranks everything, including a press: a machine left alone
    /// must never wake up to a full-screen wash, whether presence was lost
    /// before the deadline or on the deadline itself. Otherwise a deadline that
    /// comes due while a press is in flight defers to the hold, so the release
    /// or the completion (not the clock) decides what happens next. Escalation
    /// being off leaves the decision at `.wait` forever — the pill's own
    /// hold-then-fade owns that.
    public static func decision(
        timeline: AttentionTimeline,
        isPresent: Bool,
        isPressing: Bool,
        at now: Date
    ) -> Decision {
        guard isPresent else { return .away }
        guard timeline.shouldEscalate(at: now) else { return .wait }
        return isPressing ? .deferToHold : .escalate
    }

    /// The same rule for the other deadline: the dim's safety cap waits for a
    /// press on the card to finish or be released, so a long acknowledgement
    /// cannot be pulled away at the last second.
    public static func dimRelease(
        timeline: AttentionTimeline,
        escalatedAt: Date,
        isPressing: Bool,
        at now: Date
    ) -> DimRelease {
        guard timeline.shouldReleaseDim(at: now, escalatedAt: escalatedAt) else {
            return .hold
        }
        return isPressing ? .hold : .release
    }

    /// The outcome for a line cut short by lost presence, before or after the
    /// dim. Deliberately not `.ignored`: nobody was there to notice it, so it
    /// must not count against the user in the stats.
    public static let awayOutcome: AttentionOutcome = .away
}
