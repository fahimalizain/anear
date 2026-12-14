import Foundation
import Testing

@testable import AnearCore

/// ConfigStore against a unique temp file per test — never the real
/// Application Support path.
struct ConfigStoreTests {
    /// Runs `body` with a store pointed at a unique temp config file,
    /// cleaning it up afterwards.
    private func withStore(_ body: (ConfigStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("anear.config.tests.\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("config.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try body(ConfigStore(fileURL: fileURL), fileURL)
    }

    @Test func missingFileLoadsStarterAndWritesNothing() throws {
        try withStore { store, fileURL in
            let config = store.load()

            #expect(config == AnearConfig())
            #expect(config.lines == StarterPack.lines)
            #expect(config.minIntervalMinutes == 8)
            #expect(config.maxIntervalMinutes == 20)
            #expect(config.followCursor == false)
            #expect(config.holdSeconds == 4)
            #expect(config.holdToAcknowledgeSeconds == 10)
            #expect(config.activeWithinMinutes == 2)
            #expect(config.placement == Placement(display: .pointer, anchor: .topCenter))
            #expect(config.arrivalSound == .glass)
            #expect(config.hapticTap == true)
            #expect(config.escalationEnabled == true)
            #expect(config.escalateAfterSeconds == 20)
            #expect(config.dimAllScreens == true)
            // Loading must not create the file.
            #expect(FileManager.default.fileExists(atPath: fileURL.path) == false)
        }
    }

    @Test func saveThenLoadRoundTripsConfig() throws {
        try withStore { store, fileURL in
            let config = AnearConfig(
                lines: [
                    Line(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, text: "A."),
                    Line(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, text: "B."),
                ],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                followCursor: true,
                holdSeconds: 7,
                holdToAcknowledgeSeconds: 2.5,
                activeWithinMinutes: 3,
                placement: Placement(
                    display: .screen(id: "9F0A7A3C-0000-4000-8000-00000000ABCD", name: "Studio"),
                    anchor: .bottomRight
                ),
                arrivalSound: .submarine,
                hapticTap: false,
                escalationEnabled: false,
                escalateAfterSeconds: 45,
                dimAllScreens: false
            )

            try store.save(config)

            #expect(FileManager.default.fileExists(atPath: fileURL.path))
            #expect(store.load() == config)
        }
    }

    @Test func saveClampsInvalidMinutes() throws {
        try withStore { store, _ in
            let invalid = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 0,
                maxIntervalMinutes: -5
            )

            try store.save(invalid)
            let loaded = store.load()

            #expect(loaded.minIntervalMinutes == 1)
            #expect(loaded.maxIntervalMinutes == 1)  // never below min
        }
    }

    @Test func saveClampsInvalidHoldSeconds() throws {
        try withStore { store, _ in
            let invalid = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                holdSeconds: 0
            )

            try store.save(invalid)
            let loaded = store.load()

            #expect(loaded.holdSeconds == 1)
        }
    }

