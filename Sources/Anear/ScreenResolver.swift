import AnearCore
import AppKit

/// One connected display as the config picker sees it. `id` is the picker value
/// — `pointer`, `main`, or `screen:<display UUID>` — and `display` is the value
/// that gets persisted.
struct ScreenOption: Identifiable, Equatable {
    let id: String
    let title: String
    let display: PlacementDisplay
}

/// Maps the config's display choice onto a real `NSScreen` and back to the
/// stable identifiers the config stores.
enum ScreenResolver {
    static let pointerKey = "pointer"
    static let mainKey = "main"
    private static let screenPrefix = "screen:"

    /// The screen a line belongs on. A specific display falls back to the
    /// pointer's screen — then to the primary display — when it is not
    /// connected, which is the documented fallback for a saved display that is
    /// gone.
    static func screen(
        for display: PlacementDisplay,
        cursor: CGPoint = NSEvent.mouseLocation
    ) -> NSScreen? {
        let pointerScreen = screenUnder(cursor)
        switch display {
        case .pointer:
            return pointerScreen ?? NSScreen.screens.first
        case .main:
            // `NSScreen.main` is the key window's screen; the primary display
            // (the one whose origin is 0,0) is the first entry.
            return NSScreen.screens.first ?? pointerScreen
        case .screen(let id, _):
            return NSScreen.screens.first { identifier(for: $0) == id }
                ?? pointerScreen
                ?? NSScreen.screens.first
        }
    }

    /// The display's UUID string: stable across launches and reconnections,
    /// unlike the numeric `CGDirectDisplayID`, which macOS may hand out
    /// differently. `nil` when the window server gives us no display number.
    static func identifier(for screen: NSScreen) -> String? {
        guard
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                as? NSNumber
        else { return nil }
        let display = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    static func key(for display: PlacementDisplay) -> String {
        switch display {
        case .pointer: return pointerKey
        case .main: return mainKey
        case .screen(let id, _): return screenPrefix + id
        }
    }

    /// The picker's entries in display order, plus the saved display when it is
    /// not connected: the persisted id must survive so the line returns to that
    /// screen when it comes back. A saved screen that is connected appears once,
    /// under its current localized name.
    static func options(including saved: PlacementDisplay?) -> [ScreenOption] {
        var options = [
            ScreenOption(id: pointerKey, title: "Screen with pointer", display: .pointer),
            ScreenOption(id: mainKey, title: "Main display", display: .main),
        ]

        for screen in NSScreen.screens {
            guard let id = identifier(for: screen) else { continue }
            let key = screenPrefix + id
            guard !options.contains(where: { $0.id == key }) else { continue }
            options.append(
                ScreenOption(
                    id: key,
                    title: screen.localizedName,
                    display: .screen(id: id, name: screen.localizedName)
                )
            )
        }

        if case .screen(let id, let name) = saved {
            let key = screenPrefix + id
            if !options.contains(where: { $0.id == key }) {
                options.append(
                    ScreenOption(
                        id: key,
                        title: "\(name) (not connected)",
                        display: .screen(id: id, name: name)
                    )
                )
            }
        }

        return options
    }

    private static func screenUnder(_ cursor: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(cursor) }
    }
}
