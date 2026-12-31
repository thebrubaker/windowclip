// Whether there is a screen anyone could be looking at, and when one last came on. Caps Lock is a
// key people tap to wake a screen, and "capslock twice" must not take that for a quick take.
//
// In doubt the screen is on: a shortcut that sometimes does nothing is worse than a wake-up tap
// that gets through.

import AppKit

struct ScreenOn {
    /// How long after a screen comes on two presses still count as waking it. macOS counts a
    /// monitor as on before it shows a picture, and the tapping goes on until it does.
    static let settling: TimeInterval = 5

    struct Display: Equatable {
        var vendor: UInt32
        var model: UInt32
        var isAsleep = false

        /// What macOS runs in place of a screen when a Mac has none: 'unkn', 'virt'. A real
        /// monitor it can't identify is 'unkn' too, so both must match.
        var isStandIn: Bool { vendor == 0x756E_6B6E && model == 0x7669_7274 }
    }

    /// Why there is no screen to look at; nil when there is one, and when macOS won't say.
    static func whyNone(isLocked: Bool, displays: [Display]?) -> String? {
        if isLocked { return "the screen is locked" }
        guard let displays else { return nil }
        let screens = displays.filter { !$0.isStandIn }
        if screens.isEmpty { return "no screen is on" }
        return screens.allSatisfy(\.isAsleep) ? "the screen is asleep" : nil
    }

    private var wasOff = false
    private var lastOff = -TimeInterval.infinity

    /// The displays or the lock changed. `wentOnOrOff` when macOS says it was that, rather than
    /// a second display or a new resolution.
    mutating func changed(at time: TimeInterval, wentOnOrOff: Bool, isOff: Bool) {
        if wentOnOrOff || isOff || wasOff { lastOff = time }
        wasOff = isOff
    }

    /// Why two presses, the first at `first`, are only someone waking the screen; nil when they aren't.
    func whyWaking(first: TimeInterval, whyNone: String?) -> String? {
        if let whyNone { return whyNone }
        let on = first - lastOff
        guard on < Self.settling else { return nil }
        return String(format: "the screen came on %.1f s before, under the %.0f s it is given", max(0, on), Self.settling)
    }
}

// MARK: - Asking macOS

extension ScreenOn {
    static func whyNoneNow() -> String? { whyNone(isLocked: isLocked, displays: displays) }

    /// Not in Apple's headers, and gone while the screen is unlocked.
    private static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private static var displays: [Display]? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).map {
            Display(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0), isAsleep: CGDisplayIsAsleep($0) != 0)
        }
    }
}

/// Says when the displays or the lock change, for as long as it is kept.
final class ScreenWatch {
    private let heard: @MainActor (_ wentOnOrOff: Bool) -> Void

    init(_ heard: @escaping @MainActor (_ wentOnOrOff: Bool) -> Void) {
        self.heard = heard
        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wentOnOrOff), name: name, object: nil)
        }
        // Held back from an app that isn't in front unless asked for at once.
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(wentOnOrOff), name: Notification.Name(name), object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    // macOS posts all of these on the main thread.
    @objc private func displaysChanged() { MainActor.assumeIsolated { heard(false) } }
    @objc private func wentOnOrOff() { MainActor.assumeIsolated { heard(true) } }
}
