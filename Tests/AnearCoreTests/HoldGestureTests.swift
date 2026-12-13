import Foundation
import Testing

@testable import AnearCore

struct HoldGestureTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func progressRunsFromZeroToOneOverTheRequiredSeconds() {
        var gesture = HoldGesture(requiredSeconds: 1.5)
        gesture.start(at: start)

        #expect(gesture.progress(at: start) == 0)
        #expect(abs(gesture.progress(at: start.addingTimeInterval(0.75)) - 0.5) < 0.0001)
        #expect(gesture.progress(at: start.addingTimeInterval(1.5)) == 1)
    }

    @Test func progressIsClampedAfterTheDeadline() {
        var gesture = HoldGesture(requiredSeconds: 1.5)
        gesture.start(at: start)

        #expect(gesture.progress(at: start.addingTimeInterval(30)) == 1)
    }

    @Test func completionIsTheDeadlineInstant() {
        var gesture = HoldGesture(requiredSeconds: 1.5)
        gesture.start(at: start)

        #expect(!gesture.isComplete(at: start.addingTimeInterval(1.499)))
        #expect(gesture.isComplete(at: start.addingTimeInterval(1.5)))
    }

    @Test func anIdleGestureReadsZeroAndNeverCompletes() {
        let gesture = HoldGesture(requiredSeconds: 1.5)

        #expect(!gesture.isActive)
        #expect(gesture.progress(at: start) == 0)
        #expect(!gesture.isComplete(at: start.addingTimeInterval(10)))
    }

    @Test func cancelResetsTheProgress() {
        var gesture = HoldGesture(requiredSeconds: 1.5)
        gesture.start(at: start)
        #expect(gesture.isActive)

        gesture.cancel()

        #expect(!gesture.isActive)
        #expect(gesture.progress(at: start.addingTimeInterval(0.9)) == 0)
        #expect(!gesture.isComplete(at: start.addingTimeInterval(10)))
    }

    @Test func restartMeasuresFromTheNewPress() {
        var gesture = HoldGesture(requiredSeconds: 2)
        gesture.start(at: start)
        gesture.start(at: start.addingTimeInterval(1.9))

        #expect(abs(gesture.progress(at: start.addingTimeInterval(2)) - 0.05) < 0.0001)
    }

    @Test func aClockBehindThePressReadsZero() {
        var gesture = HoldGesture(requiredSeconds: 2)
        gesture.start(at: start)

        #expect(gesture.progress(at: start.addingTimeInterval(-1)) == 0)
        #expect(!gesture.isComplete(at: start.addingTimeInterval(-1)))
    }

    @Test func dimAsksForTwiceThePill() {
        #expect(HoldGesture(baseSeconds: 1.5, surface: .pill).requiredSeconds == 1.5)
        #expect(HoldGesture(baseSeconds: 1.5, surface: .dim).requiredSeconds == 3)
        #expect(HoldSurface.pill.multiplier == 1)
        #expect(HoldSurface.dim.multiplier == 2)
    }

    @Test func requiredSecondsHasAFloor() {
        #expect(HoldGesture(requiredSeconds: 0).requiredSeconds == HoldGesture.minimumSeconds)
        #expect(HoldGesture(requiredSeconds: -4).requiredSeconds == HoldGesture.minimumSeconds)
    }

    @Test func theConfigBaseIsThePillAndDoubleIsTheDim() {
        let config = AnearConfig()

        #expect(config.holdToAcknowledgeDuration == 10)
        #expect(
            HoldGesture(baseSeconds: config.holdToAcknowledgeDuration, surface: .pill)
                .requiredSeconds == 10
        )
        #expect(
            HoldGesture(baseSeconds: config.holdToAcknowledgeDuration, surface: .dim)
                .requiredSeconds == 20
        )
    }
}
