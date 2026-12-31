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
        case let .down(t): _ = rule.down(at: t)
        case let .up(t): if rule.up(at: t) { fired.append(t) }
        }
    }
    return fired
}

/// Caps Lock as Apple's keyboard filter counts it: on after 75 ms held, off at once, a shorter
/// press while it is off dropped. It keeps the clock for the listener too.
@MainActor private final class MacCapsLock {
    var on = false, obeys = true, sets = 0, now = 0.0
    var later: [(Double, @MainActor () -> Void)] = []
    private var turnsOnAt: Double?

    func run(to time: Double) {
        while let next = ([turnsOnAt].compactMap { $0 } + later.map(\.0)).min(), next <= time {
            now = next
            if turnsOnAt == next { on = true; turnsOnAt = nil }
            else if let i = later.firstIndex(where: { $0.0 == next }) { later.remove(at: i).1() }
        }
        now = max(now, time)
    }
    func down(at time: Double) { if on { on = false } else { turnsOnAt = time + 0.075 } }
    func up(at time: Double) { turnsOnAt = nil }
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
    let mac = MacCapsLock()
    var notes: [String] = []
    let key = CapsLockKey()
    key.system.screenStaysOn()
    key.system.access = { asked += 1; return access }
    key.system.accessibility = { accessibility }
    key.system.secureInput = { secure }
    key.system.open = { _ in opened += 1; return refusal }
    key.note = { notes.append($0) }
    key.system.light = { mac.on }
    key.system.setLight = { mac.sets += 1; if mac.obeys { mac.on = $0 } }
    key.system.after = { delay, work in mac.later.append((mac.now + delay, work)) }
    func press(_ steps: [Step]) {
        for step in steps {
            switch step {
            case let .down(t): mac.run(to: t); mac.down(at: t); key.key(isDown: true, at: t)
            case let .up(t): mac.run(to: t); mac.up(at: t); key.key(isDown: false, at: t)
            }
        }
        mac.run(to: mac.now + 1)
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

    // The light, on a stand-in for how macOS counts presses: every mix of a short press, which it
    // drops when Caps Lock is off, and one held past its 75 ms.
    access = true; accessibility = true; refusal = kIOReturnSuccess
    var at = 100.0, wrong: [String] = [], untouched = 0
    for start in [false, true] {
        for first in [0.03, 0.09] {
            for second in [0.03, 0.09] {
                mac.on = start; mac.sets = 0; at += 10; twice = 0
                key.stop(); key.start { twice += 1 }
                press(tap(at, held: first) + tap(at + 0.2, held: second))
                if mac.on != start || twice != 1 { wrong.append("\(start) \(first) \(second)") }
                if mac.sets == 0 { untouched += 1 }
            }
        }
    }
    check("caps lock: after a double press the light is back, on or off, however long each press",
          wrong.isEmpty, wrong.joined(separator: "; "))
    check("caps lock: and it is set only when macOS counted one press of the two (3 of the 8 mixes)", untouched == 5, "\(untouched) left alone")
    mac.on = false; mac.sets = 0; twice = 0
    key.stop(); key.start { twice += 1 }
    press(tap(300, held: 0.09)); press(tap(302, held: 0.09)); press(tap(304, held: 0.09))
    check("caps lock: single presses are left as macOS counted them", mac.on && mac.sets == 0 && twice == 0, "on \(mac.on), set \(mac.sets)")
    press(tap(306, held: 0.09) + tap(306.2, held: 0.03))
    check("caps lock: turned on by hand earlier, a double press leaves it on", mac.on && twice == 1, "on \(mac.on)")
    mac.on = false; mac.obeys = false; notes = []
    key.stop(); key.start { twice += 1 }
    press(tap(400, held: 0.03) + tap(400.2, held: 0.09))
    check("caps lock: a light that won't go back is said in the log", notes.last?.contains("could not be put back off") == true, "\(notes)")

    capsWakeCases()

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
