import Foundation
import Testing
import PostureCore

// All times are in seconds

@Suite struct PauseTests {
    @Test func resumesOnceTheDurationHasPassed() {
        let end: TimeInterval = 1000 + 30 * 60
        var pause = DetectionPause()
        pause.start(for: 30 * 60, at: 1000)
        #expect(pause.isPaused)
        #expect(pause.until == end)

        let ended1 = pause.endIfDue(at: end - 0.001)
        #expect(!ended1)
        #expect(pause.isPaused)

        let ended2 = pause.endIfDue(at: end)
        #expect(ended2)
        #expect(!pause.isPaused)
        #expect(pause.until == nil)
    }

    @Test func staysPausedWithNoEndTimeWhenDurationIsNil() {
        var pause = DetectionPause()
        pause.start(for: nil, at: 0)
        let ended3 = pause.endIfDue(at: 24 * 60 * 60)
        #expect(!ended3)
        #expect(pause.isPaused)
        #expect(pause.until == nil)
    }

    @Test func doesNotResumeAfterBeingCancelled() {
        var pause = DetectionPause()
        pause.start(for: 60, at: 0)
        pause.cancel()
        let ended4 = pause.endIfDue(at: 60)
        #expect(!ended4)
        #expect(!pause.isPaused)
    }

    @Test func replacesThePreviousPauseWhenStartedAgain() {
        var pause = DetectionPause()
        pause.start(for: 60, at: 0)
        pause.start(for: 120, at: 0)
        let ended5 = pause.endIfDue(at: 60)
        #expect(!ended5)
        let ended6 = pause.endIfDue(at: 120)
        #expect(ended6)
    }

    @Test func optionDurations() {
        #expect(PauseOption.thirtyMinutes.duration == 1800)
        #expect(PauseOption.oneHour.duration == 3600)
        #expect(PauseOption.untilResumed.duration == nil)
    }
}