    @Test func saveClampsNegativeHoldSeconds() throws {
        try withStore { store, _ in
            let invalid = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                holdSeconds: -3
            )

            try store.save(invalid)
            let loaded = store.load()

            #expect(loaded.holdSeconds == 1)
        }
    }

    @Test func loadClampsInvalidMinutesInHandWrittenFile() throws {
        try withStore { store, fileURL in
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 0,
                  "maxIntervalMinutes" : 3
                }
                """
            try Data(json.utf8).write(to: fileURL)

            let loaded = store.load()

            #expect(loaded.minIntervalMinutes == 1)
            #expect(loaded.maxIntervalMinutes == 3)
        }
    }

    @Test func loadClampsInvalidHoldSecondsInHandWrittenFile() throws {
        try withStore { store, fileURL in
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 3,
                  "maxIntervalMinutes" : 7,
                  "holdSeconds" : 0
                }
                """
            try Data(json.utf8).write(to: fileURL)

            let loaded = store.load()

            #expect(loaded.holdSeconds == 1)
        }
    }

    @Test func loadsHandWrittenFileWithoutFollowCursorKey() throws {
        try withStore { store, fileURL in
            // Config files written before `followCursor` existed carry no
            // such key; they must still decode, keeping lines and minutes,
            // with followCursor defaulting to false.
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 3,
                  "maxIntervalMinutes" : 7
                }
                """
            try Data(json.utf8).write(to: fileURL)

            let loaded = store.load()

            #expect(loaded.followCursor == false)
            #expect(loaded.holdSeconds == 4)
            // The attention keys postdate every file on disk today; all of them
            // must default to the new behaviour instead of failing the decode.
            #expect(loaded.activeWithinMinutes == 2)
            #expect(loaded.holdToAcknowledgeSeconds == 10)
            #expect(loaded.placement == Placement(display: .pointer, anchor: .topCenter))
            #expect(loaded.arrivalSound == .glass)
            #expect(loaded.hapticTap)
            #expect(loaded.escalationEnabled)
            #expect(loaded.escalateAfterSeconds == 20)
            #expect(loaded.dimAllScreens)
            #expect(
                loaded.lines
                    == [
                        Line(
                            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                            text: "hi"
                        )
                    ]
            )
            #expect(loaded.minIntervalMinutes == 3)
            #expect(loaded.maxIntervalMinutes == 7)
        }
    }

    @Test func loadsHandWrittenFileWithoutHoldSecondsKey() throws {
        try withStore { store, fileURL in
            // Config files written before `holdSeconds` existed carry no
            // such key; they must still decode, keeping lines and minutes,
            // with holdSeconds defaulting to OverlayTiming.holdDuration (4).
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 3,
                  "maxIntervalMinutes" : 7,
                  "followCursor" : true
                }
                """
            try Data(json.utf8).write(to: fileURL)

            let loaded = store.load()

            #expect(loaded.holdSeconds == 4)
            #expect(loaded.followCursor == true)
            #expect(loaded.minIntervalMinutes == 3)
            #expect(loaded.maxIntervalMinutes == 7)
            #expect(loaded.lines.count == 1)
        }
    }

    @Test func corruptFileLoadsStarterAndDefaults() throws {
        try withStore { store, fileURL in
            try Data("definitely not JSON".utf8).write(to: fileURL)

            #expect(store.load() == AnearConfig())
        }
    }

    @Test func saveAllowsEmptyLinesAndLoadRestoresStarter() throws {
        try withStore { store, fileURL in
            let empty = AnearConfig(lines: [], minIntervalMinutes: 8, maxIntervalMinutes: 20)
            try store.save(empty)

            // The file really contains `[]`, not the starter pack.
            let saved = try JSONDecoder().decode(
                AnearConfig.self,
                from: Data(contentsOf: fileURL)
            )
            #expect(saved.lines.isEmpty)

            // The next load restores the starter pack.
            let loaded = store.load()
            #expect(loaded.lines == StarterPack.lines)
            #expect(loaded.minIntervalMinutes == 8)
            #expect(loaded.maxIntervalMinutes == 20)
        }
    }

    @Test func defaultFileURLSitsUnderApplicationSupport() {
        let url = ConfigStore.defaultFileURL()
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!

        #expect(url.lastPathComponent == "config.json")
        #expect(url.deletingLastPathComponent().lastPathComponent == "Anear")
        let expected =
            appSupport
            .appendingPathComponent("Anear", isDirectory: true)
            .appendingPathComponent("config.json")
        #expect(url.path == expected.path)
        #expect(url.deletingLastPathComponent().deletingLastPathComponent() == appSupport)
    }

    @Test func saveClampsInvalidHoldToAcknowledgeSeconds() throws {
        try withStore { store, _ in
            let tooShort = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                holdToAcknowledgeSeconds: 0.1
            )
            let tooLong = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                holdToAcknowledgeSeconds: 40
            )

            try store.save(tooShort)
            #expect(store.load().holdToAcknowledgeSeconds == 0.5)

            try store.save(tooLong)
            #expect(store.load().holdToAcknowledgeSeconds == 30)
        }
    }

    @Test func saveClampsInvalidActiveWithinMinutes() throws {
        try withStore { store, _ in
            let invalid = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                activeWithinMinutes: 0
            )

            try store.save(invalid)

            #expect(store.load().activeWithinMinutes == 1)
        }
    }

    @Test func saveClampsInvalidEscalateAfterSeconds() throws {
        try withStore { store, _ in
            let invalid = AnearConfig(
                lines: [Line(text: "x")],
                minIntervalMinutes: 5,
                maxIntervalMinutes: 30,
                escalateAfterSeconds: 1
            )

            try store.save(invalid)

            #expect(store.load().escalateAfterSeconds == 5)
        }
    }

    @Test func unknownEnumRawValuesDecodeAsDefaults() throws {
        try withStore { store, fileURL in
            // A config written by a newer Anear (or hand-edited badly) must not
            // fail the whole decode: each enum falls back to its default.
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 3,
                  "maxIntervalMinutes" : 7,
                  "placementAnchor" : "ceiling",
                  "placementDisplay" : "projector",
                  "arrivalSound" : "klaxon"
                }
                """
            try Data(json.utf8).write(to: fileURL)

            let loaded = store.load()

            #expect(loaded.placement.anchor == .topCenter)
            #expect(loaded.placement.display == .pointer)
            #expect(loaded.arrivalSound == .glass)
            #expect(loaded.lines.count == 1)
        }
    }

    @Test func screenPlacementWithoutAnIDFallsBackToPointer() throws {
        try withStore { store, fileURL in
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 3,
                  "maxIntervalMinutes" : 7,
                  "placementDisplay" : "screen",
                  "placementDisplayName" : "Ghost"
                }
                """
            try Data(json.utf8).write(to: fileURL)

            #expect(store.load().placement.display == .pointer)
        }
    }

    @Test func saveWritesEveryNewKeySoOldFilesUpgrade() throws {
        try withStore { store, fileURL in
            let json = """
                {
                  "lines" : [
                    {
                      "id" : "11111111-1111-1111-1111-111111111111",
                      "text" : "hi"
                    }
                  ],
                  "minIntervalMinutes" : 3,
                  "maxIntervalMinutes" : 7
                }
                """
            try Data(json.utf8).write(to: fileURL)

            try store.save(store.load())

            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL))
            let dictionary = try #require(object as? [String: Any])
            let keys = Set(dictionary.keys)
            #expect(
                keys.isSuperset(
                    of: [
                        "activeWithinMinutes",
                        "holdToAcknowledgeSeconds",
                        "placementAnchor",
                        "placementDisplay",
                        "arrivalSound",
                        "hapticTap",
                        "escalationEnabled",
                        "escalateAfterSeconds",
                        "dimAllScreens",
                    ]
                )
            )
            // A pointer placement writes no screen id or name.
            #expect(!keys.contains("placementDisplayID"))
            #expect(!keys.contains("placementDisplayName"))
        }
    }
}
