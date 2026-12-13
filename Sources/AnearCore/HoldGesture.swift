import Foundation

/// Which surface is asking for an acknowledgement. The dim is a full-screen
/// interruption, so it asks for twice the pill's hold: reading the line and
/// holding for a beat is the point, and a quick click should not count.
public enum HoldSurface: Equatable, Sendable {
    case pill
    case dim

    public var multiplier: Double {
        switch self {
        case .pill: return 1
        case .dim: return 2
        }
    }
}

/// A press-and-hold acknowledgement, as a value: `start` it on mouse-down, ask
/// `progress(at:)` while the button is held, and `isComplete(at:)` says when the
/// hold has lasted long enough. Releasing early or dragging off is the caller's
/// `cancel()`; nothing here reads a clock or runs a timer, so the same rules
/// drive the pill, the dim, and the tests.
public struct HoldGesture: Equatable, Sendable {
    /// A floor so a degenerate value can never divide by zero.
    public static let minimumSeconds: TimeInterval = 0.1

    public let requiredSeconds: TimeInterval
    /// When the press began, or `nil` when no press is in flight.
    public private(set) var startedAt: Date?

    public init(requiredSeconds: TimeInterval) {
        self.requiredSeconds = max(Self.minimumSeconds, requiredSeconds)
    }

    /// The duration for a surface: the configured base, doubled for the dim.
    public init(baseSeconds: TimeInterval, surface: HoldSurface) {
        self.init(requiredSeconds: baseSeconds * surface.multiplier)
    }

    public var isActive: Bool {
        startedAt != nil
    }

    /// Starts, or restarts, the hold at `now`.
    public mutating func start(at now: Date) {
        startedAt = now
    }

    /// Ends the press without an acknowledgement: progress reads zero again.
    public mutating func cancel() {
        startedAt = nil
    }

    /// 0…1 through the hold, zero when there is no press. The deadline instant
    /// itself counts, the same strictness as the rest of the app.
    public func progress(at now: Date) -> Double {
        guard let startedAt else { return 0 }
        let elapsed = now.timeIntervalSince(startedAt)
        guard elapsed > 0 else { return 0 }
        return min(1, elapsed / requiredSeconds)
    }

    public func isComplete(at now: Date) -> Bool {
        progress(at: now) >= 1
    }
}
