// Hears Caps Lock pressed twice, for the quick-take shortcut "capslock twice".
//
// It listens to the keyboard device and not to key events. macOS drops a press that would turn
// Caps Lock on unless it is held for 75 ms or so, and a dropped press sends no event at all.
// The device is asked for one key, Caps Lock, so no other key ever reaches the app. Nothing is
// held back: each press still does what it always did. When macOS dropped just one press of a
// double press, Caps Lock is left the wrong way round, and is put back as it was.
//
// It needs Accessibility (or Input Monitoring) and never asks for it. Opening a keyboard without
// either makes macOS ask, so `access` is always checked first.

import AVFAudio
import Carbon.HIToolbox
import IOKit.hid
import IOKit.hidsystem

/// One press or release, on the main run loop, stamped by the keyboard's own driver.
private func capsLockCallback(_ context: UnsafeMutableRawPointer?, _ result: IOReturn, _ sender: UnsafeMutableRawPointer?,
                              _ value: IOHIDValue) {
    guard let context else { return }
    let key = Unmanaged<CapsLockKey>.fromOpaque(context).takeUnretainedValue()
    let isDown = IOHIDValueGetIntegerValue(value) != 0
    let time = AVAudioTime.seconds(forHostTime: IOHIDValueGetTimeStamp(value))
    MainActor.assumeIsolated { key.key(isDown: isDown, at: time) }
}

@MainActor
final class CapsLockKey {
    /// What it asks macOS. Tests answer instead.
    struct System {
        /// The exact question, about 12 ms. Asked before a keyboard is opened.
        var access: () -> Bool = { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
        /// A cheap look, for when it is already listening.
        var accessibility: () -> Bool = { AXIsProcessTrusted() }
        /// While a password is being typed macOS lets no other app hear the keyboard.
        var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
        var open: @MainActor (CapsLockKey) -> IOReturn = { $0.openKeyboards() }
        var noScreen: () -> String? = { ScreenOn.whyNoneNow() }
        var watchScreens: @MainActor (@escaping @MainActor (_ wentOnOrOff: Bool) -> Void) -> AnyObject? = { ScreenWatch($0) }
        /// The clock the presses are stamped on.
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var light: () -> Bool = { CGEventSource.flagsState(.hidSystemState).contains(.maskAlphaShift) }
        var setLight: (Bool) -> Void = { _ = IOHIDSetModifierLockState(0, Int32(kIOHIDCapsLockState), $0) }
        var after: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
        }
    }

    /// The only key a keyboard is asked for.
    nonisolated static let theKey = [
        kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad, kIOHIDElementUsageKey: kHIDUsage_KeyboardCapsLock,
    ]
    static let needsAccess = "it needs Accessibility, in System Settings › Privacy & Security › Accessibility"
    static let secureInputOn = "an app has secure input on, as while a password is typed"

    var system = System()
    /// One line for each double press and each near miss, with the time between: what `limit` is set from.
    var note: (String) -> Void = { _ in }
    /// Whether a double press now ends a take. If so it counts whatever the screens are doing.
    var endsTake: () -> Bool = { false }
    /// Why it can't hear the key; nil while it can, or while nothing wants it.
    private(set) var problem: String?

    private var onTwice: (() -> Void)?
    private var rule = CapsLockTwice()
    private var lastDown = -TimeInterval.infinity
    private var gap = TimeInterval.infinity
    private var screen = ScreenOn()
    private var screenWatch: AnyObject?
    /// Caps Lock when the key was last left alone, and just before the press that may be the first
    /// of two. Not read at that press: turning Caps Lock off takes effect at once.
    private var lightAtRest = false
    private var lightBefore = false
    private var listening = false
    private var refused: IOReturn = kIOReturnSuccess
    private var manager: IOHIDManager?

    var isWanted: Bool { onTwice != nil }

    func start(onTwice: @escaping () -> Void) {
        self.onTwice = onTwice
        if screenWatch == nil {
            screenWatch = system.watchScreens { [weak self] in self?.screensChanged(wentOnOrOff: $0) }
            screensChanged(wentOnOrOff: false)
        }
        refresh()
    }

    func stop() {
        onTwice = nil
        close()
        problem = nil
    }

    /// Looks again at whether it can hear the key, and starts listening once it may.
    func refresh() {
        guard isWanted else { return }
        guard listening && system.accessibility() || system.access() else {
            close()
            problem = Self.needsAccess
            return
        }
        if !listening {
            listening = true
            lightAtRest = system.light()
            refused = system.open(self)
        }
        problem = refused != kIOReturnSuccess
            ? "macOS refused a keyboard (0x\(String(UInt32(bitPattern: refused), radix: 16)))"
            : system.secureInput() ? Self.secureInputOn : nil
    }

    func key(isDown: Bool, at time: TimeInterval) {
        if isDown {
            gap = time - lastDown
            lastDown = time
            if rule.down(at: time) { lightBefore = lightAtRest }
        } else if rule.up(at: time) {
            let waking = endsTake() ? nil : screen.whyWaking(first: lastDown - gap, whyNone: system.noScreen())
            note("caps lock pressed twice, \(Self.ms(gap)) apart" + (waking.map { ": ignored, \($0)" } ?? ""))
            lightAtRest = lightBefore
            system.after(Self.settling) { [weak self] in self?.putBackLight() }
            if waking == nil { onTwice?() }
        } else {
            system.after(Self.settling) { [weak self] in self.map { $0.lightAtRest = $0.system.light() } }
            if gap > CapsLockTwice.limit, gap <= CapsLockTwice.limit * 2 {
                note("caps lock pressed twice, \(Self.ms(gap)) apart: over the \(Self.ms(CapsLockTwice.limit)) limit, so not a quick take")
            }
        }
    }

    private func screensChanged(wentOnOrOff: Bool) {
        screen.changed(at: system.now(), wentOnOrOff: wentOnOrOff, isOff: system.noScreen() != nil)
    }

    /// How long after the key comes up until the light says what that press did.
    private static let settling: TimeInterval = 0.05

    private func putBackLight() {
        let wanted = lightBefore
        guard system.light() != wanted else { return }
        system.setLight(wanted)
        system.after(Self.settling) { [weak self] in
            guard let self else { return }
            let back = system.light() == wanted
            note("macOS counted one of the two presses; caps lock \(back ? "put back" : "could not be put back") \(wanted ? "on" : "off")")
        }
    }

    private static func ms(_ time: TimeInterval) -> String { "\(Int((time * 1000).rounded())) ms" }

    private func close() {
        if let manager { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        manager = nil
        listening = false
        refused = kIOReturnSuccess
        rule = CapsLockTwice()
    }

    /// Every keyboard there is, and each one that connects later.
    private func openKeyboards() -> IOReturn {
        let none = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, none)
        self.manager = manager
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ] as CFDictionary)
        IOHIDManagerSetInputValueMatching(manager, Self.theKey as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(manager, capsLockCallback, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        return IOHIDManagerOpen(manager, none)
    }
}
