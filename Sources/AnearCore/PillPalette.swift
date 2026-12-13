import Foundation

/// One pill tint. Components are 0–1 sRGB values so the palette stays pure and
/// testable; the app turns them into a `Color`.
public struct PillAccent: Sendable, Equatable, Hashable {
    public let name: String
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(name: String, red: Double, green: Double, blue: Double) {
        self.name = name
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// The curated arrival tints. A line rotates through them and never repeats the
/// previous tint, so two shows in a row cannot look identical — the same look
/// every time is exactly what the eye learns to skip.
public enum PillPalette {
    /// Used if the palette were ever empty, and the first entry of it.
    public static let fallback = PillAccent(name: "amber", red: 0.98, green: 0.72, blue: 0.24)

    public static let accents: [PillAccent] = [
        fallback,
        PillAccent(name: "coral", red: 0.98, green: 0.45, blue: 0.36),
        PillAccent(name: "mint", red: 0.36, green: 0.86, blue: 0.66),
        PillAccent(name: "sky", red: 0.38, green: 0.70, blue: 0.98),
        PillAccent(name: "lilac", red: 0.72, green: 0.60, blue: 0.98),
        PillAccent(name: "rose", red: 0.96, green: 0.52, blue: 0.74),
    ]

    /// The next tint, never the one just shown. Falls back to the whole palette
    /// when `previous` is not in it, so a stale value cannot pin one tint.
    public static func next<R: RandomNumberGenerator>(
        excluding previous: PillAccent?,
        using generator: inout R
    ) -> PillAccent {
        let pool = accents.filter { $0 != previous }
        return (pool.isEmpty ? accents : pool).randomElement(using: &generator) ?? fallback
    }

    /// A small alternating lean for the arrival, so consecutive lines also
    /// differ in how they land. Degrees; well under two, a hint rather than a
    /// spin.
    public static func arrivalTilt(for accent: PillAccent) -> Double {
        guard let index = accents.firstIndex(of: accent) else { return 0 }
        return index.isMultiple(of: 2) ? 1.4 : -1.4
    }
}
