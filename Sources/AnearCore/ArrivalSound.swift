import Foundation

/// The optional arrival sound: one of the macOS system sounds by name, or none.
/// Raw values are the `NSSound` names, persisted in `config.json` — treat them
/// as a wire format, since renaming a case would strand a saved choice.
public enum ArrivalSound: String, CaseIterable, Codable, Sendable, Hashable {
    case none
    case glass
    case ping
    case pop
    case purr
    case submarine
    case tink

    /// Soft but distinct: audible across a room without being a klaxon.
    public static let defaultValue: ArrivalSound = .glass

    public var title: String {
        switch self {
        case .none: return "None"
        case .glass: return "Glass"
        case .ping: return "Ping"
        case .pop: return "Pop"
        case .purr: return "Purr"
        case .submarine: return "Submarine"
        case .tink: return "Tink"
        }
    }

    /// The `NSSound` name, or `nil` for `.none`. Capitalized because the
    /// system sounds are named in sentence case.
    public var systemName: String? {
        self == .none ? nil : rawValue.capitalized
    }

    /// An unknown raw value reads as the default sound rather than failing the
    /// whole config decode.
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ArrivalSound(rawValue: raw) ?? .defaultValue
    }
}
