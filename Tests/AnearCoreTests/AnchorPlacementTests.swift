import CoreGraphics
import Testing

@testable import AnearCore

struct AnchorPlacementTests {
    private let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let panelSize = CGSize(width: 200, height: 40)

    @Test func topCenterSitsBelowTheTopEdge() {
        let origin = AnchorPlacement.place(
            anchor: .topCenter,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )

        #expect(origin.x == visibleFrame.midX - panelSize.width / 2)
        #expect(origin.y == visibleFrame.maxY - panelSize.height - AnchorPlacement.margin)
    }

    @Test func centerIsCentered() {
        let origin = AnchorPlacement.place(
            anchor: .center,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )

        #expect(origin.x == visibleFrame.midX - panelSize.width / 2)
        #expect(origin.y == visibleFrame.midY - panelSize.height / 2)
    }

    @Test func cornersSitInsideTheMargin() {
        let topLeft = AnchorPlacement.place(
            anchor: .topLeft,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )
        #expect(topLeft.x == visibleFrame.minX + AnchorPlacement.margin)
        #expect(topLeft.y == visibleFrame.maxY - panelSize.height - AnchorPlacement.margin)

        let topRight = AnchorPlacement.place(
            anchor: .topRight,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )
        #expect(topRight.x == visibleFrame.maxX - panelSize.width - AnchorPlacement.margin)
        #expect(topRight.y == visibleFrame.maxY - panelSize.height - AnchorPlacement.margin)

        let bottomLeft = AnchorPlacement.place(
            anchor: .bottomLeft,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )
        #expect(bottomLeft.x == visibleFrame.minX + AnchorPlacement.margin)
        #expect(bottomLeft.y == visibleFrame.minY + AnchorPlacement.margin)

        let bottomRight = AnchorPlacement.place(
            anchor: .bottomRight,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )
        #expect(bottomRight.x == visibleFrame.maxX - panelSize.width - AnchorPlacement.margin)
        #expect(bottomRight.y == visibleFrame.minY + AnchorPlacement.margin)
    }

    @Test func bottomCenterSitsAboveTheBottomEdge() {
        let origin = AnchorPlacement.place(
            anchor: .bottomCenter,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )

        #expect(origin.x == visibleFrame.midX - panelSize.width / 2)
        #expect(origin.y == visibleFrame.minY + AnchorPlacement.margin)
    }

    @Test func jitterMovesTheOriginAndStaysInside() {
        let origin = AnchorPlacement.place(
            anchor: .center,
            panelSize: panelSize,
            visibleFrame: visibleFrame,
            jitter: CGVector(dx: 30, dy: -25)
        )

        #expect(origin.x == visibleFrame.midX - panelSize.width / 2 + 30)
        #expect(origin.y == visibleFrame.midY - panelSize.height / 2 - 25)
        #expect(visibleFrame.contains(CGRect(origin: origin, size: panelSize)))
    }

    @Test func jitterIsClampedInsideTheFrame() {
        // Push a corner anchor far outward: the panel still stays whole.
        let origin = AnchorPlacement.place(
            anchor: .topRight,
            panelSize: panelSize,
            visibleFrame: visibleFrame,
            jitter: CGVector(dx: 400, dy: 400)
        )

        #expect(origin.x == visibleFrame.maxX - panelSize.width)
        #expect(origin.y == visibleFrame.maxY - panelSize.height)
        #expect(visibleFrame.contains(CGRect(origin: origin, size: panelSize)))
    }

    @Test func generatedJitterStaysWithinTheRadius() {
        var generator = SeededGenerator(seed: 11)
        for _ in 0..<64 {
            let jitter = AnchorPlacement.jitter(using: &generator)
            #expect(abs(jitter.dx) <= AnchorPlacement.jitterRadius)
            #expect(abs(jitter.dy) <= AnchorPlacement.jitterRadius)
        }
    }

    @Test func generatedJitterIsDeterministicForAGivenGenerator() {
        var one = SeededGenerator(seed: 42)
        var two = SeededGenerator(seed: 42)
        for _ in 0..<8 {
            #expect(AnchorPlacement.jitter(using: &one) == AnchorPlacement.jitter(using: &two))
        }
    }

    @Test func nearPointerMatchesTheLegacyCursorPlacement() {
        let cursor = CGPoint(x: 700, y: 500)

        let origin = AnchorPlacement.place(
            anchor: .nearPointer,
            panelSize: panelSize,
            visibleFrame: visibleFrame,
            cursor: cursor
        )
        let legacy = OverlayGeometry.place(
            cursor: cursor,
            panelSize: panelSize,
            visibleFrame: visibleFrame
        )

        #expect(origin == legacy.origin)
    }

    @Test func oversizedPanelIsPinnedToTheFrameOrigin() {
        let origin = AnchorPlacement.place(
            anchor: .center,
            panelSize: CGSize(width: 2000, height: 1000),
            visibleFrame: visibleFrame
        )

        #expect(origin == visibleFrame.origin)
    }

    @Test func everyAnchorHasATitle() {
        for anchor in OverlayAnchor.allCases {
            #expect(!anchor.title.isEmpty)
        }
    }
}

/// A deterministic generator for tests: the same seed gives the same stream, so
/// jitter can be pinned without touching the placement math.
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
