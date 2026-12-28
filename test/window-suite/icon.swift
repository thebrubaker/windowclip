import AppKit

// The menu bar icon: what each press means, where it is, its short menu, and choosing that a
// click on it began. A button of its own stands in for the one in the menu bar, because making
// a real status item would show it. That macOS hands presses over as these events, and what
// the open menu looks like, need a real menu bar to see.

func pressed(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                       eventNumber: 0, clickCount: 1, pressure: 1)!
}

/// A row as its drawing has it: its name, then its keys.
@MainActor func rows(_ menu: NSMenu) -> [String] {
    menu.items.map { item in
        guard !item.isSeparatorItem else { return "-" }
        let keys = item.keyEquivalent.isEmpty ? "" : " \(item.keyEquivalentModifierMask == .command ? "⌘" : "?")\(item.keyEquivalent.uppercased())"
        return (item.state == .on ? "✓ " : "") + item.title + keys
    }
}

@MainActor func iconCases() {
    typealias Press = StatusIcon.Press
    let presses: [(String, NSEvent?, Press)] = [
        ("a left press", pressed(.leftMouseUp), .click),
        ("a right press", pressed(.rightMouseUp), .menu),
        ("a control press", pressed(.leftMouseUp, .control), .menu),
        ("one with control and another key", pressed(.leftMouseUp, [.control, .shift]), .menu),
        ("one with option", pressed(.leftMouseUp, .option), .click),
        ("VoiceOver's press, which has no event", nil, .click),
        ("one from the keyboard", NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49), .click),
    ]
    for (name, event, want) in presses { check("\(name) is a \(want)", StatusIcon.press(event) == want, "\(StatusIcon.press(event))") }

    // Two displays, the second to the right and lower, in AppKit's coordinates.
    let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: -300, width: 1000, height: 800)]
    let frame = CGRect(x: 1000, y: 876, width: 34, height: 24)
    let place = StatusIcon.place(frame, clickedAt: CGPoint(x: 1010, y: 890), on: screens)
    check("the icon is where its window is", place == CGRect(x: 1000, y: 0, width: 34, height: 24), "\(String(describing: place))")
    let edge = StatusIcon.place(frame, clickedAt: CGPoint(x: 1010, y: 900), on: screens)
    check("a press at the very top of the screen counts", edge == place, "\(String(describing: edge))")
    let other = StatusIcon.place(frame, clickedAt: CGPoint(x: 2000, y: 490), on: screens)
    check("clicked on the other display, it is round the pointer there", other == CGRect(x: 1983, y: 400, width: 34, height: 24), "\(String(describing: other))")
    let unknown = StatusIcon.place(.zero, clickedAt: CGPoint(x: 500, y: 880), on: screens)
    check("and so it is when AppKit has no frame for it", unknown.map { $0.contains(CGPoint(x: 500, y: 20)) && $0.minY == 0 && $0.width == 24 } == true, "\(String(describing: unknown))")

    let low = StatusIcon.place(.zero, clickedAt: CGPoint(x: 500, y: 866), on: screens)
    check("however low the pointer is on it", low?.contains(CGPoint(x: 500, y: 34)) == true, "\(String(describing: low))")

    let icon = StatusIcon()
    var clicks: [CGRect?] = [], chose: [String] = []
    icon.onClick = { clicks.append($0) }
    icon.onSettings = { chose.append("settings") }
    let button = NSStatusBarButton(frame: CGRect(x: 0, y: 0, width: 34, height: 24))
    icon.dress(button, .prod)
    let mask = NSEvent.EventTypeMask(rawValue: UInt64(button.sendAction(on: [.leftMouseUp, .rightMouseUp])))
    check("the button acts as either button is let go", mask == [.leftMouseUp, .rightMouseUp], "\(mask)")
    button.sendAction(button.action, to: button.target)
    check("VoiceOver's press is a click, from no place", clicks == [nil] && chose.isEmpty, "\(clicks)")
    check("and it reads the app's name, with the menu as an action of its own",
          button.accessibilityLabel() == "Windowclip" && button.cell?.accessibilityCustomActions()?.map(\.name) == ["Menu"], "\(button.cell?.accessibilityCustomActions()?.map(\.name) ?? [])")

    // The short menu, as drawn in 3J.
    check("the menu is Settings and Quit", rows(icon.menu(.prod)) == ["Settings… ⌘,", "-", "Quit Windowclip ⌘Q"], "\(rows(icon.menu(.prod)))")
    icon.allowAccessibility = { { chose.append("accessibility") } }
    check("Allow Accessibility is under Settings while it is missing",
          rows(icon.menu(.prod)) == ["Settings… ⌘,", "Allow Accessibility…", "-", "Quit Windowclip ⌘Q"], "\(rows(icon.menu(.prod)))")
    var sends = true
    icon.voice = { (sends, { sends.toggle() }) }
    let whole = ["✓ \(VoiceCopy.sendToggle)", "-", "Settings… ⌘,", "Allow Accessibility…", "-", "Quit Windowclip ⌘Q"]
    let menu = icon.menu(.prod)
    check("a Mac that sends its voice has that first, ticked while on", rows(menu) == whole, "\(rows(menu))")
    for item in menu.items where !item.isSeparatorItem && item.target != nil { _ = item.target!.perform(item.action!, with: item) }
    check("each does its own thing", chose == ["settings", "accessibility"] && !sends && clicks.count == 1, "\(chose) sends=\(sends)")
    check("and the tick follows", rows(icon.menu(.prod)).first == VoiceCopy.sendToggle, "\(rows(icon.menu(.prod)))")
    check("every row can be chosen", menu.items.allSatisfy { $0.isSeparatorItem || $0.isEnabled })

    iconPointing()
    iconChoosing()
}

