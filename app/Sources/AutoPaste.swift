// Auto-paste: once a quick take's text is on the clipboard, post ⌘V to the app in
// front, as VoiceInk does after dictation. Posting a keystroke needs the
// Accessibility grant; without it nothing is posted and the clipboard holds the text.

import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// What happens to a quick take's text once it is on the clipboard.
enum PasteDecision: Equatable {
    case paste
    /// Would paste, but macOS hasn't given this app Accessibility.
    case needsAccess
    case skip(String)
}

/// The rule, in the order a reader of the log would ask. Access comes last, so the
/// one-time Accessibility prompt only follows a take that would really have pasted.
func pasteDecision(wanted: Bool, refusal: String?, outcomeOK: Bool, newerTake: Bool, selfFrontmost: Bool,
                   access: Bool, deliveredTo: String? = nil, remoteScreenInFront: Bool = false) -> PasteDecision {
    if let deliveredTo { return .skip("the after-stop command delivered it to \(deliveredTo)") }
    if !wanted { return .skip("auto-paste is off in quick-record.json") }
    if let refusal { return .skip(refusal) }
    if !outcomeOK { return .skip("the after-stop command failed") }
    if newerTake { return .skip("a newer take has started") }
    if selfFrontmost { return .skip("\(AppIdentity.current.name) is the app in front") }
    if remoteScreenInFront { return .skip("Screen Sharing is the app in front; the text stays on the clipboard") }
    return access ? .paste : .needsAccess
}

@MainActor
enum AutoPaste {
    /// Whether macOS lets this process post keystrokes. A read: it never prompts.
    /// Run from a shell, it reports the terminal's grant, not the app's.
    static var hasAccess: Bool { AXIsProcessTrusted() }

    /// macOS's own "would like to control this computer" alert. It also adds the app,
    /// switched off, to Privacy & Security › Accessibility.
    static func askForAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    private static let askedKey = "autoPasteAccessRequested"
    static var asked: Bool { UserDefaults.standard.bool(forKey: askedKey) }
    static func markAsked() { UserDefaults.standard.set(true, forKey: askedKey) }

    /// Waits a moment for the clipboard and for any held modifier keys (the stop
    /// shortcut's ⌘, say) to be released, then posts ⌘V. Calls back with the app it
    /// went to, or nil when nothing was posted.
    static func post(done: @escaping (String?) -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            let deadline = Date().addingTimeInterval(1)
            while modifiersHeld(NSEvent.modifierFlags), Date() < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            let front = NSWorkspace.shared.frontmostApplication
            let target = front?.bundleIdentifier ?? front?.localizedName ?? "unknown app"
            done(postCommandV() ? target : nil)
        }
    }

    nonisolated static func modifiersHeld(_ flags: NSEvent.ModifierFlags) -> Bool {
        !flags.intersection([.command, .shift, .option, .control]).isEmpty
    }

    private static func postCommandV() -> Bool {
        let source = CGEventSource(stateID: .privateState)
        let command = CGKeyCode(kVK_Command)
        let v = currentLayoutKeyCode(for: "v") ?? CGKeyCode(kVK_ANSI_V)
        guard let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: command, keyDown: true),
              let vDown = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true),
              let vUp = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false),
              let cmdUp = CGEvent(keyboardEventSource: source, virtualKey: command, keyDown: false)
        else { return false }
        cmdDown.flags = .maskCommand
        vDown.flags = .maskCommand
        vUp.flags = .maskCommand
        cmdUp.flags = []
        for event in [cmdDown, vDown, vUp, cmdUp] {
            event.post(tap: .cghidEventTap)
            usleep(10_000)
        }
        return true
    }

    static func currentLayoutKeyCode(for character: String) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return keyCode(for: character, in: source)
    }

    /// The key that types `character` while ⌘ is held, in this layout. Read with ⌘
    /// down because "Dvorak - QWERTY ⌘" layouts turn into QWERTY then, and an app
    /// matches ⌘V by that character.
    nonisolated static func keyCode(for character: String, in source: TISInputSource) -> CGKeyCode? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            let commandState = UInt32((cmdKey >> 8) & 0xFF)
            for code in 0..<UInt16(128) {
                var dead: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), commandState, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
                if status == noErr, length > 0, String(utf16CodeUnits: chars, count: length) == character {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }
}
