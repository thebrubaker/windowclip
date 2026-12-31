import AppKit
import AVFAudio

// Caps Lock tapped to wake a screen: "capslock twice" must not record then. The screens are
// made up, and no display, lock or key is touched.

/// Stands in for macOS's screens, in the terms ScreenOn asks for them.
@MainActor private final class Screens {
    static let monitor = ScreenOn.Display(vendor: 0x610, model: 0xA044)
    static let standIn = ScreenOn.Display(vendor: 0x756E_6B6E, model: 0x7669_7274)

    var now = 0.0, isLocked = false, displays: [ScreenOn.Display]? = [monitor]
    var heard: (@MainActor (Bool) -> Void)?
    var watches = 0

    var whyNone: String? { ScreenOn.whyNone(isLocked: isLocked, displays: displays) }

    func show(_ displays: [ScreenOn.Display], at time: Double) { now = time; self.displays = displays; heard?(false) }
    func sleep(at time: Double) { now = time; displays = displays?.map { var d = $0; d.isAsleep = true; return d }; heard?(true) }
    func wake(at time: Double) { now = time; displays = displays?.map { var d = $0; d.isAsleep = false; return d }; heard?(true) }
    func lock(at time: Double) { now = time; isLocked = true; heard?(true) }
    func unlock(at time: Double) { now = time; isLocked = false; heard?(true) }
}

extension CapsLockKey.System {
    /// For the cases that aren't about screens.
    mutating func screenStaysOn() {
        noScreen = { nil }
        watchScreens = { _ in NSObject() }
        now = { 0 }
    }
}

/// A listener on made-up screens that counts the takes it starts and ends.
@MainActor private final class Desk {
    let screens = Screens(), key = CapsLockKey()
    var starts = 0, stops = 0, isRecording = false, notes: [String] = []
    var light = false, dropsNextOn = false, later: [@MainActor () -> Void] = []

    init(_ displays: [ScreenOn.Display] = [Screens.monitor]) {
        screens.displays = displays
        key.system.access = { true }
        key.system.accessibility = { true }
        key.system.secureInput = { false }
        key.system.open = { _ in kIOReturnSuccess }
        key.system.light = { [unowned self] in light }
        key.system.setLight = { [unowned self] in light = $0 }
        key.system.after = { [unowned self] _, work in later.append(work) }
        key.system.now = { [screens] in screens.now }
        key.system.noScreen = { [screens] in screens.whyNone }
        key.system.watchScreens = { [screens] in screens.heard = $0; screens.watches += 1; return NSObject() }
        key.note = { [unowned self] in notes.append($0) }
        key.endsTake = { [unowned self] in isRecording }
        start()
    }

    func start() {
        key.start { [unowned self] in
            if isRecording { stops += 1 } else { starts += 1 }
            isRecording.toggle()
        }
    }

    func tap(_ time: Double, held: Double = 0.05) {
        key.key(isDown: true, at: time)
        key.key(isDown: false, at: time + held)
    }

    func twice(_ time: Double, apart: Double = 0.2) { tap(time); tap(time + apart) }

    var ignored: [String] { notes.filter { $0.contains(": ignored, ") } }
}

