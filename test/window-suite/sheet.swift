import AppKit
import SwiftUI

// What is left of choosing after a pick, up to the pill: the shipping PickerController and
// PillController, on the two made-up displays.

@MainActor private func sheets() -> [PickerSheet] { NSApp.windows.compactMap { $0 as? PickerSheet } }
@MainActor private func sheet(over screen: Desktop.Screen) -> PickerSheet? {
    sheets().last { $0.frame.origin.x == screen.frame.minX && $0.frame.width == screen.frame.width && $0.contentView != nil }
}

@MainActor func drawings() -> [CALayer] { sheets().compactMap { $0.highlight?.root } }
@MainActor func drawing(over screen: Desktop.Screen) -> CALayer? { sheet(over: screen)?.highlight?.root }
@MainActor func barView(over screen: Desktop.Screen) -> NSView? { sheet(over: screen)?.shelf.subviews.last }

/// Without the menu bar and Dock, as AppKit counts, from the bottom of the main display.
private func room(_ display: CGDirectDisplayID) -> NSRect? {
    [Fake.main, Fake.side].first { $0.display.id == display }.map { flipped($0.visible) }
}

private func flipped(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: Fake.main.frame.maxY - r.maxY, width: r.width, height: r.height) }
@MainActor private func panel(of pill: PillController) -> PillPanel! { Mirror(reflecting: pill).children.first { $0.label == "panel" }!.value as? PillPanel }
@MainActor private func capsule(_ pill: PillController) -> CGRect { panel(of: pill).frame.insetBy(dx: Theme.pillShadowMargin, dy: Theme.pillShadowMargin) }
private func meets(_ pill: CGRect, _ bar: CGRect) -> Bool { abs(pill.midX - bar.midX) <= 1 && abs(pill.minY - bar.minY) <= 1 }

