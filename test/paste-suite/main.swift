import AppKit
import Carbon.HIToolbox

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("  \(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}

func layout(_ id: String) -> TISInputSource? {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
    return list?.first
}

MainActor.assumeIsolated {
    let layouts = ["com.apple.keylayout.US": CGKeyCode(kVK_ANSI_V),
                   "com.apple.keylayout.Dvorak": CGKeyCode(kVK_ANSI_Period),
                   "com.apple.keylayout.DVORAK-QWERTYCMD": CGKeyCode(kVK_ANSI_V)]
    for (id, want) in layouts.sorted(by: { $0.key < $1.key }) {
        guard let source = layout(id) else { check("⌘V key in \(id)", false, "layout not installed"); continue }
        let got = AutoPaste.keyCode(for: "v", in: source)
        check("⌘V key in \(id)", got == want, "got \(got.map(String.init) ?? "nil"), want \(want)")
    }

    check("held modifiers: any of ⌘ ⇧ ⌥ ⌃ waits; caps lock and fn don't",
          AutoPaste.modifiersHeld([.command]) && AutoPaste.modifiersHeld([.shift]) && AutoPaste.modifiersHeld([.option])
            && AutoPaste.modifiersHeld([.control]) && !AutoPaste.modifiersHeld([.capsLock, .function]) && !AutoPaste.modifiersHeld([]), "")

    func d(wanted: Bool = true, refusal: String? = nil, ok: Bool = true, newer: Bool = false, front: Bool = false, access: Bool = true) -> PasteDecision {
        pasteDecision(wanted: wanted, refusal: refusal, outcomeOK: ok, newerTake: newer, selfFrontmost: front, access: access)
    }
    var rows: [(String, PasteDecision, PasteDecision)] = [
        ("everything in place", d(), .paste),
        ("delivered elsewhere by the command", pasteDecision(wanted: false, refusal: "x", outcomeOK: true, newerTake: true,
                                                             selfFrontmost: true, access: false, deliveredTo: "Probe Target"),
         .skip("the after-stop command delivered it to Probe Target")),
        ("no Accessibility", d(access: false), .needsAccess),
        ("off in the file", d(wanted: false, access: false), .skip("auto-paste is off in quick-record.json")),
        ("a copy that never pastes", d(refusal: "x never pastes", access: false), .skip("x never pastes")),
        ("the command failed", d(ok: false, access: false), .skip("the after-stop command failed")),
        ("a newer take started", d(newer: true, access: false), .skip("a newer take has started")),
        ("this app in front", d(front: true, access: false), .skip("\(AppIdentity.current.name) is the app in front")),
    ]
    #if STEP_ASIDE
    rows += [
        ("Screen Sharing in front", pasteDecision(wanted: true, refusal: nil, outcomeOK: true, newerTake: false, selfFrontmost: false,
                                                  access: false, remoteScreenInFront: true),
         .skip("Screen Sharing is the app in front; the text stays on the clipboard")),
        ("Screen Sharing in front, but the command delivered it", pasteDecision(wanted: true, refusal: nil, outcomeOK: true, newerTake: false,
                                                  selfFrontmost: false, access: true, deliveredTo: "Probe Target", remoteScreenInFront: true),
         .skip("the after-stop command delivered it to Probe Target")),
    ]
    #endif
    let wrong = rows.filter { $0.1 != $0.2 }.map { "\($0.0): \($0.1)" }
    check("the paste rule: anything that rules a paste out comes before access, so macOS is asked only when it would paste",
          wrong.isEmpty, wrong.isEmpty ? "\(rows.count) rows" : wrong.joined(separator: "; "))
}

print("paste suite: \(failures) failing")
exit(failures == 0 ? 0 : 1)