@MainActor func capsWakeCases() {
    let on = Screens.monitor, standIn = Screens.standIn, settling = ScreenOn.settling
    var asleep = on
    asleep.isAsleep = true

    func screen(_ name: String, _ displays: [ScreenOn.Display]?, locked: Bool = false, _ expected: String?) {
        let got = ScreenOn.whyNone(isLocked: locked, displays: displays)
        check("screen: \(name)", got == expected, got ?? "on")
    }
    screen("a monitor is a screen", [on], nil)
    screen("what macOS runs with no monitor isn't", [standIn], "no screen is on")
    screen("no display at all isn't", [], "no screen is on")
    screen("a monitor beside the stand-in is", [standIn, on], nil)
    screen("a monitor macOS can't identify is", [.init(vendor: standIn.vendor, model: 0x717)], nil)
    screen("another app's virtual display is", [.init(vendor: 0, model: standIn.model)], nil)
    screen("macOS not saying counts as on", nil, nil)
    screen("asleep isn't on", [asleep], "the screen is asleep")
    screen("asleep beside the stand-in isn't", [standIn, asleep], "the screen is asleep")
    screen("one of two asleep still leaves one", [asleep, on], nil)
    screen("locked isn't on", [on], locked: true, "the screen is locked")

    // 2026-12-31, 10:31:57: no monitor, seven taps in about a second. It started two takes.
    var d = Desk([standIn])
    for time in [100, 100.165, 100.66, 100.69, 101.0, 101.1, 101.4] { d.tap(time, held: 0.02) }
    check("caps wake: seven taps with no screen start nothing", d.starts == 0 && d.stops == 0, "\(d.starts) starts")
    check("caps wake: and each double press leaves one line that says why",
          d.ignored.count == 3 && d.ignored[0] == "caps lock pressed twice, 165 ms apart: ignored, no screen is on"
            && d.notes.filter { $0.contains("pressed twice") && !$0.contains("over the") }.count == 3, "\(d.notes)")

    // 2026-12-30, 09:07:30: two taps 0.2 s after the monitor came on. It recorded for 12 s.
    d = Desk([standIn])
    d.screens.show([on], at: 100)
    d.twice(100.2, apart: 0.21)
    check("caps wake: just after a monitor comes on starts nothing, and says so",
          d.starts == 0 && d.notes == ["caps lock pressed twice, 210 ms apart: ignored, the screen came on 0.2 s before, under the 5 s it is given"], "\(d.notes)")
    d.twice(100 + settling - 0.1)
    check("caps wake: a first press inside that time starts nothing, though the second is past it", d.starts == 0, "\(d.starts)")
    d.twice(100 + settling)
    check("caps wake: and after it, it records", d.starts == 1, "\(d.starts)")

    d = Desk([standIn])
    d.tap(99.9)
    d.screens.show([on], at: 100)
    d.tap(100.05)
    check("caps wake: a tap with the screen off never pairs with one after", d.starts == 0 && d.ignored.count == 1, "\(d.notes)")

    d = Desk()
    d.tap(100); d.screens.show([standIn], at: 100.1); d.tap(100.2)
    check("caps wake: nor the screen going off between the two", d.starts == 0, "\(d.starts)")

    d = Desk()
    d.screens.sleep(at: 100); d.twice(110)
    let sleeping = d.starts
    d.screens.wake(at: 120); d.twice(121)
    check("caps wake: a screen asleep, or just awake, starts nothing", sleeping == 0 && d.starts == 0 && d.ignored.count == 2, "\(d.notes)")
    d.twice(120 + settling)
    check("caps wake: awake for a while, it records", d.starts == 1, "\(d.starts)")

    d = Desk()
    d.screens.lock(at: 100); d.twice(110)
    let locked = d.starts
    d.screens.unlock(at: 120); d.twice(121)
    check("caps wake: locked, or just unlocked, starts nothing", locked == 0 && d.starts == 0 && d.ignored.count == 2, "\(d.notes)")

    // The notice of a sleep can come while the display still reads awake.
    d = Desk()
    d.screens.now = 100; d.screens.heard?(true); d.twice(101)
    check("caps wake: macOS's own word that the screen went off or on is enough", d.starts == 0, "\(d.starts)")

    d = Desk([standIn])
    d.isRecording = true; d.twice(100)
    check("caps wake: with a take running it ends it, screen or no screen", d.stops == 1 && d.ignored.isEmpty, "\(d.stops) \(d.notes)")
    d.twice(101)
    check("caps wake: and the next double press starts nothing", d.starts == 0 && d.ignored.count == 1, "\(d.starts) \(d.notes)")

    d = Desk()
    d.tap(100); d.key.key(isDown: true, at: 100.2)
    let before = d.starts
    d.key.key(isDown: false, at: 100.25)
    check("caps wake: with a screen on it records as the second press is let go, waiting for nothing",
          before == 0 && d.starts == 1 && d.notes == ["caps lock pressed twice, 200 ms apart"], "\(d.starts) \(d.notes)")

    d = Desk()
    d.screens.show([on, on], at: 100); d.twice(100.1)
    check("caps wake: a second monitor coming on, or a new resolution, holds nothing up", d.starts == 1, "\(d.notes)")
    d = Desk([on, on])
    d.screens.show([on], at: 100); d.twice(100.1)
    check("caps wake: nor one of two going off", d.starts == 1, "\(d.notes)")

    // Let go while Screen Sharing is in front, and the monitor comes on meanwhile.
    d = Desk([standIn])
    d.key.stop(); d.screens.show([on], at: 100); d.start(); d.twice(101)
    check("caps wake: the screens are watched while the key is let go, and once", d.starts == 0 && d.screens.watches == 1, "\(d.starts), \(d.screens.watches) watches")

    d = Desk([standIn])
    d.tap(100); d.key.key(isDown: true, at: 100.2)
    d.light = true  // macOS counted the second press only
    d.key.key(isDown: false, at: 100.3)
    let work = d.later; d.later = []; work.forEach { $0() }
    check("caps wake: ignored, it still puts Caps Lock's light back", d.light == false && d.starts == 0, "light \(d.light)")

    // The real watcher, on notices posted inside this process. The lock's two go to every app on
    // the Mac, so they are never posted here.
    var heard: [Bool] = []
    let watch = ScreenWatch { heard.append($0) }
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    check("caps wake: it hears the displays change, sleep and wake", heard == [false, true, true], "\(heard)")
    withExtendedLifetime(watch) {}

    let ahead = AVAudioTime.seconds(forHostTime: mach_absolute_time()) - CapsLockKey.System().now()
    check("caps wake: presses and screens are timed on one clock", abs(ahead) < 0.1, "\(ahead) s apart")
}
