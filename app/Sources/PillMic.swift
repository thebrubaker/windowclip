import Foundation
import Observation

/// One `windowclip:` mic line from the recorder's handshake channel.
enum MicEvent: Equatable {
    case open(name: String)
    case none(reason: String)
    case lost(reason: String)
    case silent
    case sound
    case level(dBFS: Double)

    init?(lifecycle event: String) {
        func rest(after prefix: String) -> String? {
            event.hasPrefix(prefix) ? String(event.dropFirst(prefix.count)) : nil
        }
        if let value = rest(after: "level "), let dBFS = Double(value) {
            self = .level(dBFS: dBFS)
        } else if let name = rest(after: "mic open ") {
            self = .open(name: name)
        } else if let reason = rest(after: "mic none ") {
            self = .none(reason: reason)
        } else if let reason = rest(after: "mic lost ") {
            self = .lost(reason: reason)
        } else if event == "mic silent" {
            self = .silent
        } else if event == "mic sound" {
            self = .sound
        } else {
            return nil
        }
    }
}

/// What the recorder says about the mic during one quick take: the device it
/// opened, its state, and the last `barCount` levels, newest last. A new one is
/// made for every quick take, so nothing carries from one take to the next.
@MainActor @Observable
final class PillMic {
    enum Status: Equatable {
        case waiting
        case live
        case silent
        case none(reason: String)
        case lost(reason: String)
    }

    static let barCount = 15
    /// Joel's room sits near -66 dBFS between words and his speech at -44 to
    /// -36 (his 2026-12-02 take), so the room reads as a row of dots and speech
    /// fills most of the height.
    static let floorDBFS = -62.0
    static let ceilingDBFS = -30.0

    var deviceName: String?
    /// The label from the user's mic list, set before the recorder opens anything.
    var label: String?
    /// Whether the pill keeps a slot for `shownLabel`. Fixed for the take.
    var showsLabel = true
    var status: Status = .waiting

    var shownLabel: String { label ?? deviceName ?? "" }
    private(set) var levels = [Double](repeating: 0, count: barCount)

    func push(dBFS: Double) {
        levels.removeFirst()
        levels.append(min(1, max(0, (dBFS - Self.floorDBFS) / (Self.ceilingDBFS - Self.floorDBFS))))
    }

    /// A lost mic stays lost: later lines can't bring it back within the take.
    func apply(_ event: MicEvent) {
        switch event {
        case let .open(name):
            deviceName = name
            if status == .waiting { status = .live }
        case let .none(reason):
            status = .none(reason: reason)
        case let .lost(reason):
            status = .lost(reason: reason)
        case .silent:
            if status == .live || status == .waiting { status = .silent }
        case .sound:
            if status == .silent { status = .live }
        case let .level(dBFS):
            push(dBFS: dBFS)
        }
    }
}
