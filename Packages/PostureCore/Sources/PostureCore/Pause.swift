import Foundation

// Menu bar pause choices; nil lasts until detection is started again
public enum PauseOption: Sendable, CaseIterable {
    case thirtyMinutes, oneHour, untilResumed

    public var duration: TimeInterval? {
        switch self {
        case .thirtyMinutes: 30 * 60
        case .oneHour: 60 * 60
        case .untilResumed: nil
        }
    }
}

// A detection pause and when it ends. All times are in seconds; the clock is passed in
public struct DetectionPause: Sendable, Equatable {
    public private(set) var isPaused = false
    // When the pause ends; nil while not paused or when it lasts until resumed
    public private(set) var until: TimeInterval?

    public init() {}

    // Replaces any pause already running
    public mutating func start(for duration: TimeInterval?, at now: TimeInterval) {
        isPaused = true
        until = duration.map { now + $0 }
    }

    public mutating func cancel() {
        isPaused = false
        until = nil
    }

    // Ends the pause once its time has come; true means detection should start again
    public mutating func endIfDue(at now: TimeInterval) -> Bool {
        guard let until, now >= until else { return false }
        cancel()
        return true
    }
}
