import Foundation
import Testing

@testable import AnearCore

/// AttentionStore against a unique temp file per test — never the real
/// Application Support path.
struct AttentionStoreTests {
    /// Runs `body` with a store pointed at a unique temp log file, cleaning it
    /// up afterwards.
    private func withStore(_ body: (AttentionStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("anear.attention.tests.\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("attention.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try body(AttentionStore(fileURL: fileURL), fileURL)
    }

    private func entry(offset: TimeInterval, outcome: AttentionOutcome) -> AttentionEntry {
        AttentionEntry(
            at: Date(timeIntervalSince1970: 1_700_000_000 + offset),
            outcome: outcome,
            secondsToAcknowledge: outcome.isNoticed ? 3.5 : nil
        )
    }

    @Test func missingFileLoadsEmptyAndWritesNothing() throws {
        try withStore { store, fileURL in
            #expect(store.load().entries.isEmpty)
            #expect(FileManager.default.fileExists(atPath: fileURL.path) == false)
        }
    }

    @Test func saveThenLoadRoundTripsTheLog() throws {
        try withStore { store, fileURL in
            let log = AttentionLog(entries: [
                entry(offset: 0, outcome: .acknowledgedInPill),
                entry(offset: 60, outcome: .acknowledgedAfterDim),
                entry(offset: 120, outcome: .ignored),
                entry(offset: 180, outcome: .away),
                entry(offset: 240, outcome: .interrupted),
            ])

            try store.save(log)

            #expect(FileManager.default.fileExists(atPath: fileURL.path))
            #expect(store.load() == log)
        }
    }

    @Test func appendAddsOneEntryInOrder() throws {
        try withStore { store, _ in
            store.append(entry(offset: 0, outcome: .acknowledgedInPill))
            store.append(entry(offset: 60, outcome: .ignored))

            let loaded = store.load()

            #expect(loaded.entries.count == 2)
            #expect(loaded.entries.first?.outcome == .acknowledgedInPill)
            #expect(loaded.entries.last?.outcome == .ignored)
        }
    }

    @Test func appendKeepsTheLogBounded() throws {
        try withStore { store, _ in
            for index in 0..<(AttentionLog.maxEntries + 10) {
                store.append(entry(offset: TimeInterval(index), outcome: .ignored))
            }

            let loaded = store.load()

            #expect(loaded.entries.count == AttentionLog.maxEntries)
            #expect(loaded.entries.last?.at == Date(timeIntervalSince1970: 1_700_000_000 + 509))
        }
    }

    @Test func corruptFileLoadsEmpty() throws {
        try withStore { store, fileURL in
            try Data("definitely not JSON".utf8).write(to: fileURL)

            #expect(store.load().entries.isEmpty)
        }
    }

    @Test func handwrittenFileWithoutEntriesLoadsEmpty() throws {
        try withStore { store, fileURL in
            try Data("{ \"entries\" : [] }".utf8).write(to: fileURL)

            #expect(store.load().entries.isEmpty)
        }
    }

    @Test func defaultFileURLSitsUnderApplicationSupport() {
        let url = AttentionStore.defaultFileURL()
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!

        #expect(url.lastPathComponent == "attention.json")
        #expect(url.deletingLastPathComponent().lastPathComponent == "Anear")
        let expected =
            appSupport
            .appendingPathComponent("Anear", isDirectory: true)
            .appendingPathComponent("attention.json")
        #expect(url.path == expected.path)
    }
}
