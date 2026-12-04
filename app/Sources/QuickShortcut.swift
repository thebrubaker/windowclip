// The quick-take shortcut: `"shortcut"` in quick-record.json, e.g. "cmd+;".
// Twin of src/shortcut.ts; test/shortcut-suite holds both to one table.

import Carbon.HIToolbox
import Foundation

struct QuickShortcut: Equatable {
    let keyCode: UInt32
    /// Carbon modifier flags (cmdKey, shiftKey, optionKey, controlKey).
    let modifiers: UInt32
    /// Canonical text: modifiers in the order cmd, ctrl, opt, shift, then the key.
    let text: String

    static let defaultText = "cmd+shift+;"
    static let standard = QuickShortcut.parse(defaultText).shortcut!

    static let modifierNames: [(name: String, aliases: [String], flag: Int)] = [
        ("cmd", ["cmd", "command"], cmdKey),
        ("ctrl", ["ctrl", "control"], controlKey),
        ("opt", ["opt", "option", "alt"], optionKey),
        ("shift", ["shift"], shiftKey),
    ]

    /// Physical keys by their US-layout name.
    static let keys: [String: Int] = {
        var k: [String: Int] = [
            ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
            "/": kVK_ANSI_Slash, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "\\": kVK_ANSI_Backslash,
            "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "`": kVK_ANSI_Grave, "space": kVK_Space,
        ]
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
                       kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P,
                       kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
                       kVK_ANSI_Y, kVK_ANSI_Z]
        for (i, code) in letters.enumerated() { k[String(UnicodeScalar(UInt8(97 + i)))] = code }
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7,
                      kVK_ANSI_8, kVK_ANSI_9]
        for (i, code) in digits.enumerated() { k[String(i)] = code }
        let fkeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                     kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, code) in fkeys.enumerated() { k["f\(i + 1)"] = code }
        return k
    }()

    /// A shortcut, or why the text isn't one.
    static func parse(_ raw: String) -> (shortcut: QuickShortcut?, problem: String?) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // "+" is a separator, so a trailing "+" never names the key.
        let parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let key = parts.last, !key.isEmpty, !parts.dropLast().contains("") else {
            return (nil, "write it as modifiers and one key joined by +, like cmd+;")
        }
        var flags = 0
        var names: [String] = []
        for part in parts.dropLast() {
            guard let modifier = modifierNames.first(where: { $0.aliases.contains(part) }) else {
                return (nil, "\(part) is not a modifier (cmd, ctrl, opt, shift)")
            }
            guard flags & modifier.flag == 0 else { return (nil, "\(modifier.name) appears twice") }
            flags |= modifier.flag
            names.append(modifier.name)
        }
        if key == "esc" || key == "escape" { return (nil, "esc cancels a quick take, so it can't start one") }
        guard let code = keys[key] else { return (nil, "\(key) is not a key it knows (a-z, 0-9, ; ' , . / [ ] \\ - = `, space, f1-f20)") }
        guard flags & (cmdKey | controlKey | optionKey) != 0 else {
            return (nil, "it needs cmd, ctrl or opt, or it would take that key from every app")
        }
        let ordered = modifierNames.map(\.name).filter(names.contains)
        let shortcut = QuickShortcut(keyCode: UInt32(code), modifiers: UInt32(flags), text: (ordered + [key]).joined(separator: "+"))
        if shortcut.keyCode == UInt32(kVK_ANSI_R) && shortcut.modifiers == UInt32(cmdKey | optionKey) {
            return (nil, "cmd+opt+r is the picker's shortcut")
        }
        return (shortcut, nil)
    }

    /// True when an enabled system shortcut (System Settings › Keyboard Shortcuts) uses the same keys.
    func clashes(with system: [(keyCode: Int, modifiers: Int, enabled: Bool)]) -> Bool {
        let mask = cmdKey | shiftKey | optionKey | controlKey
        return system.contains { $0.enabled && $0.keyCode == Int(keyCode) && $0.modifiers & mask == Int(modifiers) }
    }

    static func systemShortcuts() -> [(keyCode: Int, modifiers: Int, enabled: Bool)] {
        var ref: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&ref) == noErr, let list = ref?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return list.map {
            ($0[kHISymbolicHotKeyCode as String] as? Int ?? -1,
             $0[kHISymbolicHotKeyModifiers as String] as? Int ?? 0,
             $0[kHISymbolicHotKeyEnabled as String] as? Bool ?? false)
        }
    }
}

/// What the app logs and publishes about the quick hotkey at launch.
func quickHotkeyReport(shortcut: QuickShortcut, problem: String?, status: OSStatus, systemClash: Bool) -> (log: [String], state: String) {
    var log: [String] = []
    if let problem { log.append("quick record: \(problem)") }
    if systemClash { log.append("quick record: \(shortcut.text) is also a system shortcut (System Settings › Keyboard › Keyboard Shortcuts); the system may get it first") }
    let state: String
    if status == noErr {
        log.append("registered \(shortcut.text) for quick record")
        state = "registered \(shortcut.text)"
    } else {
        log.append("could not register \(shortcut.text) for quick record (OSStatus \(status)); another app probably holds it")
        state = "failed \(shortcut.text) (OSStatus \(status))"
    }
    return (log, state + (problem != nil ? " (the file's shortcut was not understood)" : "") + (systemClash ? " (also a system shortcut)" : ""))
}
