import Foundation
import Testing

@testable import AnearCore

struct AttentionLogTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func entry(
        daysAgo: Double,
        outcome: AttentionOutcome,
        ack: TimeInterval? = nil
    ) -> AttentionEntry {
        AttentionEntry(
            at: now.addingTimeInterval(-daysAgo * 86_400),
            outcome: outcome,
            secondsToAcknowledge: ack
        )
    }

    @Test func appendKeepsTheNewestEntriesWithinTheCap() {
        var log = AttentionLog()
        let total = AttentionLog.maxEntries + 5
        for index in 0..<total {
            log.append(
                AttentionEntry(at: now.addingTimeInterval(Double(index)), outcome: .ignored)
            )
        }

        #expect(log.entries.count == AttentionLog.maxEntries)
        #expect(log.entries.first?.at == now.addingTimeInterval(5))
        #expect(log.entries.last?.at == now.addingTimeInterval(Double(total - 1)))
    }

    @Test func initTrimsStoredEntriesToTheCap() {
        let stored = (0..<(AttentionLog.maxEntries + 3)).map {
            AttentionEntry(at: now.addingTimeInterval(Double($0)), outcome: .ignored)
        }

        let log = AttentionLog(entries: stored)

        #expect(log.entries.count == AttentionLog.maxEntries)
        #expect(log.entries.first?.at == now.addingTimeInterval(3))
    }

    @Test func summaryCountsOutcomesAndMedianAck() {
        let log = AttentionLog(entries: [
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 3),
            entry(daysAgo: 2, outcome: .acknowledgedInPill, ack: 6),
            entry(daysAgo: 3, outcome: .acknowledgedAfterDim, ack: 24),
            entry(daysAgo: 4, outcome: .ignored),
            entry(daysAgo: 5, outcome: .interrupted),
        ])

        let summary = log.summary(now: now)

        #expect(summary.shown == 5)
        #expect(summary.noticedInPill == 2)
        #expect(summary.noticedAfterDim == 1)
        #expect(summary.noticed == 3)
        #expect(summary.ignored == 1)
        #expect(summary.interrupted == 1)
        #expect(summary.away == 0)
        #expect(summary.noticedPercent == 60)
        #expect(summary.pillPercent == 40)
        #expect(summary.dimPercent == 20)
        #expect(summary.medianSecondsToAcknowledge == 6)
        #expect(summary.statusLine == "Noticed 3 of 5 this week")
    }

    @Test func medianAveragesTheMiddleTwo() {
        let log = AttentionLog(entries: [
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 2),
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 4),
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 10),
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 20),
        ])

        #expect(log.summary(now: now).medianSecondsToAcknowledge == 7)
    }

    @Test func awayEntriesAreLeftOutOfTheNoticedCounts() {
        let log = AttentionLog(entries: [
            entry(daysAgo: 1, outcome: .away),
            entry(daysAgo: 1, outcome: .away),
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 5),
        ])

        let summary = log.summary(now: now)

        #expect(summary.shown == 1)
        #expect(summary.away == 2)
        #expect(summary.noticed == 1)
        #expect(summary.noticedPercent == 100)
        #expect(summary.statusLine == "Noticed 1 of 1 this week")
    }

    @Test func entriesOlderThanTheWindowAreExcluded() {
        let log = AttentionLog(entries: [
            entry(daysAgo: 0.5, outcome: .acknowledgedInPill, ack: 4),
            entry(daysAgo: 8, outcome: .acknowledgedInPill, ack: 4),
        ])

        #expect(log.recent(now: now).count == 1)
        #expect(log.summary(now: now).shown == 1)
    }

    @Test func entriesAfterNowAreLeftOut() {
        let log = AttentionLog(entries: [
            AttentionEntry(at: now.addingTimeInterval(60), outcome: .acknowledgedInPill)
        ])

        #expect(log.summary(now: now).shown == 0)
    }

    @Test func emptySummarySaysNothingYet() {
        let summary = AttentionLog().summary(now: now)

        #expect(summary.shown == 0)
        #expect(summary.noticedPercent == 0)
        #expect(summary.statusLine == "Nothing noticed yet")
        #expect(summary.detailLine == "No lines seen in the last 7 days.")
    }

    @Test func detailLineNamesTheDimTheMedianAndTheAway() {
        let log = AttentionLog(entries: [
            entry(daysAgo: 1, outcome: .acknowledgedInPill, ack: 6),
            entry(daysAgo: 1, outcome: .acknowledgedAfterDim, ack: 24),
            entry(daysAgo: 1, outcome: .away),
        ])

        let detail = log.summary(now: now).detailLine

        #expect(detail.contains("50% noticed in the pill"))
        #expect(detail.contains("50% needed the dim"))
        #expect(detail.contains("median 15s to notice"))
        #expect(detail.contains("1 away"))
    }

    @Test func unknownOutcomeDecodesAsIgnored() throws {
        let json = """
            {
              "at" : "2026-01-01T00:00:00Z",
              "outcome" : "teleported"
            }
            """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let entry = try decoder.decode(AttentionEntry.self, from: Data(json.utf8))

        #expect(entry.outcome == .ignored)
        #expect(entry.secondsToAcknowledge == nil)
    }

    @Test func logDecodesWithoutAnEntriesKey() throws {
        let json = """
            { "version" : 1 }
            """

        let log = try JSONDecoder().decode(AttentionLog.self, from: Data(json.utf8))

        #expect(log.entries.isEmpty)
    }
}
