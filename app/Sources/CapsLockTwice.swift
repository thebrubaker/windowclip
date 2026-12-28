import Foundation

/// Caps Lock pressed twice, quickly: told from when the key went down and came up. In doubt the
/// answer is no, since a yes records the screen and the microphone.
struct CapsLockTwice {
    /// The longest time from the first press to the second. The second must be let go within it too.
    /// Only time tells two quick presses from Caps Lock, a letter, Caps Lock, so keep it short:
    /// a fast typist takes about 0.1 s a key.
    static let limit: TimeInterval = 0.3

    private enum Stage {
        case idle
        case pressed(first: TimeInterval)
        case released(first: TimeInterval)
        case pressedAgain(second: TimeInterval)
    }

    private var stage = Stage.idle

    /// True when this press may be the first of two.
    mutating func down(at time: TimeInterval) -> Bool {
        if case let .released(first) = stage, time >= first, time - first <= Self.limit {
            stage = .pressedAgain(second: time)
            return false
        }
        stage = .pressed(first: time)
        return true
    }

    /// True when this lets go of the second press.
    mutating func up(at time: TimeInterval) -> Bool {
        switch stage {
        case let .pressed(first):
            stage = .released(first: first)
            return false
        case let .pressedAgain(second):
            stage = .idle
            return time - second <= Self.limit
        case .idle, .released:
            stage = .idle
            return false
        }
    }
}