@MainActor func exitCases() {
    let desk = Desk(), picker = desk.picker
    let pill = PillController()
    var reduces = false, handsOver = true, screens: [PickerPanel] = [], under: [PickerSheet] = []
    pill.room = room
    picker.reducesMotion = { reduces }
    picker.onPick = {
        desk.picked.append(label($0))
        if handsOver { pill.show(.countdown(remaining: 3, appName: label($0)), from: picker.exit) }
    }
    func gone(_ windows: [NSWindow]) -> Bool { windows.allSatisfy(FakeDrag.gone.contains) }
    func isStill(_ windows: [NSWindow]) -> Bool { !windows.contains(where: FakeDrag.gone.contains) }
    /// Whether the pill is on its way in.
    func isArriving() -> Bool { panel(of: pill)?.contentView?.subviews.first?.layer?.animationKeys()?.isEmpty == false }
    func open(at p: CGPoint) {
        pump(0.05)
        FakeDrag.gone = []
        desk.open(at: p)
        _ = until { barShown() != nil }
        screens = [Fake.main, Fake.side].compactMap { panel(over: $0) }
        under = [Fake.main, Fake.side].compactMap { sheet(over: $0) }
    }

    open(at: Fake.onTides)
    check("what choosing shows is under the panels that take the clicks, one each", under.count == 2 && under.map(\.frame) == screens.map(\.frame))
    check("and can take no click or key", under.allSatisfy { $0.ignoresMouseEvents && !$0.canBecomeKey && !$0.canBecomeMain && !$0.canHide && $0.level == screens[0].level })
    var from = flipped(barShown()!.bar.frame)
    desk.click(Fake.onTides)
    check("a pick closes the panels that take the clicks at once", desk.picked == ["Tides"] && gone(screens))
    check("the rest stays while the bar becomes the pill", isStill(under) && isArriving() && picker.exit?.display == 1)
    check("whose foot and centre are the bar's", meets(capsule(pill), from), "\(capsule(pill)) \(from)")
    let shape = under[0].contentView!.subviews[1].layer!.sublayers![0]
    func move(_ key: String) -> CABasicAnimation? { shape.animation(forKey: key) as? CABasicAnimation }
    check("the bar's shape goes from the bar to the pill",
          (move("bounds.size")?.fromValue as? CGSize) == from.size && (move("bounds.size")?.toValue as? CGSize) == capsule(pill).size
              && (move("position")?.fromValue as? CGPoint) == CGPoint(x: from.midX, y: from.minY)
              && (move("position")?.toValue as? CGPoint) == CGPoint(x: capsule(pill).midX, y: capsule(pill).minY)
              && move("cornerRadius")?.toValue as? CGFloat == capsule(pill).height / 2 && shape.frame == capsule(pill), "\(shape.frame)")
    let all = under.map(\.highlight.root) + [shape, under[0].shelf.layer!, panel(of: pill)!.contentView!.subviews[0].layer!]
    let lengths = all.flatMap { layer in (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0)?.duration } }
    check("in a quarter of a second, with nothing longer than a third", move("bounds.size")?.duration == 0.25 && lengths.max()! <= 1 / 3, "\(lengths)")
    check("and leaves nothing to see, whether or not the app gets to tidy up",
          under.allSatisfy { $0.highlight.root.opacity == 0 } && shape.opacity == 0 && under[0].shelf.alphaValue == 0)
    // As it is while it fades, not as it ends up.
    func dimmed(at p: CGPoint) -> Seen {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        under[0].highlight.root.opacity = 1
        defer { under[0].highlight.root.opacity = 0 }
        return seen(at: p)
    }
    check("what covered the picked window is no longer dimmed over it, and the rest still is", dimmed(at: Fake.onStack) == .clear && dimmed(at: Fake.onDesktop) == .dim,
          "\(dimmed(at: Fake.onStack)) \(dimmed(at: Fake.onDesktop))")
    pump(0.2)
    check("it isn't cut short", isStill(under))
    check("then the panels go", until(0.4) { gone(under) })

    // The spread's pictures, and the other display.
    open(at: Fake.onSideDesktop)
    press(.tab)
    pump(0.2)
    from = flipped(barShown()!.bar.frame)
    let kept = livePictures.total
    let button = barShown()!.bar.button
    desk.click(CGPoint(x: button.midX, y: button.midY))
    check("the pill lands on the display the bar was on", desk.picked == ["Side Display"] && meets(capsule(pill), from) && picker.exit?.display == 2, "\(capsule(pill)) \(from)")
    pill.update(.countdown(remaining: 2, appName: "Side Display"))
    check("and stays there", meets(capsule(pill), from), "\(capsule(pill))")
    pump(0.1)
    check("the spread's pictures go with it", kept > 0 && livePictures.total == 0, "\(kept) then \(livePictures.total)")

    // Cut short.
    let url = URL(fileURLWithPath: "/tmp/take.mp4")
    for (name, act) in [("the pill going", { pill.hide() }), ("the pill fading", { pill.fadeOut() }), ("the next second", { pill.update(.countdown(remaining: 2, appName: "Tides")) }),
                        ("recording", { pill.update(.recording(elapsed: 0)) }), ("another take", { pill.show(.starting) }), ("a saved take", { pill.show(.saved(url: url, duration: 1)) }),
                        ("choosing again", { picker.show() })] as [(String, () -> Void)] {
        open(at: Fake.onTides)
        desk.click(Fake.onTides)
        let was = isStill(under) && isArriving()
        act()
        check("\(name) ends it at once", was && gone(under))
        if name != "choosing again" { check("\(name): and the pill is whole", !isArriving()) }
        if picker.isVisible { press(.esc) }
        pump(0.05)
    }

    handsOver = false
    open(at: Fake.onTides)
    desk.click(Fake.onTides)
    pump(0.05)
    check("a pick nothing comes of leaves nothing up", gone(under + screens))
    handsOver = true

    open(at: Fake.onTides)
    press(.esc)
    check("esc takes everything at once, and leaves the pill nothing", gone(under + screens))

    reduces = true
    open(at: Fake.onNotes)
    from = flipped(barShown()!.bar.frame)
    desk.click(Fake.onNotes)
    check("with Reduce Motion it is a plain cut", desk.picked == ["List"] && gone(under + screens) && !isArriving())
    check("in the same place", meets(capsule(pill), from), "\(capsule(pill)) \(from)")
    pill.close()
    pump(0.1)
    check("nothing of it is held", livePictures.total == 0 && NSApp.windows.allSatisfy { !$0.isVisible })
}

