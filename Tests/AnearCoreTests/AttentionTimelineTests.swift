import Foundation
import Testing

@testable import AnearCore

struct AttentionTimelineTests {
    private let shownAt = Date(timeIntervalSince1970: 1_700_000_000)

    private func timeline(enabled: Bool = true, after: TimeInterval = 20) -> AttentionTimeline {
        AttentionTimeline(
            shownAt: shownAt,
            escalationEnabled: enabled,
            escalateAfterSeconds: after
        )
    }

    @Test func escalateAtIsTheDeadlineWhenEnabled() {
        #expect(timeline().escalateAt == shownAt.addingTimeInterval(20))
    }

    @Test func escalationOffHasNoDeadlineAndNeverEscalates() {
        let off = timeline(enabled: false)

        #expect(off.escalateAt == nil)
        #expect(!off.shouldEscalate(at: shownAt.addingTimeInterval(10_000)))
    }

    @Test func theDeadlineInstantAlreadyEscalates() {
        let pending = timeline()

        #expect(!pending.shouldEscalate(at: shownAt.addingTimeInterval(19.999)))
        #expect(pending.shouldEscalate(at: shownAt.addingTimeInterval(20)))
    }

    @Test func safetyCapRunsFromTheEscalationInstant() {
        let pending = timeline()
        let escalatedAt = shownAt.addingTimeInterval(25)

        let deadline = pending.releaseDeadline(escalatedAt: escalatedAt)

        #expect(deadline == escalatedAt.addingTimeInterval(AttentionTimeline.safetyCapSeconds))
        #expect(
            !pending.shouldReleaseDim(
                at: escalatedAt.addingTimeInterval(59),
                escalatedAt: escalatedAt
            )
        )
        #expect(pending.shouldReleaseDim(at: deadline, escalatedAt: escalatedAt))
    }

    @Test func policySendsAnAbsentHumanHomeAtAnyPoint() {
        let pending = timeline()

        #expect(
            AttentionPolicy.decision(timeline: pending, isPresent: false, at: shownAt) == .away
        )
        #expect(
            AttentionPolicy.decision(
                timeline: pending,
                isPresent: false,
                at: shownAt.addingTimeInterval(30)
            ) == .away
        )
    }

    @Test func policyWaitsThenEscalatesOnlyWhenPresent() {
        let pending = timeline()

        #expect(
            AttentionPolicy.decision(
                timeline: pending,
                isPresent: true,
                at: shownAt.addingTimeInterval(5)
            ) == .wait
        )
        #expect(
            AttentionPolicy.decision(
                timeline: pending,
                isPresent: true,
                at: shownAt.addingTimeInterval(20)
            ) == .escalate
        )
    }

    @Test func policyKeepsWaitingWhenEscalationIsOff() {
        let off = timeline(enabled: false)

        #expect(
            AttentionPolicy.decision(
                timeline: off,
                isPresent: true,
                at: shownAt.addingTimeInterval(100)
            ) == .wait
        )
    }

    @Test func awayIsItsOwnOutcomeAndNeverNoticed() {
        #expect(AttentionPolicy.awayOutcome == .away)
        #expect(!AttentionPolicy.awayOutcome.isNoticed)
    }
}
