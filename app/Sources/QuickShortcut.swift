// The quick-take shortcuts: `"shortcut"` in quick-record.json, e.g. "cmd+;" or ["cmd+;", "f19"].
// "capslock twice" is the one that isn't a key combination: CapsLockKey.swift hears it.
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

    static let capsLockTwice = QuickShortcut(keyCode: UInt32(kVK_CapsLock), modifiers: 0, text: "capslock twice")
    static let capsLockTwiceNames: Set<String> = ["capslock twice", "caps lock twice"]
    var isCapsLockTwice: Bool { self == Self.capsLockTwice }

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

    /// Keys no keyboard types text with and no app uses, so they may start a take alone.
    static let standalone: Set<String> = Set((13...20).map { "f\($0)" })

    /// The file's `"shortcut"`: absent, one string, or a list of them. Every usable
    /// entry is kept; with none left, the default.
    static func parseList(_ value: Any?) -> (shortcuts: [QuickShortcut], problems: [String]) {
        switch value {
        case nil, is NSNull:
            return ([standard], [])
        case let text as String:
            let parsed = parse(text)
            if let shortcut = parsed.shortcut { return ([shortcut], []) }
            return ([standard], ["shortcut \"\(text)\" not understood (\(parsed.problem ?? "?")); using \(defaultText)"])
        case let list as [Any]:
            var shortcuts: [QuickShortcut] = []
            var problems: [String] = []
            for (i, entry) in list.enumerated() {
                guard let text = entry as? String else {
                    problems.append("shortcut entry \(i + 1) is not text; skipped")
                    continue
                }
                let parsed = parse(text)
                guard let shortcut = parsed.shortcut else {
                    problems.append("shortcut \"\(text)\" not understood (\(parsed.problem ?? "?")); skipped")
                    continue
                }
                if shortcuts.contains(where: { $0.text == shortcut.text }) {
                    problems.append("shortcut \"\(text)\" repeats \"\(shortcut.text)\" earlier in the list; skipped")
                    continue
                }
                shortcuts.append(shortcut)
            }
            if shortcuts.isEmpty {
                problems.append("no usable shortcut in the list; using \(defaultText)")
                shortcuts = [standard]
            }
            return (shortcuts, problems)
        case let other?:
            return ([standard], ["shortcut \(other) is not text; using \(defaultText)"])
        }
    }

    /// A shortcut, or why the text isn't one.
    static func parse(_ raw: String) -> (shortcut: QuickShortcut?, problem: String?) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if capsLockTwiceNames.contains(text) { return (capsLockTwice, nil) }
        if text.contains("capslock") || text.contains("caps lock") {
            return (nil, "caps lock works only alone and pressed twice; write it as \(capsLockTwice.text)")
        }
        // "+" is a separator, so a trailing "+" never names the key.
        let parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let key = parts.last, !key.isEmpty, !parts.dropLast().contains("") else {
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
        guard flags & (cmdKey | controlKey | optionKey) != 0 || standalone.contains(key) else {
            return (nil, "it needs cmd, ctrl or opt, or it would take that key from every app; f13-f20 can go alone")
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

/// One quick-take key as the app tried to register it.
struct QuickRegistration {
    let shortcut: QuickShortcut
    var status: OSStatus
    let systemClash: Bool
    /// Why Caps Lock can't be heard; nil when it can, and for every other key.
    var problem: String?
}

/// What the app logs and publishes about the quick hotkeys at launch.
func quickHotkeyReport(_ registrations: [QuickRegistration], problems: [String]) -> (log: [String], state: String) {
    var log = problems.map { "quick record: \($0)" }
    var states: [String] = []
    for r in registrations {
        let keys = r.shortcut.text
        if r.systemClash { log.append("quick record: \(keys) is also a system shortcut (System Settings › Keyboard › Keyboard Shortcuts); the system may get it first") }
        if let problem = r.problem {
            log.append("can't hear \(keys) for quick record: \(problem)")
            states.append("failed \(keys) (\(problem))")
        } else if r.status == noErr {
            log.append("registered \(keys) for quick record")
            states.append("registered \(keys)" + (r.systemClash ? " (also a system shortcut)" : ""))
        } else {
            log.append("could not register \(keys) for quick record (OSStatus \(r.status)); another app probably holds it")
            states.append("failed \(keys) (OSStatus \(r.status))" + (r.systemClash ? " (also a system shortcut)" : ""))
        }
    }
    return (log, states.joined(separator: ", ") + (problems.isEmpty ? "" : " (the file's shortcut was not understood)"))
}
