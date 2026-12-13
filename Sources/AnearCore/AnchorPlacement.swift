import CoreGraphics
import Foundation

/// Where a line lands on a display. `.nearPointer` is the legacy behaviour:
/// the pill spawns beside the cursor (and only then can it follow the pointer).
/// Every other case is a fixed anchor on the display, offset by a small jitter
/// so the line never arrives in exactly the same spot twice.
public enum OverlayAnchor: String, CaseIterable, Codable, Sendable, Hashable {
    case topCenter
    case center
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case bottomCenter
    case nearPointer

    public static let defaultValue: OverlayAnchor = .topCenter

    /// The config window's menu title.
    public var title: String {
        switch self {
        case .topCenter: return "Top Center"
        case .center: return "Center"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .bottomCenter: return "Bottom Center"
        case .nearPointer: return "Near Pointer"
        }
    }

    /// An unknown raw value — a config written by a newer Anear, say — reads as
    /// the default anchor rather than failing the whole decode, which would
    /// drop the user's lines and interval onto the starter pack.
    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = OverlayAnchor(rawValue: raw) ?? .defaultValue
    }
}

/// Deterministic placement math for an anchored pill. Pure geometry — the
/// AppKit side passes in the chosen screen's `visibleFrame` and, for the
/// `.nearPointer` case, the cursor; the jitter is supplied by the caller so
/// tests can pin it.
///
/// Coordinates are macOS screen coordinates: origin at the bottom-left of the
/// main display, Y increasing upward.
public enum AnchorPlacement {
    /// Inset from the visible frame's edges for the edge and corner anchors.
    public static let margin: CGFloat = 24
    /// How far a spawn point may wander from its anchor, in points. Enough to
    /// keep the line from landing on the same pixel every time, small enough
    /// that the anchor still reads as where the line lives.
    public static let jitterRadius: CGFloat = 40

    /// The anchor's origin, plus `jitter`, clamped so the whole panel stays
    /// inside `visibleFrame`. `.nearPointer` delegates to `OverlayGeometry`
    /// and ignores the jitter: the pointer itself is the variation.
    public static func place(
        anchor: OverlayAnchor,
        panelSize: CGSize,
        visibleFrame: CGRect,
        cursor: CGPoint = .zero,
        jitter: CGVector = .zero
    ) -> CGPoint {
        if anchor == .nearPointer {
            return OverlayGeometry.place(
                cursor: cursor,
                panelSize: panelSize,
                visibleFrame: visibleFrame
            ).origin
        }

        let base = baseOrigin(anchor: anchor, panelSize: panelSize, visibleFrame: visibleFrame)
        return clamped(
            CGPoint(x: base.x + jitter.dx, y: base.y + jitter.dy),
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )
    }

    /// A random offset within `jitterRadius` on both axes. Injected generator
    /// so the caller decides whether the randomness is real.
    public static func jitter<R: RandomNumberGenerator>(
        radius: CGFloat = jitterRadius,
        using generator: inout R
    ) -> CGVector {
        let reach = Double(radius)
        let dx = Double.random(in: -reach...reach, using: &generator)
        let dy = Double.random(in: -reach...reach, using: &generator)
        return CGVector(dx: CGFloat(dx), dy: CGFloat(dy))
    }

    /// Clamps `origin` so the panel fits. A panel larger than the frame cannot
    /// be clamped meaningfully; it is pinned to the frame origin instead, the
    /// same rule as `OverlayGeometry`.
    public static func clamped(
        _ origin: CGPoint,
        panelSize: CGSize,
        visibleFrame: CGRect
    ) -> CGPoint {
        guard panelSize.width <= visibleFrame.width, panelSize.height <= visibleFrame.height
        else {
            return visibleFrame.origin
        }
        return CGPoint(
            x: min(max(origin.x, visibleFrame.minX), visibleFrame.maxX - panelSize.width),
            y: min(max(origin.y, visibleFrame.minY), visibleFrame.maxY - panelSize.height)
        )
    }

    private static func baseOrigin(
        anchor: OverlayAnchor,
        panelSize: CGSize,
        visibleFrame: CGRect
    ) -> CGPoint {
        let left = visibleFrame.minX + margin
        let right = visibleFrame.maxX - panelSize.width - margin
        let centeredX = visibleFrame.midX - panelSize.width / 2
        let top = visibleFrame.maxY - panelSize.height - margin
        let bottom = visibleFrame.minY + margin
        let centeredY = visibleFrame.midY - panelSize.height / 2

        switch anchor {
        case .topCenter: return CGPoint(x: centeredX, y: top)
        case .center: return CGPoint(x: centeredX, y: centeredY)
        case .topLeft: return CGPoint(x: left, y: top)
        case .topRight: return CGPoint(x: right, y: top)
        case .bottomLeft: return CGPoint(x: left, y: bottom)
        case .bottomRight: return CGPoint(x: right, y: bottom)
        case .bottomCenter: return CGPoint(x: centeredX, y: bottom)
        // `.nearPointer` is handled by `place` before it gets here.
        case .nearPointer: return visibleFrame.origin
        }
    }
}
