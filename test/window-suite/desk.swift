import AppKit

// Which window or display lights up, on a made-up desktop: two displays, a
// browser window wholly behind another, and one hidden on the other display.

enum Fake {
    static let main = Desktop.Screen(
        display: CapturableDisplay(id: 1, name: "Main Display", isMain: true, sizeInPoints: CGSize(width: 1440, height: 900)),
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 25, width: 1440, height: 805), scale: 1)
    static let side = Desktop.Screen(
        display: CapturableDisplay(id: 2, name: "Side Display", isMain: false, sizeInPoints: CGSize(width: 1000, height: 800)),
        frame: CGRect(x: 1440, y: 20, width: 1000, height: 800), visible: CGRect(x: 1440, y: 45, width: 1000, height: 775), scale: 1)

    static func window(_ id: CGWindowID, _ app: String, _ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, pid: pid_t = 1) -> CapturableWindow {
        CapturableWindow(id: id, app: app, title: title, pid: pid, bounds: CGRect(x: x, y: y, width: w, height: h))
    }

    static let editor = window(11, "Editor", "main.swift", 100, 100, 600, 400)
    static let tides = window(12, "Browser", "Tides", 300, 200, 700, 500)
    static let recipes = window(13, "Browser", "Recipes", 320, 220, 500, 300)
    static let notes = window(14, "Notes", "List", 1600, 150, 500, 400)
    static let mail = window(15, "Mail", "Inbox", 1650, 200, 200, 200)

    static let desktop = Desktop(windows: [editor, tides, recipes, notes, mail], screens: [main, side])

    static func without(_ gone: CapturableWindow) -> Desktop {
        Desktop(windows: desktop.windows.filter { $0.id != gone.id }, screens: desktop.screens)
    }

    /// Over the editor, the tides and, behind both, the recipes.
    static let onStack = CGPoint(x: 400, y: 300)
    static let onTides = CGPoint(x: 900, y: 600)
    static let onDesktop = CGPoint(x: 50, y: 800)
    static let inMenuBar = CGPoint(x: 400, y: 10)
    static let onNotes = CGPoint(x: 1700, y: 250)
    static let onSideDesktop = CGPoint(x: 1500, y: 800)
}

func label(_ target: CaptureTarget?) -> String {
    switch target {
    case let .window(window)?: return window.title
    case let .display(display)?: return display.name
    case nil: return "nothing"
    }
}

