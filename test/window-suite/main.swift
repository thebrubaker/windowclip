import AppKit
import ObjectiveC
import SwiftUI

// The shipping PillController and SetupController, with AppKit's calls that show
// a window, take focus or hide the app replaced before either is made. The panels
// are built but never ordered in. That the pill really stays on screen through
// hide and unhide is AppKit's part, and needs a real screen to see.

enum SessionSource: Equatable {
    case human
    case agent(label: String)
    var isAgent: Bool { self != .human }
    var label: String? {
        if case let .agent(label) = self { return label }
        return nil
    }
}

var notes: [String] = []
func note(_ message: String) { notes.append(message) }

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("  \(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    if !ok { failures += 1 }
}

func finish() -> Never {
    print(failures == 0 ? "window suite: all passed" : "window suite: \(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}

func replace(_ type: AnyClass, _ selector: Selector, _ block: Any) {
    guard let method = class_getInstanceMethod(type, selector) else {
        print("  FAIL  no \(selector) to replace; stopping before anything could show")
        exit(1)
    }
    method_setImplementation(method, imp_implementationWithBlock(block))
}

/// Each hide and unhide, with whether the pill's panel would go with it.
var calls: [String] = []
@MainActor func pillPanel() -> PillPanel? { NSApp.windows.lazy.compactMap { $0 as? PillPanel }.first }

/// The window that would have the keyboard.
weak var keyWindow: NSWindow?
let makeKey: @convention(block) (NSWindow) -> Void = { keyWindow = $0 }
let isKey: @convention(block) (NSWindow) -> Bool = { $0 === keyWindow }

let one: @convention(block) (NSWindow) -> Void = { _ in }
let two: @convention(block) (NSWindow, Any?) -> Void = { _, _ in }
let activateIgnoring: @convention(block) (NSApplication, Bool) -> Void = { _, _ in calls.append("activate") }
let activate: @convention(block) (NSApplication) -> Void = { _ in calls.append("activate") }
let hide: @convention(block) (NSApplication, Any?) -> Void = { _, _ in
    MainActor.assumeIsolated {
        let stays = NSApp.windows.contains { $0 is PillPanel && !$0.canHide }
        calls.append("hide(pill \(stays ? "stays" : "goes"))")
    }
}
let unhide: @convention(block) (NSApplication) -> Void = { _ in calls.append("unhide") }
let reallyOrderOut = unsafeBitCast(class_getMethodImplementation(NSWindow.self, #selector(NSWindow.orderOut(_:))),
                                   to: (@convention(c) (NSWindow, Selector, Any?) -> Void).self)
let orderOut: @convention(block) (NSWindow, Any?) -> Void = { window, sender in
    if window is PillPanel { calls.append("pill out") }
    reallyOrderOut(window, #selector(NSWindow.orderOut(_:)), sender)
}

/// Counts the setup windows freed.
final class Tracker { deinit { freed += 1 } }
var freed = 0
var trackerKey: UInt8 = 0

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
replace(NSWindow.self, #selector(NSWindow.orderFrontRegardless), one)
replace(NSWindow.self, #selector(NSWindow.makeKeyAndOrderFront(_:)), two)
replace(NSWindow.self, #selector(NSWindow.orderFront(_:)), two)
replace(NSWindow.self, #selector(NSWindow.orderOut(_:)), orderOut)
replace(NSWindow.self, #selector(NSWindow.makeKey), makeKey)
replace(NSWindow.self, #selector(getter: NSWindow.isKeyWindow), isKey)
replace(NSApplication.self, #selector(NSApplication.activate(ignoringOtherApps:)), activateIgnoring)
replace(NSApplication.self, #selector(NSApplication.activate as (NSApplication) -> () -> Void), activate)
replace(NSApplication.self, #selector(NSApplication.hide(_:)), hide)
replace(NSApplication.self, #selector(NSApplication.unhideWithoutActivation), unhide)

@MainActor func closingSetup(_ pill: PillController?) -> [String] {
    let setup = SetupController()
    setup.show()
    calls = []
    setup.close()
    return calls
}

/// Each state a pill can show, and whether it is a live take's.
var pillStates: [(name: String, state: PillState, isLive: Bool)] = []

@MainActor func pillCases() {
    let url = URL(fileURLWithPath: "/tmp/take.mp4")
    let stays = ["hide(pill stays)", "unhide"], goes = ["hide(pill goes)"]
    pillStates = [
        ("starting", .starting, true),
        ("countdown", .countdown(remaining: 3, appName: "App"), true),
        ("recording", .recording(elapsed: 5), true),
        ("saved", .saved(url: url, duration: 5), false),
        ("transcribing", .finishing(url: url, duration: 5, status: "Transcribing…", done: false), false),
        ("no mic", .noMic(wanted: ["Mic"]), false),
    ]
    check("no pill yet: closing setup hides the app", closingSetup(nil) == goes, "\(calls)")

    let pill = PillController()
    for (name, state, isLive) in pillStates {
        let want = isLive ? stays : goes
        for (how, set) in [("shown", { pill.show($0) }), ("updated to", pill.update)] as [(String, (PillState) -> Void)] {
            set(state)
            let got = closingSetup(pill)
            check("pill \(how) \(name), setup closes", got == want, "\(got), want \(want)")
            check("pill \(how) \(name): hiding the app takes it again afterwards", pillPanel()?.canHide == true)
        }
    }
    pill.show(.recording(elapsed: 1))
    pill.hide()
    check("a take that ended: closing setup hides the app", closingSetup(pill) == goes, "\(calls)")
    check("nothing was shown", NSApp.windows.allSatisfy { !$0.isVisible })
}

@MainActor func redButton() {
    let setup = SetupController()
    for round in 1...5 {
        let known = Set(NSApp.windows.map(ObjectIdentifier.init))
        autoreleasepool {
            setup.show()
            if round == 1 {
                let made = NSApp.windows.first { $0 is SetupWindow && !known.contains(ObjectIdentifier($0)) }
                guard let made else { check("setup made its window", false); finish() }
                objc_setAssociatedObject(made, &trackerKey, Tracker(), .OBJC_ASSOCIATION_RETAIN)
            }
        }
        autoreleasepool {
            // What the red button does once it is pressed.
            NSApp.windows.first { objc_getAssociatedObject($0, &trackerKey) != nil }?.close()
        }
        for _ in 0..<3 { autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) } }
        check("red button, round \(round): the window setup still holds is alive", freed == 0, "\(freed) freed")
        // Going on would touch the freed window.
        if freed > 0 { finish() }
    }
    check("nothing was shown", NSApp.windows.allSatisfy { !$0.isVisible })
}

MainActor.assumeIsolated {
    if CommandLine.arguments.contains("--stall") { stallChild() }
    // WINDOW_SUITE_CASES=carry: picking up a recording from the saved pill, alone.
    if ProcessInfo.processInfo.environment["WINDOW_SUITE_CASES"] == "carry" {
        FakeDrag.install()
        carryCases()
        finish()
    }
    pillCases()
    redButton()
    pointingCases()
    iconCases()
    settingsCases()
    pickerCases()
    barCases()
    exitCases()
    placeCases()
    frontCases()
    carryCases()
    stallCase()
}
finish()
