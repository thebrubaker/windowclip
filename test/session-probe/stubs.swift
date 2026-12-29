import AppKit
import Foundation

func note(_ m: String) { Probe.notes.append(m) }

enum Probe {
    nonisolated(unsafe) static var notes: [String] = []
}

struct Background: Equatable {
    let id: String
    let url: URL
    var isDefault: Bool { id == "default" }
}

@MainActor final class Backgrounds {
    static let shared = Backgrounds()
    var current: Background? = Background(id: "Shore/1B-morning-tide.png", url: URL(fileURLWithPath: "/bg/1B.png"))
}

@MainActor final class RecentRecordings {
    static let shared = RecentRecordings()
    var saved: [String] = []
    func record(_ url: URL) { saved.append(url.path) }
}

@MainActor final class HotkeyManager {
    static let shared = HotkeyManager()
    enum Binding { case toggle, escape, quick }
    /// What is held right now, so a probe can see Esc claimed and released.
    var held: Set<Binding> = []
    @discardableResult func register(_ b: Binding, action: @escaping () -> Void) -> Bool { held.insert(b); return true }
    func unregister(_ b: Binding) { held.remove(b) }
}

enum PillState {
    case countdown(remaining: Int, appName: String)
    case recording(elapsed: TimeInterval)
    case saved(url: URL, duration: TimeInterval)
    case starting
    case finishing(url: URL, duration: TimeInterval, status: String, done: Bool)
    case noMic(wanted: [String])

    var name: String {
        switch self {
        case .countdown: return "countdown"
        case .recording: return "recording"
        case .saved: return "saved"
        case .starting: return "starting"
        case let .finishing(_, _, status, done): return done ? "done:\(status)" : "finishing:\(status)"
        case .noMic: return "noMic"
        }
    }
}

/// What choosing left on screen.
final class PickerExit {}

@MainActor final class PillController {
    var onStop: () -> Void = {}
    var onReveal: (URL) -> Void = { _ in }
    var onHoverChanged: (Bool) -> Void = { _ in }
    var onLetGo: (Bool) -> Void = { _ in }
    var heldUp = false
    var isHeldUp: Bool { heldUp && states.last == "saved" }
    var source: SessionSource = .human
    var showsEscapeHint = true
    var escapeArmed = false
    var shownSources: [String] = []
    var shownEscapeHints: [Bool] = []
    /// Every state shown or updated to, by name.
    var states: [String] = []
    /// Whether each pill shown came with what choosing left on screen.
    var exits: [Bool] = []
    var updates = 0
    var hides = 0
    func show(_ s: PillState, from exit: PickerExit? = nil) {
        exits.append(exit != nil)
        shownSources.append(source.isAgent ? "agent(\(source.label ?? ""))" : "human")
        shownEscapeHints.append(showsEscapeHint)
        states.append(s.name)
    }
    func update(_ s: PillState) { updates += 1; if states.last != s.name { states.append(s.name) } }
    func hide() { hides += 1 }
    func fadeOut(duration: TimeInterval = 0.5, completion: @escaping () -> Void = {}) { completion() }
    func cancelFade() {}
}

@MainActor func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

@MainActor func picker(of s: SessionController) -> PickerController {
    Mirror(reflecting: s).children.first { $0.label == "picker" }!.value as! PickerController
}

/// A hotkey take: ⌥⌘R, pick, countdown, record, ⌥⌘R, saved pill fades.
@MainActor func hotkeyTake(_ s: SessionController, _ w: CapturableWindow) {
    s.toggle(); pick(s, w); pump(3.4); s.toggle(); pump(4.7)
}

func check(_ label: String, _ ok: Bool, _ detail: String) {
    print("\(ok ? "PASS" : "FAIL")  \(label) — \(detail)")
    if !ok { Probe.failures += 1 }
}

extension Probe { nonisolated(unsafe) static var failures = 0 }
