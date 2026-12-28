import Foundation
import IOKit

// "capslock twice": the rule on made-up press times, and the listener with the suite answering for
// macOS, so no keyboard is opened and nothing is asked for.

/// One step of a made-up run at the keyboard, at seconds from its start.
private enum Step {
    case down(Double), up(Double)
}

/// How many double presses the rule sees, and when.
private func fires(_ steps: [Step]) -> [Double] {
    var rule = CapsLockTwice()
    var fired: [Double] = []
    for step in steps {
        switch step {
        case let .down(t): rule.down(at: t)
        case let .up(t): if rule.up(at: t) { fired.append(t) }
        }
    }
    return fired
}

private func tap(_ t: Double, held: Double = 0.05) -> [Step] { [.down(t), .up(t + held)] }

@MainActor func capsLockCases() {
    let limit = CapsLockTwice.limit
    func rule(_ name: String, _ steps: [Step], _ expected: [Double]) {
        let got = fires(steps)
        check("caps lock: \(name)", got == expected, "\(got)")
    }
    let half = limit / 2

    rule("two quick presses count once, as the second is let go", tap(0) + tap(half), [half + 0.05])
    rule("one press is only Caps Lock", tap(0), [])
    rule("presses of a few milliseconds count, though macOS drops them", tap(0, held: 0.01) + tap(half, held: 0.01), [half + 0.01])
    rule("the second press right at the limit counts", tap(0) + tap(limit), [limit + 0.05])
    rule("the second press just past the limit doesn't", tap(0) + tap(limit + 0.001), [])
    rule("a second press held past the limit doesn't", tap(0) + tap(half, held: limit + 0.001), [])
    // At 120 words a minute, 0.1 s a key, Caps Lock, three letters, Caps Lock takes 0.4 s.
    rule("on, a three-letter word at 120 words a minute, off", tap(0) + tap(0.4), [])
    rule("a slow press, then two quick ones", tap(0) + tap(2) + tap(2 + half), [2 + half + 0.05])
    rule("three quick presses count once", tap(0) + tap(0.1) + tap(0.2), [0.1 + 0.05])
    rule("four quick presses count twice, a start and a stop", tap(0) + tap(0.1) + tap(0.2) + tap(0.3), [0.1 + 0.05, 0.3 + 0.05])
    rule("two downs with no up between don't count", [.down(0)] + tap(half), [])
    rule("a second press stamped before the first doesn't count", tap(1) + tap(0.9), [])

    check("caps lock: the one key it asks a keyboard for is Caps Lock (page 7, usage 0x39)",
          CapsLockKey.theKey == ["UsagePage": 0x07, "Usage": 0x39], "\(CapsLockKey.theKey)")

    // The listener. Every question it has for macOS is answered here.
    var access = false, accessibility = false, secure = false
    var opened = 0, asked = 0, twice = 0
    var refusal = kIOReturnSuccess
    var notes: [String] = []
    let key = CapsLockKey()
    key.system.access = { asked += 1; return access }
    key.system.accessibility = { accessibility }
    key.system.secureInput = { secure }
    key.system.open = { _ in opened += 1; return refusal }
    key.note = { notes.append($0) }
    func press(_ steps: [Step]) {
        for step in steps {
            switch step {
            case let .down(t): key.key(isDown: true, at: t)
            case let .up(t): key.key(isDown: false, at: t)
            }
        }
    }

    key.refresh()
    check("caps lock: not in the settings, nothing is asked or opened", asked == 0 && opened == 0 && key.problem == nil && !key.isWanted, "")
    key.start { twice += 1 }
    check("caps lock: without Accessibility no keyboard is opened, and it says why",
          opened == 0 && key.problem == CapsLockKey.needsAccess, "opened \(opened), \(key.problem ?? "nil")")
    access = true; accessibility = true
    key.refresh()
    check("caps lock: once Accessibility is given it listens, with no relaunch", opened == 1 && key.problem == nil, "opened \(opened)")
    asked = 0
    key.refresh()
    check("caps lock: looking again while listening opens nothing and skips the slow question", opened == 1 && asked == 0, "opened \(opened), asked \(asked)")
    press(tap(10) + tap(10 + half))
    check("caps lock: a double press runs the action once, and the log gets the time between",
          twice == 1 && notes == ["caps lock pressed twice, \(Int(half * 1000)) ms apart"], "\(twice), \(notes)")
    notes = []
    press(tap(20) + tap(20 + limit * 1.5))
    check("caps lock: a near miss runs nothing, and the log says why",
          twice == 1 && notes.count == 1 && notes[0].contains("over the \(Int(limit * 1000)) ms limit"), "\(twice), \(notes)")
    notes = []
    press(tap(25) + tap(25 + limit * 3))
    check("caps lock: ordinary use leaves nothing in the log", twice == 1 && notes.isEmpty, "\(twice), \(notes)")
    secure = true
    key.refresh()
    check("caps lock: secure input is said", key.problem == CapsLockKey.secureInputOn, key.problem ?? "nil")
    secure = false
    key.refresh()
    check("caps lock: and stops being said when it ends", key.problem == nil && opened == 1, key.problem ?? "nil")
    access = false; accessibility = false
    key.refresh()
    check("caps lock: Accessibility taken away is said", key.problem == CapsLockKey.needsAccess, key.problem ?? "nil")
    access = true; refusal = kIOReturnNotPermitted
    key.refresh()
    check("caps lock: a keyboard macOS refuses is said, with the code", key.problem == "macOS refused a keyboard (0xe00002e2)", key.problem ?? "nil")
    key.stop()
    press(tap(30) + tap(30 + half))
    check("caps lock: let go (Screen Sharing in front), it runs nothing and claims nothing", twice == 1 && key.problem == nil && !key.isWanted, "\(twice)")

    // What the log and state.json say.
    let cmdSemi = QuickShortcut.parse("cmd+;").shortcut!
    func report(_ problem: String?) -> (log: [String], state: String) {
        quickHotkeyReport([QuickRegistration(shortcut: cmdSemi, status: noErr, systemClash: false),
                           QuickRegistration(shortcut: .capsLockTwice, status: noErr, systemClash: false, problem: problem)], problems: [])
    }
    let heard = report(nil), deaf = report(CapsLockKey.needsAccess)
    check("caps lock: heard, it is reported beside the other keys",
          heard.state == "registered cmd+;, registered capslock twice" && heard.log.last == "registered capslock twice for quick record", "\(heard)")
    check("caps lock: not heard, the state and the log say so and why, and the other key stands",
          deaf.state == "registered cmd+;, failed capslock twice (\(CapsLockKey.needsAccess))"
            && deaf.log == ["registered cmd+; for quick record", "can't hear capslock twice for quick record: \(CapsLockKey.needsAccess)"], "\(deaf)")
}
