// HotkeyManager — global hotkeys via Carbon's RegisterEventHotKey.
//
// Why Carbon and not a CGEventTap: an event tap needs Accessibility permission,
// and this app deliberately introduces ZERO new permission types. RegisterEventHotKey
// needs none, and it consumes the keystroke so the frontmost app never sees it.
// The one shortcut Carbon can't register is Caps Lock pressed twice; CapsLockKey hears that.
//
// Two hotkeys, with very different lifetimes:
//   ⌥⌘R — registered for the life of the app. Summons the picker; stops a session.
//   Esc — registered ONLY while a session's pill is up, and unregistered the
//         moment it ends. Esc is far too important to hold globally; hijacking
//         it outside the ~seconds a pill is on screen would be hostile.

import AppKit
import Carbon.HIToolbox

/// Carbon hands us a raw C callback, so the dispatch table has to be reachable
/// from a global function — hence the singleton.
private func hotkeyCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    var id = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &id
    )
    guard status == noErr else { return status }
    let fired = id.id
    // Carbon dispatches on the main run loop, so we're already on the main thread.
    MainActor.assumeIsolated { HotkeyManager.shared.fire(fired) }
    return noErr
}

@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    enum Binding: UInt32 {
        /// ⌥⌘R — summon the picker, or stop an active session.
        case toggle = 1
        /// Esc — cancel the countdown / stop the recording. Session-scoped.
        case escape = 2
        /// ⌘⇧; — start a quick record of the screen under the pointer, or stop it.
        /// Registered only when `quick-record.json` turns quick record on.
        case quick = 3

        var keyCode: UInt32 {
            switch self {
            case .toggle: return UInt32(kVK_ANSI_R)
            case .escape: return UInt32(kVK_Escape)
            case .quick: return UInt32(kVK_ANSI_Semicolon)
            }
        }

        var modifiers: UInt32 {
            switch self {
            case .toggle: return UInt32(cmdKey | optionKey)
            case .escape: return 0
            case .quick: return UInt32(cmdKey | shiftKey)
            }
        }
    }

    /// The quick-take keys from quick-record.json; empty is ⌘⇧;. Every one fires `.quick`.
    var quickShortcuts: [QuickShortcut] = []
    /// One OSStatus per quick shortcut from the last registration attempt, in order.
    private(set) var quickStatuses: [OSStatus] = []
    let capsLock = CapsLockKey()

    private var handlerRef: EventHandlerRef?
    private var registered: [Binding: [EventHotKeyRef]] = [:]
    private var actions: [Binding: () -> Void] = [:]

    private init() {}

    /// Installs the shared Carbon event handler. Safe to call more than once.
    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetApplicationEventTarget(), hotkeyCallback, 1, &spec, nil, &handlerRef)
    }

    @discardableResult
    func register(_ binding: Binding, action: @escaping () -> Void) -> Bool {
        // The dev copy runs beside the installed one and grabs no keys, Esc included.
        guard AppIdentity.current.registersHotkeys else { return false }
        installHandlerIfNeeded()
        actions[binding] = action
        guard registered[binding] == nil else { return true }

        let id = EventHotKeyID(signature: OSType(0x7374_6773 /* 'stgs' */), id: binding.rawValue)
        let keys: [(code: UInt32, modifiers: UInt32)] = binding == .quick && !quickShortcuts.isEmpty
            ? quickShortcuts.map { ($0.keyCode, $0.modifiers) }
            : [(binding.keyCode, binding.modifiers)]
        var refs: [EventHotKeyRef] = []
        let statuses = keys.map { key in
            if key.code == QuickShortcut.capsLockTwice.keyCode {
                capsLock.note = { Log.write("app", $0) }
                capsLock.start(onTwice: action)
                return noErr
            }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(key.code, key.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else {
                // Most likely another app already owns this combination.
                note("hotkey \(binding) registration failed (OSStatus \(status)) — is it taken?")
            }
            return status
        }
        if binding == .quick { quickStatuses = statuses }
        guard statuses.contains(noErr) else { return false }
        registered[binding] = refs
        return true
    }

    func unregister(_ binding: Binding) {
        for ref in registered.removeValue(forKey: binding) ?? [] { UnregisterEventHotKey(ref) }
        if binding == .quick { capsLock.stop() }
    }

    /// Registers a binding again with the action it last had; false when it never had one or the keys are taken.
    @discardableResult
    func reregister(_ binding: Binding) -> Bool {
        guard let action = actions[binding] else { return false }
        return register(binding, action: action)
    }

    func isRegistered(_ binding: Binding) -> Bool { registered[binding] != nil }

    fileprivate func fire(_ raw: UInt32) {
        guard let binding = Binding(rawValue: raw) else { return }
        actions[binding]?()
    }
}