private struct MadeUpScreen {
    let id: CGDirectDisplayID, all: NSRect, room: NSRect
    /// The one a window is most on, or the first, as AppKit has it.
    static func of(_ frame: NSRect, _ screens: [MadeUpScreen]) -> MadeUpScreen {
        func shared(_ screen: MadeUpScreen) -> CGFloat { let r = screen.all.intersection(frame); return r.isNull ? 0 : r.width * r.height }
        let most = screens.max { shared($0) < shared($1) }!
        return shared(most) > 0 ? most : screens[0]
    }
}

/// Where the pill was put before any take came with a bar's display: on whichever
/// display it already was.
@MainActor private struct OldPlace {
    var frame = NSRect(x: 0, y: 0, width: 320, height: 90)
    mutating func layout(_ size: NSSize, in visible: NSRect) {
        let pillBottom = visible.minY + visible.height * Theme.pillBottomFraction
        frame = NSRect(x: (visible.midX - size.width / 2).rounded(), y: (pillBottom - Theme.pillShadowMargin).rounded(), width: size.width, height: size.height)
    }
}

@MainActor func placeCases() {
    var screens: [MadeUpScreen] = []
    func pillThere() -> PillController {
        let pill = PillController()
        pill.room = { id in screens.first { $0.id == id }?.room }
        pill.usualRoom = { MadeUpScreen.of($0.frame, screens).room }
        return pill
    }

    let desk = MadeUpScreen(id: 1, all: NSRect(x: 0, y: 0, width: 1920, height: 1080), room: NSRect(x: 0, y: 73, width: 1920, height: 977))
    let right = MadeUpScreen(id: 2, all: NSRect(x: 1920, y: 80, width: 1512, height: 982), room: NSRect(x: 1920, y: 80, width: 1512, height: 945))
    let left = MadeUpScreen(id: 3, all: NSRect(x: -1441, y: -200, width: 1441, height: 901), room: NSRect(x: -1441, y: -131, width: 1441, height: 799))
    let url = URL(fileURLWithPath: "/tmp/take-with-a-longer-name.mp4")
    let quick: [PillState] = [.starting, .recording(elapsed: 0), .recording(elapsed: 754), .finishing(url: url, duration: 5, status: "Transcribing…", done: false)]
    let counted: [PillState] = [.countdown(remaining: 3, appName: "Tide Tables"), .countdown(remaining: 2, appName: "Tide Tables"), .recording(elapsed: 0), .saved(url: url, duration: 5)]

    for (name, displays) in [("one display", [desk]), ("a second to the right", [desk, right]), ("a second to the left", [desk, left])] {
        screens = displays
        let pill = pillThere()
        var old = OldPlace(), quickOff: [String] = [], barOff: [String] = [], takes: [String] = [], fades = 0
        /// One take, from its first state to its last. `bar` is the display it was picked on.
        func take(_ states: [PillState], bar: MadeUpScreen?) {
            takes.append(bar.map { "bar \($0.id)" } ?? "none")
            for (i, state) in states.enumerated() {
                if i == 0 { pill.show(state, from: bar.map { PickerExit(display: $0.id) }) } else { pill.update(state) }
                let frame = panel(of: pill)!.frame
                old.layout(frame.size, in: MadeUpScreen.of(old.frame, screens).room)
                if let bar {
                    let foot = bar.room.minY + bar.room.height * Theme.pillBottomFraction
                    if abs(frame.midX - bar.room.midX) > 1 || abs(frame.minY + Theme.pillShadowMargin - foot) > 1 { barOff.append("\(takes.suffix(2)) \(frame)") }
                } else {
                    if frame != old.frame { quickOff.append("\(takes.suffix(2)) \(frame), was \(old.frame)") }
                    if panel(of: pill)!.contentView!.subviews[0].layer?.animationKeys()?.isEmpty == false || panel(of: pill)!.alphaValue != 1 { fades += 1 }
                }
            }
            pill.hide()
        }
        take(quick, bar: nil)
        for first in screens {
            take(counted, bar: first)
            take(quick, bar: nil)
            for second in screens { take(counted, bar: first); take(counted, bar: second); take(quick, bar: nil); take(counted, bar: nil) }
        }
        check("\(name): a take with no bar has its pill where it always was, whatever came before", quickOff.isEmpty, "\(takes.count) takes\(quickOff.first.map { ", " + $0 } ?? "")")
        check("\(name): and it is there at once", fades == 0)
        check("\(name): a take picked from the bar has it on the bar's display", barOff.isEmpty, "\(barOff.first ?? "")")
        pill.close()
        autoreleasepool { pump(0.05) }
    }

    // A first take ever that comes from the bar.
    screens = [desk, right]
    let pill = pillThere()
    pill.show(counted[0], from: PickerExit(display: 2))
    pill.update(counted[3])
    pill.show(quick[0])
    var old = OldPlace()
    old.layout(panel(of: pill)!.frame.size, in: desk.room)
    check("a quick take straight after the first take, from the bar on the other display", panel(of: pill)!.frame == old.frame, "\(panel(of: pill)!.frame), was \(old.frame)")
    pill.show(counted[0], from: PickerExit(display: 2))
    screens = [desk]
    pill.update(counted[1])
    check("a display that goes away leaves the pill on the one there is", abs(panel(of: pill)!.frame.midX - desk.room.midX) <= 1, "\(panel(of: pill)!.frame)")
    pill.close()

    // This Mac's own display, as the app asks AppKit for it.
    let real = PillController()
    real.show(quick[0])
    old = OldPlace()
    let itself = panel(of: real)!
    old.layout(itself.frame.size, in: (itself.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero)
    check("on the display there really is, a quick take's pill is where it always was", itself.frame == old.frame, "\(itself.frame)")
    real.show(counted[0], from: PickerExit(display: NSScreen.screens.first?.displayID ?? 0))
    old.layout(itself.frame.size, in: NSScreen.screens.first?.visibleFrame ?? .zero)
    check("and a take's from the bar there too", itself.frame == old.frame, "\(itself.frame)")
    real.close()

    // Every width a bar or a pill can have, on heights that don't divide.
    var off: [String] = []
    for height in stride(from: 601.0, to: 1500, by: 37) {
        for width in [1000.0, 1441, 1727, 3440] {
            let screen = Desktop.Screen(display: CapturableDisplay(id: 9, name: "Odd", isMain: true, sizeInPoints: CGSize(width: width, height: height)),
                                        frame: CGRect(x: 0, y: 0, width: width, height: height), visible: CGRect(x: 0, y: 25, width: width, height: height - 25 - 69), scale: 2)
            let place = NSRect(x: 0, y: 69, width: width, height: height - 94)
            let pill = PillController()
            pill.room = { _ in place }
            for holdings in [(0, false), (1, true), (5, false), (30, true)] {
                var pointing = Pointing(desktop: Desktop(windows: [], screens: [screen]), pointer: CGPoint(x: 5, y: 300), holdings: nil)
                pointing.hold(BarHoldings(hasRecording: holdings.1, backgrounds: holdings.0), showing: nil)
                let bar = pointing.bar!.frame
                for app in ["A", "Tide Tables", "An app with a name that is rather long"] {
                    pill.show(.countdown(remaining: 3, appName: app), from: PickerExit(display: 9))
                    let foot = height - bar.maxY
                    let frame = capsule(pill)
                    if abs(frame.midX - bar.midX) > 1 || abs(frame.minY - foot) > 1 { off.append("\(width)x\(height) \(holdings) \(app): \(frame) over \(bar)") }
                }
            }
            pill.close()
        }
    }
    check("the bar's foot and centre are the pill's on any display", off.isEmpty, "\(off.count) off\(off.first.map { ", " + $0 } ?? "")")
}
