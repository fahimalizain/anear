import Foundation

/// Which display a line is delivered on. `.screen` carries the display's
/// `CGDisplayCreateUUIDFromDisplayID` UUID string — stable across launches and
/// reconnections, unlike the numeric display id — plus the localized name,
/// which is only ever shown in the config UI. A saved screen that is not
/// connected at delivery time falls back to the screen with the pointer.
public enum PlacementDisplay: Equatable, Sendable {
    case pointer
    case main
    case screen(id: String, name: String)

    public static let defaultValue: PlacementDisplay = .pointer

    /// The `placementDisplay` wire value: `pointer`, `main`, or `screen`.
    public var kindValue: String {
        switch self {
        case .pointer: return "pointer"
        case .main: return "main"
        case .screen: return "screen"
        }
    }

    /// The config window's menu title.
    public var title: String {
        switch self {
        case .pointer: return "Screen with pointer"
        case .main: return "Main display"
        case .screen(_, let name): return name
        }
    }
}

/// Where the pill appears: a display, and an anchor on that display. A plain
/// value so it persists and compares cleanly; `AnearConfig` flattens it into
/// four `placement*` keys on disk.
public struct Placement: Equatable, Sendable {
    public var display: PlacementDisplay
    public var anchor: OverlayAnchor

    public init(display: PlacementDisplay = .pointer, anchor: OverlayAnchor = .topCenter) {
        self.display = display
        self.anchor = anchor
    }
}
