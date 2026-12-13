import Testing

@testable import AnearCore

struct PillPaletteTests {
    @Test func paletteIsNotEmptyAndComponentsAreInRange() {
        #expect(!PillPalette.accents.isEmpty)
        for accent in PillPalette.accents {
            #expect((0...1).contains(accent.red))
            #expect((0...1).contains(accent.green))
            #expect((0...1).contains(accent.blue))
            #expect(!accent.name.isEmpty)
        }
    }

    @Test func nextNeverRepeatsThePreviousAccent() {
        var generator = SeededGenerator(seed: 5)
        var previous: PillAccent? = PillPalette.accents[0]

        for _ in 0..<200 {
            let next = PillPalette.next(excluding: previous, using: &generator)
            #expect(next != previous)
            #expect(PillPalette.accents.contains(next))
            previous = next
        }
    }

    @Test func nextWithNoPreviousStaysInThePalette() {
        var generator = SeededGenerator(seed: 9)
        for _ in 0..<50 {
            let next = PillPalette.next(excluding: nil, using: &generator)
            #expect(PillPalette.accents.contains(next))
        }
    }

    @Test func arrivalTiltIsSmallAndAlternates() {
        for (index, accent) in PillPalette.accents.enumerated() {
            let tilt = PillPalette.arrivalTilt(for: accent)
            #expect(abs(tilt) <= 2)
            guard index + 1 < PillPalette.accents.count else { continue }
            #expect(tilt != PillPalette.arrivalTilt(for: PillPalette.accents[index + 1]))
        }
    }

    @Test func unknownAccentHasNoTilt() {
        let stranger = PillAccent(name: "unknown", red: 0, green: 0, blue: 0)

        #expect(PillPalette.arrivalTilt(for: stranger) == 0)
    }

    @Test func unknownPreviousFallsBackToTheWholePalette() {
        var generator = SeededGenerator(seed: 2)
        let stranger = PillAccent(name: "unknown", red: 0, green: 0, blue: 0)

        let next = PillPalette.next(excluding: stranger, using: &generator)

        #expect(PillPalette.accents.contains(next))
    }
}

/// A deterministic generator for tests: the same seed gives the same stream.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed | 1
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