func pointingCases() {
    func at(_ p: CGPoint, _ desktop: Desktop = Fake.desktop) -> Pointing { Pointing(desktop: desktop, pointer: p) }
    func expect(_ name: String, _ pointing: Pointing, _ want: String) {
        check(name, label(pointing.lit) == want, "\(label(pointing.lit)), want \(want)")
    }
    func with(_ window: CapturableWindow) -> Desktop {
        Desktop(windows: [window] + Fake.desktop.windows, screens: Fake.desktop.screens)
    }

    expect("the front window under the pointer lights up", at(Fake.onStack), "main.swift")
    expect("so does the part of a window that shows beside it", at(Fake.onTides), "Tides")
    expect("bare desktop is the whole display", at(Fake.onDesktop), "Main Display")
    expect("a window on the other display lights up", at(Fake.onNotes), "List")
    expect("bare desktop there is that display", at(Fake.onSideDesktop), "Side Display")
    let film = Fake.window(20, "Player", "Film", 0, 0, 1440, 900)
    expect("the menu bar is the whole display, whatever is under it", at(Fake.inMenuBar, with(film)), "Main Display")
    let across = Fake.window(21, "Wide", "Across", 1300, 100, 400, 400)
    expect("a window across both displays lights up from the first", at(CGPoint(x: 1400, y: 300), with(across)), "Across")
    expect("and from the second", at(CGPoint(x: 1500, y: 300), with(across)), "Across")

    // What counts as hidden.
    func hidden(_ desktop: Desktop) -> [String] { desktop.windows.filter(desktop.isHidden).map(\.title) }
    check("windows wholly behind another are hidden", hidden(Fake.desktop) == ["Recipes", "Inbox"], "\(hidden(Fake.desktop))")
    let under = Fake.window(30, "Under", "Under", 0, 0, 400, 100)
    func covering(_ widths: [CGRect]) -> [String] {
        hidden(Desktop(windows: widths.enumerated().map { CapturableWindow(id: 40 + CGWindowID($0.offset), app: "Over", title: "Over", pid: 1, bounds: $0.element) }
            + [under], screens: [Fake.main]))
    }
    check("a quarter of it showing is enough to point at", covering([CGRect(x: 0, y: 0, width: 300, height: 100)]) == [])
    check("less than a quarter is hidden", covering([CGRect(x: 0, y: 0, width: 301, height: 100)]) == ["Under"])
    check("covers that overlap each other count once",
          covering([CGRect(x: 0, y: 0, width: 200, height: 100), CGRect(x: 50, y: 0, width: 200, height: 100)]) == [])
    check("and covers side by side add up",
          covering([CGRect(x: 0, y: 0, width: 200, height: 100), CGRect(x: 200, y: 0, width: 150, height: 100)]) == ["Under"])
    let away = Fake.window(31, "Away", "Away", -350, 300, 400, 100)
    check("so is one that is nearly all off the display", hidden(Desktop(windows: [away], screens: [Fake.main])) == ["Away"])

    // The bar.
    let bar = at(Fake.onStack).bar!
    check("the bar sits where the pill does", bar.frame.midX == 720 && bar.frame.maxY == (830 - 805 * 0.04).rounded() && bar.frame.height == 84, "\(bar.frame)")
    check("the windows button is there when a window is hidden", bar.parts == [.windows, .screen])
    let tidy = Desktop(windows: [Fake.editor, Fake.notes], screens: Fake.desktop.screens)
    let short = at(Fake.onStack, tidy).bar!
    check("and gone when none is", short.parts == [.screen], "\(short.parts)")
    let side = at(Fake.onNotes).bar!
    check("the bar is on the display the pointer is on", side.frame.midX == 1940, "\(side.frame)")
    let onScreen = CGPoint(x: bar.frame(of: .screen)!.midX, y: bar.frame.midY), onWindows = CGPoint(x: bar.frame(of: .windows)!.midX, y: bar.frame.midY)
    expect("the screen button lights the whole display", at(onScreen, with(film)), "Main Display")
    expect("the windows button lights nothing", at(onWindows, with(film)), "nothing")
    expect("nor does the rest of the bar", at(CGPoint(x: bar.frame.minX + 3, y: bar.frame.midY), with(film)), "nothing")

    // Every window spread out.
    var p = at(Fake.onStack)
    p.toggleSpread()
    let seats = p.spread!.seats
    check("the spread has every window once", Set(seats.map(\.window.id)) == Set(Fake.desktop.windows.map(\.id)) && seats.count == 5)
    var crowd = Desktop(windows: [], screens: Fake.desktop.screens)
    for i in 0..<29 {
        let w: CGFloat = 300 + CGFloat(i * 37 % 900), h: CGFloat = 150 + CGFloat(i * 53 % 600)
        crowd.windows.append(Fake.window(CGWindowID(100 + i), "App", "Window \(i)", CGFloat(i * 61 % 1100), 40 + CGFloat(i * 29 % 300), w, h))
    }
    for (name, desktop) in [("five windows", Fake.desktop), ("twenty-nine", crowd)] {
        let spread = Spread(of: desktop)
        let apart = spread.seats.indices.allSatisfy { i in
            spread.seats[(i + 1)...].allSatisfy { !$0.frame.insetBy(dx: -29, dy: -31).intersects(spread.seats[i].frame) }
        }
        check("\(name): none is over another, and there is room for a title between", apart && spread.seats.count == desktop.windows.count)
        check("\(name): each is on its own display, clear of the menu bar and the bar", spread.seats.allSatisfy { seat in
            let screen = desktop.screen(of: seat.window)!
            return screen.visible.contains(seat.frame) && seat.frame.maxY + 24 < PickerBar([.screen], on: screen).frame.minY
        })
        check("\(name): each keeps its shape, and none is larger than it is", spread.seats.allSatisfy {
            abs($0.frame.width / $0.frame.height - $0.window.bounds.width / $0.window.bounds.height) < 0.001 && $0.frame.width <= $0.window.bounds.width + 0.001
        })
    }
    let smallest = Spread(of: crowd).seats.map(\.frame.height).min()!
    check("twenty-nine are still large enough to tell apart", smallest > 60, "\(Int(smallest)) pt high")
    func centre(_ window: CapturableWindow) -> CGPoint {
        let f = seats.first { $0.window.id == window.id }!.frame
        return CGPoint(x: f.midX, y: f.midY)
    }
    p.move(to: centre(Fake.recipes))
    expect("a hidden window lights up where it was spread to", p, "Recipes")
    p.move(to: CGPoint(x: 20, y: 400))
    expect("the ground between is nothing, not the display", p, "nothing")
    p.move(to: onScreen)
    expect("the screen button still lights the display", p, "Main Display")
    p.see(tidy)
    check("the windows button stays while they are spread, to put them back", p.bar?.parts == [.windows, .screen])
    p.toggleSpread()
    check("and goes with the spread", p.spread == nil && p.bar?.parts == [.screen])

    p = at(Fake.onStack)
    p.toggleSpread()
    p.see(Desktop(windows: [Fake.recipes, Fake.tides, Fake.notes, Fake.mail], screens: Fake.desktop.screens))
    check("a window closing leaves the others where they were", p.spread!.seats == seats.filter { $0.window.id != Fake.editor.id })

    // The arrows, in the spread.
    p = at(CGPoint(x: 20, y: 400))
    p.go(.right)
    check("arrows do nothing until the windows are spread", p.spread == nil && label(p.lit) == "Main Display")
    p.toggleSpread()
    let order = seats.map(\.window.title)
    p.go(.right)
    expect("the first arrow lights the first window", p, order[0])
    p.go(.right)
    expect("right is the next", p, order[1])
    p.go(.left)
    expect("left is the one before", p, order[0])
    p.go(.left)
    expect("and stops at the first", p, order[0])
    p.go(.down)
    let below = seats.first { $0.window.title == label(p.lit) }
    check("down goes to the nearest in the next row", below?.row == seats[0].row + 1
              && seats.filter { $0.row == 1 }.allSatisfy { abs($0.frame.midX - seats[0].frame.midX) >= abs(below!.frame.midX - seats[0].frame.midX) }, "\(label(p.lit))")
    var busy = at(CGPoint(x: 20, y: 400), crowd)
    busy.toggleSpread()
    busy.go(.right)
    busy.go(.down)
    let first = busy.spread!.seats[0], next = busy.spread!.seats.filter { $0.row == 1 }
    let nearest = next.min { abs($0.frame.midX - first.frame.midX) < abs($1.frame.midX - first.frame.midX) }
    check("and not to the end of a long one", next.count > 2 && label(busy.lit) == nearest?.window.title, "\(label(busy.lit)) of \(next.count)")
    p.go(.up)
    check("up comes back a row", seats.first { $0.window.title == label(p.lit) }?.row == seats[0].row)
    for _ in 0..<5 { p.go(.down) }
    check("down goes on to the next display", [Fake.notes, Fake.mail].map(\.title).contains(label(p.lit)), label(p.lit))
    let from = p.pointer
    p.move(to: CGPoint(x: from.x + 8, y: from.y + 8))
    check("a hand's drift doesn't drop what the arrows chose", label(p.lit) != "nothing")
    p.move(to: CGPoint(x: from.x + 13, y: from.y))
    expect("moving the pointer does", p, "nothing")
    p.go(.right)
    p.press(at: CGPoint(x: from.x + 13, y: from.y))
    expect("and so does pressing its button", p, "nothing")
    p.go(.right)
    p.see(Fake.without(seats[0].window))
    expect("a window the arrows chose that closes is let go", p, "nothing")
    p = at(centre(Fake.recipes))
    p.toggleSpread()
    p.go(.left)
    p.see(Fake.without(Fake.tides))
    expect("and the one under the pointer lights up again", p, "Recipes")

    // Windows changing meanwhile.
    p = at(Fake.onStack)
    p.see(Fake.without(Fake.editor))
    expect("when the lit window closes, the one behind it lights up", p, "Tides")
    let moved = Fake.window(12, "Browser", "Tides", 340, 240, 700, 500)
    p = at(Fake.onTides)
    p.see(Desktop(windows: [Fake.editor, moved], screens: Fake.desktop.screens))
    check("a window that moves is lit where it is now", p.lit == .window(moved))

    // Record Entire Screen….
    p = Pointing(desktop: Fake.desktop, pointer: Fake.onStack, screensOnly: true)
    expect("choosing a screen, a window under the pointer is left alone", p, "Main Display")
    p.move(to: Fake.onNotes)
    expect("and the display under the pointer lights up", p, "Side Display")
    p = at(Fake.onStack)
    p.toggleSpread()
    p.onlyScreens()
    expect("switching to screens puts spread windows back", p, "Main Display")
    p.toggleSpread()
    check("spreading the windows there is choosing one after all", p.spread?.seats.count == 5)
    p.toggleSpread()
    expect("so they light up again once put back", p, "main.swift")

    let shifted = Desktop.Screen(display: Fake.side.display, frame: Fake.side.frame.offsetBy(dx: 0, dy: 40), visible: Fake.side.visible, scale: 1)
    check("a display moved or unplugged is noticed",
          !Desktop(windows: [], screens: [Fake.main]).hasSameScreens(as: Fake.desktop)
              && !Desktop(windows: [], screens: [Fake.main, shifted]).hasSameScreens(as: Fake.desktop)
              && Fake.without(Fake.editor).hasSameScreens(as: Fake.desktop))
}
