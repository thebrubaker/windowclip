import Carbon.HIToolbox
import Foundation

// QuickShortcut against the shared table, plus the clash check and the launch report.
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("  \(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}

let cases = (try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))) as! [[String: String]]
var wrong: [String] = []
for c in cases {
    let parsed = QuickShortcut.parse(c["in"]!)
    if parsed.shortcut?.text != c["text"] || parsed.problem != c["problem"] {
        wrong.append("\(c["in"]!) → \(parsed.shortcut?.text ?? "nil") / \(parsed.problem ?? "nil")")
    }
}
check("Swift parser matches the table", wrong.isEmpty, wrong.isEmpty ? "\(cases.count) cases" : wrong.joined(separator: "; "))

let standard = QuickShortcut.standard
check("the default is cmd+shift+; on the semicolon key", standard.keyCode == UInt32(kVK_ANSI_Semicolon)
        && standard.modifiers == UInt32(cmdKey | shiftKey) && standard.text == "cmd+shift+;", "\(standard)")
let cmdSemi = QuickShortcut.parse("cmd+;").shortcut!
check("cmd+; is the semicolon key with cmd alone", cmdSemi.keyCode == UInt32(kVK_ANSI_Semicolon) && cmdSemi.modifiers == UInt32(cmdKey), "\(cmdSemi)")
let fkey = QuickShortcut.parse("ctrl+f13").shortcut!
check("f13 and the letters map to their key codes", fkey.keyCode == UInt32(kVK_F13)
        && QuickShortcut.parse("cmd+z").shortcut?.keyCode == UInt32(kVK_ANSI_Z)
        && QuickShortcut.parse("cmd+0").shortcut?.keyCode == UInt32(kVK_ANSI_0), "\(fkey)")

// System shortcuts as CopySymbolicHotKeys reports them: Carbon flags, sometimes with other bits set.
let spotlight = QuickShortcut.parse("cmd+space").shortcut!
let system = [(keyCode: kVK_Space, modifiers: cmdKey | 0x10000, enabled: true), (keyCode: kVK_ANSI_Semicolon, modifiers: cmdKey, enabled: false)]
check("an enabled system shortcut with the same keys clashes; a disabled one doesn't",
      spotlight.clashes(with: system) && !cmdSemi.clashes(with: system) && !standard.clashes(with: system), "")

let ok = quickHotkeyReport(shortcut: cmdSemi, problem: nil, status: noErr, systemClash: false)
check("registered: the log and state name the real keys", ok.state == "registered cmd+;" && ok.log == ["registered cmd+; for quick record"], "\(ok)")
let taken = quickHotkeyReport(shortcut: cmdSemi, problem: nil, status: OSStatus(eventHotKeyExistsErr), systemClash: true)
check("a failure gives the OSStatus; a system clash is warned in the log and the state",
      taken.state == "failed cmd+; (OSStatus -9878) (also a system shortcut)" && taken.log.count == 2
        && taken.log[0].contains("also a system shortcut") && taken.log[1].contains("OSStatus -9878"), "\(taken)")
let fallback = quickHotkeyReport(shortcut: standard, problem: "shortcut \"shift+;\" not understood (x); using cmd+shift+;", status: noErr, systemClash: false)
check("a bad hand-edited value: logged, the default registered, and the state says so",
      fallback.state == "registered cmd+shift+; (the file's shortcut was not understood)" && fallback.log.first?.contains("shift+;") == true,
      "\(fallback)")

print("shortcut suite (Swift): \(failures) failing")
exit(failures == 0 ? 0 : 1)