private let onIcon = CGRect(x: 1000, y: 0, width: 34, height: 25)
private let middle = CGPoint(x: 1017, y: 12)

func iconPointing() {
    func expect(_ name: String, _ pointing: Pointing, _ want: String) {
        check(name, label(pointing.lit) == want, "\(label(pointing.lit)), want \(want)")
    }
    var p = Pointing(desktop: Fake.desktop, pointer: middle, icon: onIcon)
    expect("opened from the icon, nothing lights under the pointer", p, "nothing")
    p.move(to: Fake.inMenuBar)
    expect("nor along the menu bar on the way out", p, "nothing")
    p.move(to: CGPoint(x: 1700, y: 30))
    expect("nor in the other display's", p, "nothing")
    p.move(to: Fake.onStack)
    expect("a window lights once the pointer is out of it", p, "main.swift")
    p.move(to: Fake.inMenuBar)
    expect("the menu bar is the whole display again after that", p, "Main Display")
    p.move(to: middle)
    expect("but never the icon", p, "nothing")
    p = Pointing(desktop: Fake.desktop, pointer: middle)
    expect("opened with the shortcut, the icon is only menu bar", p, "Main Display")
    p = Pointing(desktop: Fake.desktop, pointer: middle, icon: onIcon)
    p.toggleSpread()
    p.go(.right)
    expect("the arrows choose before the pointer has moved", p, p.spread!.seats[0].window.title)

    let hides = Desktop.Screen(display: Fake.main.display, frame: Fake.main.frame, visible: Fake.main.frame, scale: 1)
    p = Pointing(desktop: Desktop(windows: Fake.desktop.windows, screens: [hides]), pointer: middle, icon: onIcon)
    p.move(to: CGPoint(x: 400, y: 24))
    expect("a menu bar that hides itself is left at the icon's foot", p, "nothing")
    p.move(to: CGPoint(x: 400, y: 26))
    expect("and then the display lights", p, "Main Display")
}

@MainActor func iconChoosing() {
    let desk = Desk()
    let picker = desk.picker
    FakeScreen.install()
    func open(at p: CGPoint = middle) { desk.open(at: p) { picker.show(icon: onIcon) } }
    let beside = CGPoint(x: 1060, y: 12)

    open()
    check("nothing is lit, and the icon alone is clear", seen(at: middle) == .clear && seen(at: beside) == .dim && seen(at: Fake.onStack) == .dim,
          "\(seen(at: middle)) \(seen(at: beside)) \(seen(at: Fake.onStack))")
    desk.click(middle)
    check("a second click there puts choosing away and records nothing", !picker.isVisible && desk.cancelled == 1 && desk.picked.isEmpty, "cancelled=\(desk.cancelled) \(desk.picked)")
    open()
    desk.click(beside)
    check("one beside it, on the way out, does nothing", picker.isVisible && desk.picked.isEmpty, "\(desk.picked)")
    press(.enter)
    check("and neither does return", picker.isVisible && desk.picked.isEmpty, "\(desk.picked)")
    desk.point(at: Fake.onStack)
    check("a window lights as ever, with the icon still clear", seen(at: Fake.onStack) == .clear && seen(at: middle) == .clear && seen(at: beside) == .dim)
    let panel = panel(over: Fake.main)?.contentView
    func drag(from a: CGPoint, to b: CGPoint) {
        desk.pointer = a
        panel?.mouseDown(with: mouse(.leftMouseDown))
        desk.pointer = b
        panel?.mouseUp(with: mouse(.leftMouseUp))
    }
    drag(from: middle, to: Fake.onStack)
    check("a press on the icon let go over a window records nothing", picker.isVisible && desk.picked.isEmpty, "\(desk.picked)")
    drag(from: Fake.onStack, to: middle)
    check("nor does one let go on the icon", picker.isVisible && desk.picked.isEmpty && desk.cancelled == 0, "\(desk.picked)")
    desk.click(middle)
    check("a click back on the icon still puts it away", !picker.isVisible && desk.picked.isEmpty, "\(desk.picked)")
    open()
    desk.click(Fake.onStack)
    check("a click on a window records it", desk.picked == ["main.swift"], "\(desk.picked)")
    desk.open(at: middle)
    check("opened with the shortcut, the icon is no clearer than the rest", seen(at: middle) == .clear && seen(at: beside) == .clear)
    desk.click(middle)
    check("and a click there records the display, as it always has", desk.picked == ["Main Display"], "\(desk.picked)")
}
