import AppKit
import ObjectiveC
import ScreenCaptureKit
import SwiftUI

// The shipping PickerController, its drawing and its camera, on the made-up desktop
// of desk.swift. Every ScreenCaptureKit call is answered here: no screen is read
// and macOS is asked for nothing. A picture is one flat colour, so what the panels
// draw says when it was taken.

struct CapturableWindow: Identifiable, Equatable {
    let id: CGWindowID
    let app: String
    let title: String
    let pid: pid_t
    let bounds: CGRect
    var icon: NSImage? { NSImage(size: NSSize(width: 32, height: 32)) }
}

enum WindowEnumerator {
    static func list() -> [CapturableWindow] { [] }
}

enum Colour: Int, CaseIterable { case red, green, blue }

/// Pictures handed to the app and not yet freed, counted by the release of their pixels.
final class LivePictures: @unchecked Sendable {
    private let lock = NSLock()
    private var counts = [0, 0, 0]
    var total: Int { lock.withLock { counts.reduce(0, +) } }
    func of(_ colour: Colour) -> Int { lock.withLock { counts[colour.rawValue] } }
    func add(_ n: Int, _ colour: Int) { lock.withLock { counts[colour] += n } }
}
let livePictures = LivePictures()

func picture(_ colour: Colour) -> CGImage {
    let w = 40, h = 25, bytes = w * h * 4
    let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes)
    for i in 0..<(w * h) {
        for channel in 0..<3 { pixels[i * 4 + channel] = channel == colour.rawValue ? 255 : 0 }
        pixels[i * 4 + 3] = 255
    }
    livePictures.add(1, colour.rawValue)
    let info = UnsafeMutableRawPointer(bitPattern: colour.rawValue + 1)
    let provider = CGDataProvider(dataInfo: info, data: pixels, size: bytes) { info, data, _ in
        data.deallocate()
        livePictures.add(-1, Int(bitPattern: info) - 1)
    }!
    return CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    )!
}

typealias CaptureReply = @convention(block) (CGImage?, NSError?) -> Void
typealias ContentReply = @convention(block) (AnyObject?, NSError?) -> Void

enum FakeScreen {
    nonisolated(unsafe) static var windowIDs: [CGWindowID] = Fake.desktop.windows.map(\.id)
    nonisolated(unsafe) static var colour = Colour.red
    nonisolated(unsafe) static var refused = false
    nonisolated(unsafe) static var failing: Set<CGWindowID> = []
    /// The windows whose captures wait in `held` instead of answering.
    nonisolated(unsafe) static var holding: Set<UInt32> = []
    nonisolated(unsafe) static var held: [() -> Void] = []
    nonisolated(unsafe) static var captures = 0
    /// Pixels asked for, by window.
    nonisolated(unsafe) static var asked: [UInt32: CGSize] = [:]

    nonisolated(unsafe) static var idKey: UInt8 = 0
    static func make(_ type: AnyClass, _ id: UInt32) -> AnyObject {
        let object = class_createInstance(type, 0) as AnyObject
        objc_setAssociatedObject(object, &idKey, NSNumber(value: id), .OBJC_ASSOCIATION_RETAIN)
        return object
    }
    static func id(_ object: AnyObject) -> UInt32 {
        (objc_getAssociatedObject(object, &idKey) as? NSNumber)?.uint32Value ?? 0
    }

    static func answer(_ filter: AnyObject, _ reply: @escaping CaptureReply) {
        captures += 1
        let id = id(filter), colour = colour
        let send = {
            if failing.contains(id) { reply(nil, NSError(domain: "fake", code: 1)) }
            else { reply(picture(colour), nil) }
        }
        if holding.contains(id) { held.append(send) } else { DispatchQueue.main.async(execute: send) }
    }

    static func deliverHeld() {
        let ready = held
        held = []
        holding = []
        ready.forEach { $0() }
    }

    static func install() {
        func replaceClassMethod(_ type: AnyClass, _ name: String, _ block: Any) {
            guard let method = class_getClassMethod(type, NSSelectorFromString(name)) else {
                print("  FAIL  no +\(name) to replace; stopping before the screen could be read")
                exit(1)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        // Whatever the app calls that isn't answered below must not reach macOS.
        for type in [SCScreenshotManager.self, SCShareableContent.self] as [AnyClass] {
            var n: UInt32 = 0
            guard let methods = class_copyMethodList(object_getClass(type), &n) else { continue }
            for i in 0..<Int(n) {
                let name = NSStringFromSelector(method_getName(methods[i]))
                guard name.hasPrefix("capture") || name.hasPrefix("get") else { continue }
                let stop: @convention(block) (AnyObject) -> Void = { _ in
                    print("  FAIL  the picker called +\(name), which this suite doesn't answer")
                    exit(1)
                }
                method_setImplementation(methods[i], imp_implementationWithBlock(stop))
            }
            free(methods)
        }
        let content: @convention(block) (AnyObject, Bool, Bool, @escaping ContentReply) -> Void = { _, _, _, reply in
            DispatchQueue.main.async {
                refused ? reply(nil, NSError(domain: "fake", code: 2)) : reply(make(SCShareableContent.self, 0), nil)
            }
        }
        replaceClassMethod(SCShareableContent.self, "getShareableContentExcludingDesktopWindows:onScreenWindowsOnly:completionHandler:", content)
        let capture: @convention(block) (AnyObject, AnyObject, SCStreamConfiguration, @escaping CaptureReply) -> Void = { _, filter, config, reply in
            asked[id(filter)] = CGSize(width: config.width, height: config.height)
            answer(filter, reply)
        }
        replaceClassMethod(SCScreenshotManager.self, "captureImageWithFilter:configuration:completionHandler:", capture)

        let windows: @convention(block) (AnyObject) -> NSArray = { _ in
            windowIDs.map { make(SCWindow.self, $0) } as NSArray
        }
        let ident: @convention(block) (AnyObject) -> UInt32 = { id($0) }
        replace(SCShareableContent.self, NSSelectorFromString("windows"), windows)
        replace(SCWindow.self, NSSelectorFromString("windowID"), ident)

        let ofWindow: @convention(block) (Unmanaged<AnyObject>, AnyObject) -> Unmanaged<AnyObject> = { filter, window in
            objc_setAssociatedObject(filter.takeUnretainedValue(), &idKey, NSNumber(value: id(window)), .OBJC_ASSOCIATION_RETAIN)
            return filter
        }
        replace(SCContentFilter.self, NSSelectorFromString("initWithDesktopIndependentWindow:"), ofWindow)
    }
}

@MainActor func pump(_ seconds: Double = 0.25) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
}

/// What a display shows at a point: everything the panel over it draws there. The lit
/// spread window is at full strength and the rest are `faint`.
enum Seen: Equatable { case clear, dim, ring, ground, card(faint: Bool), picture(Colour, faint: Bool), other(String) }

@MainActor func panels() -> [PickerPanel] { NSApp.windows.compactMap { $0 as? PickerPanel } }

/// The open panel over a display, found by where the display is.
@MainActor func panel(over screen: Desktop.Screen) -> PickerPanel? {
    panels().last { $0.frame.origin.x == screen.frame.minX && $0.frame.width == screen.frame.width && $0.contentView != nil }
}

/// Red, green, blue and alpha, or nil with no panel there.
@MainActor func pixel(at p: CGPoint) -> [Int]? {
    guard let screen = Fake.desktop.screen(at: p), let root = panel(over: screen)?.contentView?.subviews.first?.layer else { return nil }
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: -(p.x - screen.frame.minX), y: -(screen.frame.maxY - p.y))
    root.render(in: context)
    return pixel.map(Int.init)
}

@MainActor func seen(at p: CGPoint) -> Seen {
    guard let pixel = pixel(at: p) else { return .other("no panel") }
    let (r, g, b, a) = (pixel[0], pixel[1], pixel[2], pixel[3])
    if a < 5 { return .clear }
    if a < 200, max(r, g, b) < 10 { return .dim }
    func near(_ x: Int, _ y: Int, _ z: Int) -> Bool { abs(r - x) < 9 && abs(g - y) < 9 && abs(b - z) < 9 }
    if near(0x4f, 0x8e, 0xf7) { return .ring }
    if near(24, 27, 32), b > r + 3 { return .ground }
    if near(71, 71, 71) { return .card(faint: false) }
    if near(39, 39, 39) { return .card(faint: true) }
    for colour in Colour.allCases {
        let strongest = [r, g, b][colour.rawValue]
        if (0..<3).allSatisfy({ $0 == colour.rawValue || strongest - [r, g, b][$0] > 80 }) { return .picture(colour, faint: strongest < 200) }
    }
    return .other("\(r),\(g),\(b),\(a)")
}

enum Key: UInt16 { case esc = 53, enter = 36, tab = 48, right = 124, q = 12 }

/// The window titles on show, on every display.
@MainActor func titles() -> [String] {
    panels().filter { $0.contentView != nil }.flatMap { $0.contentView?.subviews.first?.layer?.sublayers ?? [] }
        .compactMap { $0 as? CATextLayer }.filter { !$0.isHidden }.compactMap { $0.string as? String }
}

/// The bar with only its button, as drawn, one pixel to a point.
@MainActor func drawnBar(isPointedAt: Bool) -> [UInt8] {
    let w = 64, h = 64
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let image = ImageRenderer(content: squareBar(isPointedAt: isPointedAt)).cgImage!
    context.draw(image, in: CGRect(x: -PickerBarView.shadowMargin, y: -PickerBarView.shadowMargin, width: CGFloat(image.width), height: CGFloat(image.height)))
    return pixels
}

/// What those pixels cover, in points from the bar's top left.
func extent(where chosen: (Int) -> Bool) -> CGRect {
    let w = 64
    return (0..<(w * w)).filter { chosen($0 * 4) }
        .reduce(CGRect.null) { $0.union(CGRect(x: $1 % w, y: $1 / w, width: 1, height: 1)) }
}

@MainActor func press(_ key: Key, _ flags: NSEvent.ModifierFlags = []) {
    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                     context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: key.rawValue)!)
}

func mouse(_ type: NSEvent.EventType) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                       eventNumber: 0, clickCount: 1, pressure: 1)!
}

/// Whatever the panel there would hand a click to.
@MainActor func clicked(at p: CGPoint) -> NSView? {
    guard let screen = Fake.desktop.screen(at: p) else { return nil }
    return panel(over: screen)?.contentView?.hitTest(CGPoint(x: p.x - screen.frame.minX, y: screen.frame.maxY - p.y))
}

@MainActor func clickPanel(at p: CGPoint) {
    let hit = clicked(at: p)
    hit?.mouseDown(with: mouse(.leftMouseDown))
    hit?.mouseUp(with: mouse(.leftMouseUp))
}

@MainActor final class Desk {
    let picker = PickerController()
    var desktop = Fake.desktop
    var pointer = Fake.onStack
    var picked: [String] = []
    var cancelled = 0
    private var looks = 0, checks = 0

    init() {
        picker.look = { [unowned self] in looks += 1; return desktop }
        picker.pointer = { [unowned self] in checks += 1; return pointer }
        picker.onPick = { [unowned self] in picked.append(label($0)) }
        picker.onCancel = { [unowned self] in cancelled += 1 }
    }

    /// Opens with the pointer somewhere, forgetting what happened before.
    func open(at p: CGPoint, screens: Bool = false) {
        if picker.isVisible { picker.close(cancelled: false) }
        desktop = Fake.desktop
        pointer = p
        picked = []
        cancelled = 0
        picker.show(selectingScreens: screens)
    }

    func point(at p: CGPoint) {
        pointer = p
        checked()
    }

    /// Until the picker has acted on the pointer: the start of a second check is the end of one.
    private func checked() {
        let from = checks
        wait { checks >= from + 2 || !picker.isVisible }
    }

    /// Until the picker has listed the windows and displays again, and acted on it.
    func relook() {
        let from = looks
        wait { looks > from || !picker.isVisible }
        checked()
    }

    private func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { pump(0.01) }
    }

    func click(_ p: CGPoint) {
        pointer = p
        clickPanel(at: p)
    }

    func ended(_ name: String) {
        check(name, !picker.isVisible && cancelled == 1 && picked.isEmpty,
              "open=\(picker.isVisible) cancelled=\(cancelled) picked=\(picked)")
    }
}

@MainActor func pickerCases() {
    FakeScreen.install()
    let desk = Desk()
    let picker = desk.picker
    calls = []

    // What lights up.
    desk.open(at: Fake.onStack)
    let made = panels().filter { $0.contentView != nil }
    check("a panel covers each display", made.map(\.frame).contains(CGRect(x: 0, y: 0, width: 1440, height: 900))
              && made.map(\.frame).contains(CGRect(x: 1440, y: 80, width: 1000, height: 800)), "\(made.map(\.frame))")
    check("and takes the clicks there, without taking focus",
          made.allSatisfy { !$0.ignoresMouseEvents && $0.styleMask.contains(.nonactivatingPanel) && $0.canBecomeKey && !$0.canHide })
    check("the window under the pointer is left clear", seen(at: Fake.onStack) == .clear, "\(seen(at: Fake.onStack))")
    check("with a ring round it", seen(at: CGPoint(x: 98, y: 300)) == .ring, "\(seen(at: CGPoint(x: 98, y: 300)))")
    check("everything else is dim, on both displays",
          [Fake.onTides, Fake.onDesktop, Fake.onNotes, Fake.onSideDesktop].allSatisfy { seen(at: $0) == .dim })
    desk.point(at: Fake.onTides)
    check("the light follows the pointer", seen(at: Fake.onTides) == .clear)
    check("a window in front of the lit one stays dim over it", seen(at: Fake.onStack) == .dim, "\(seen(at: Fake.onStack))")
    check("and hides the ring where it covers it", seen(at: CGPoint(x: 298, y: 300)) == .dim, "\(seen(at: CGPoint(x: 298, y: 300)))")
    desk.point(at: Fake.onDesktop)
    check("a whole display lights up, and only that one", seen(at: Fake.onStack) == .clear && seen(at: Fake.onNotes) == .dim)
    let moved = Fake.window(11, "Editor", "main.swift", 500, 450, 600, 400)
    desk.point(at: CGPoint(x: 600, y: 480))
    desk.desktop.windows[0] = moved
    desk.relook()
    check("a window that moves is lit where it went", seen(at: CGPoint(x: 1050, y: 800)) == .clear && seen(at: CGPoint(x: 498, y: 600)) == .ring)
    check("pointing takes no pictures", FakeScreen.captures == 0, "\(FakeScreen.captures)")

    // Choosing.
    desk.open(at: Fake.onStack)
    let view = panel(over: Fake.main)?.contentView
    view?.mouseUp(with: mouse(.leftMouseUp))
    check("a button let go that was never pressed here picks nothing", picker.isVisible && desk.picked.isEmpty)
    desk.click(Fake.onStack)
    check("a click picks what is lit, once", desk.picked == ["main.swift"] && desk.cancelled == 0, "\(desk.picked)")
    check("and the panels go", !picker.isVisible && panels().allSatisfy { !$0.isVisible })
    desk.open(at: Fake.onStack)
    desk.click(Fake.onTides)
    check("a quick click picks what is under it, not what was", desk.picked == ["Tides"], "\(desk.picked)")
    desk.open(at: Fake.onSideDesktop)
    desk.click(Fake.onSideDesktop)
    check("a click on bare desktop picks that display", desk.picked == ["Side Display"], "\(desk.picked)")
    desk.open(at: Fake.onStack)
    desk.desktop = Fake.without(Fake.editor)
    desk.click(Fake.onStack)
    check("a window that closed under the click picks nothing", desk.picked.isEmpty && picker.isVisible, "\(desk.picked)")
    check("and what is there now lights up", seen(at: Fake.onTides) == .clear)
    desk.click(Fake.onStack)
    check("for the next click", desk.picked == ["Tides"], "\(desk.picked)")
    desk.open(at: Fake.onStack)
    press(.enter)
    check("return picks too", desk.picked == ["main.swift"], "\(desk.picked)")

    // The bar.
    desk.open(at: Fake.onStack)
    let bar = Pointing(desktop: Fake.desktop, pointer: Fake.onStack).bar!
    let onButton = CGPoint(x: bar.button.midX, y: bar.button.midY)
    let host = panel(over: Fake.main)?.contentView?.subviews.last?.frame ?? .zero
    check("the bar is drawn where its clicks land",
          host.insetBy(dx: PickerBarView.shadowMargin, dy: PickerBarView.shadowMargin)
              == CGRect(x: bar.frame.minX, y: 900 - bar.frame.maxY, width: bar.frame.width, height: bar.frame.height), "\(host)")
    check("the first click counts, on either display and on the bar",
          [Fake.onStack, Fake.onNotes, onButton].allSatisfy { clicked(at: $0)?.acceptsFirstMouse(for: nil) == true })
    let off = drawnBar(isPointedAt: false), on = drawnBar(isPointedAt: true)
    let button = bar.button.offsetBy(dx: -bar.frame.minX, dy: -bar.frame.minY)
    let lights = extent { abs(Int(off[$0]) - Int(on[$0])) > 4 }
    check("so is its button", lights == button, "\(lights), want \(button)")
    let inside = CGRect(origin: .zero, size: bar.frame.size).insetBy(dx: 3, dy: 3)
    let marks = extent { off[$0] > 90 && inside.contains(CGPoint(x: $0 / 4 % 64, y: $0 / 4 / 64)) }
    check("and nothing else is drawn on it", !marks.isEmpty && button.contains(marks), "\(marks)")
    desk.point(at: Fake.onNotes)
    check("and moves to the display the pointer goes to", panel(over: Fake.main)?.contentView?.subviews.count == 1
              && panel(over: Fake.side)?.contentView?.subviews.count == 2)
    /// Clicks all over the bar but its button, looking at the ground after each.
    func clicksRoundButton(leave ground: Seen) -> Bool {
        stride(from: bar.frame.minX + 1, to: bar.frame.maxX, by: 7).allSatisfy { x in
            stride(from: bar.frame.minY + 1, to: bar.frame.maxY, by: 7).allSatisfy { y in
                if bar.button.contains(CGPoint(x: x, y: y)) { return true }
                desk.click(CGPoint(x: x, y: y))
                return picker.isVisible && desk.picked.isEmpty && seen(at: CGPoint(x: 20, y: 400)) == ground
            }
        }
    }
    check("no click on the rest of the bar picks anything or spreads the windows", clicksRoundButton(leave: .dim), "\(desk.picked)")
    desk.point(at: onButton)
    check("the button lifts the dim", seen(at: Fake.onStack) == .clear && seen(at: CGPoint(x: 1, y: 450)) == .ring && seen(at: Fake.onNotes) == .dim)
    desk.click(onButton)
    check("and picks the whole display", desk.picked == ["Main Display"], "\(desk.picked)")
    desk.open(at: onButton)
    let under = panel(over: Fake.main)?.contentView
    under?.mouseDown(with: mouse(.leftMouseDown))
    desk.pointer = Fake.onStack
    under?.mouseUp(with: mouse(.leftMouseUp))
    check("a press on the button let go somewhere else does nothing", desk.picked.isEmpty && picker.isVisible && seen(at: Fake.onStack) == .clear, "\(desk.picked)")

    // Record Entire Screen….
    desk.open(at: Fake.onStack, screens: true)
    check("choosing a screen lights the display under the pointer", seen(at: Fake.onDesktop) == .clear && seen(at: Fake.onNotes) == .dim)
    desk.click(Fake.onStack)
    check("and one click picks it, windows or not", desk.picked == ["Main Display"], "\(desk.picked)")
    desk.open(at: Fake.onStack)
    picker.selectScreens()
    press(.enter)
    check("switching to screens while pointing does the same", desk.picked == ["Main Display"], "\(desk.picked)")

    // Every window spread out.
    func seat(_ window: CapturableWindow) -> CGRect { Spread(of: Fake.desktop).seats.first { $0.window.id == window.id }!.frame }
    func corner(_ window: CapturableWindow) -> CGPoint { CGPoint(x: seat(window).minX + 20, y: seat(window).midY) }
    let all = Fake.desktop.windows
    FakeScreen.colour = .red
    FakeScreen.holding = [Fake.tides.id]
    desk.open(at: CGPoint(x: 20, y: 400))
    press(.tab)
    check("tab spreads every window, each a card at once",
          picker.isVisible && all.allSatisfy { seen(at: corner($0)) == .card(faint: true) }, "\(all.map { seen(at: corner($0)) })")
    check("over ground that hides the real ones", seen(at: CGPoint(x: 20, y: 400)) == .ground, "\(seen(at: CGPoint(x: 20, y: 400)))")
    pump(0.2)
    check("pictures come as they are ready, and a slow one holds up only itself",
          all.allSatisfy { seen(at: corner($0)) == ($0.id == Fake.tides.id ? .card(faint: true) : .picture(.red, faint: true)) },
          "\(all.map { seen(at: corner($0)) })")
    check("each at the size it is drawn", all.allSatisfy { FakeScreen.asked[$0.id] == CGSize(width: seat($0).width.rounded(), height: seat($0).height.rounded()) })
    FakeScreen.deliverHeld()
    pump(0.1)
    check("then the slow one", seen(at: corner(Fake.tides)) == .picture(.red, faint: true))
    desk.point(at: corner(Fake.recipes))
    check("the one under the pointer is lit, with a ring", seen(at: corner(Fake.recipes)) == .picture(.red, faint: false)
              && seen(at: CGPoint(x: seat(Fake.recipes).minX - 1.5, y: seat(Fake.recipes).midY)) == .ring, "\(seen(at: corner(Fake.recipes)))")
    check("and the others aren't", seen(at: corner(Fake.editor)) == .picture(.red, faint: true))
    func green(in window: CapturableWindow, from d: CGFloat) -> Int? { pixel(at: CGPoint(x: seat(window).minX + d, y: seat(window).midY))?[1] }
    let edges = [Fake.editor, Fake.recipes].map { window in [0, 4].map { green(in: window, from: $0) ?? -1 } }
    if hasSeatEdge {
        check("each one that isn't lit has a faint line inside its edge", edges[0][0] > 20 && edges[0][1] < 5 && edges[1].allSatisfy { $0 < 5 }, "\(edges)")
    }
    check("only its title shows", titles() == ["Recipes"], "\(titles())")
    desk.click(CGPoint(x: 20, y: 400))
    check("a click on the ground picks nothing", desk.picked.isEmpty && picker.isVisible)
    check("and no title shows there", titles() == [], "\(titles())")
    check("nor does a click on the bar put them back", clicksRoundButton(leave: .ground), "\(desk.picked)")
    desk.point(at: onButton)
    check("its button shows the real display again", seen(at: Fake.onStack) == .clear)
    desk.click(corner(Fake.recipes))
    check("a click picks the hidden window", desk.picked == ["Recipes"], "\(desk.picked)")
    pump(0.1)
    check("and lets go of every picture", livePictures.total == 0, "\(livePictures.total) still held")

    desk.open(at: Fake.onStack)
    press(.tab)
    pump(0.2)
    check("their pictures are kept while they are spread", seen(at: corner(Fake.mail)) == .picture(.red, faint: true) && livePictures.total == all.count, "\(livePictures.total) held")
    press(.tab)
    pump(0.1)
    check("tab again puts them back", picker.isVisible && seen(at: Fake.onStack) == .clear && seen(at: Fake.onDesktop) == .dim)
    check("and lets go of the pictures", livePictures.total == 0, "\(livePictures.total) still held")
    FakeScreen.colour = .green
    press(.tab)
    pump(0.2)
    check("the next spread takes its own", seen(at: corner(Fake.recipes)) == .picture(.green, faint: true), "\(seen(at: corner(Fake.recipes)))")
    desk.point(at: CGPoint(x: 20, y: 400))
    press(.right)
    press(.right)
    press(.enter)
    check("the arrows and return pick without the pointer", desk.picked == [Spread(of: Fake.desktop).seats[1].window.title], "\(desk.picked)")

    desk.open(at: CGPoint(x: 20, y: 400))
    press(.tab)
    press(.right)
    desk.click(CGPoint(x: 20, y: 400))
    check("a click goes by the pointer, whatever the arrows chose", desk.picked.isEmpty && picker.isVisible, "\(desk.picked)")
    desk.open(at: Fake.onStack)
    let untitled = Fake.window(16, "Player", "", 40, 60, 300, 200)
    desk.desktop.windows.append(untitled)
    desk.relook()
    press(.tab)
    let place = Spread(of: desk.desktop).seats.first { $0.window.id == 16 }!.frame
    desk.point(at: CGPoint(x: place.midX, y: place.midY))
    check("a window with no title goes by its app", titles() == ["Player"], "\(titles())")

    // Pictures that come late, or not at all.
    FakeScreen.colour = .red
    FakeScreen.holding = [Fake.tides.id]
    desk.open(at: Fake.onStack)
    press(.tab)
    pump(0.1)
    press(.tab)
    FakeScreen.colour = .green
    let late = FakeScreen.held
    FakeScreen.held = []
    press(.tab)
    pump(0.1)
    late.forEach { $0() }
    pump(0.1)
    check("a late picture stays out of the next spread", seen(at: corner(Fake.tides)) == .card(faint: true), "\(seen(at: corner(Fake.tides)))")
    check("and is let go", livePictures.of(.red) == 0, "\(livePictures.of(.red)) held")
    press(.esc)
    FakeScreen.deliverHeld()
    pump(0.1)
    check("a picture that comes after closing is let go", livePictures.total == 0, "\(livePictures.total) held")
    let taken = FakeScreen.captures
    desk.open(at: Fake.onStack)
    press(.tab)
    press(.esc)
    pump()
    check("closing at once takes none", FakeScreen.captures == taken, "\(FakeScreen.captures - taken) taken")

    FakeScreen.failing = [Fake.tides.id]
    desk.open(at: Fake.onStack)
    press(.tab)
    pump(0.2)
    check("a window that can't be photographed keeps its card",
          seen(at: corner(Fake.tides)) == .card(faint: true) && seen(at: corner(Fake.recipes)) == .picture(.green, faint: true))
    FakeScreen.failing = []
    FakeScreen.refused = true
    desk.open(at: CGPoint(x: 20, y: 400))
    press(.tab)
    pump(0.2)
    check("so does every window when macOS refuses", all.allSatisfy { seen(at: corner($0)) == .card(faint: true) })
    desk.click(corner(Fake.tides))
    check("and it can still be picked", desk.picked == ["Tides"], "\(desk.picked)")
    FakeScreen.refused = false

    // The keyboard.
    desk.open(at: Fake.onNotes)
    check("the display under the pointer gets the keys", keyWindow != nil && keyWindow === panel(over: Fake.side))
    keyWindow = nil
    desk.relook()
    check("and takes them back if something else does", keyWindow === panel(over: Fake.side))

    // Every way it ends.
    desk.open(at: Fake.onStack)
    press(.q, .command)
    check("any other key does nothing, and goes nowhere", picker.isVisible && desk.cancelled == 0)
    press(.esc)
    desk.ended("esc ends it")
    desk.open(at: Fake.onStack)
    press(.tab)
    press(.esc)
    desk.ended("esc ends it from the spread")
    desk.open(at: Fake.onStack)
    let right = panel(over: Fake.main)?.contentView
    right?.rightMouseDown(with: mouse(.rightMouseDown))
    right?.rightMouseUp(with: mouse(.rightMouseUp))
    desk.ended("a right click ends it")
    for (name, event) in [("the display sleeping", NSWorkspace.screensDidSleepNotification),
                          ("another user's session", NSWorkspace.sessionDidResignActiveNotification)] {
        desk.open(at: Fake.onStack)
        NSWorkspace.shared.notificationCenter.post(name: event, object: nil)
        pump(0.05)
        desk.ended("\(name) ends it")
    }
    desk.open(at: Fake.onStack)
    desk.desktop.screens = [Fake.main]
    desk.relook()
    desk.ended("a display going away ends it")
    picker.idleLimit = 1
    desk.open(at: Fake.onStack)
    for i in 0..<12 { desk.point(at: CGPoint(x: 400 + i, y: 300)); pump(0.1) }
    check("a moving pointer keeps it open", picker.isVisible)
    pump(1.3)
    desk.ended("left alone, it ends")
    picker.idleLimit = 60
    desk.desktop.screens = []
    desk.cancelled = 0
    desk.picked = []
    picker.show()
    desk.ended("with no display there is nothing to open")

    desk.open(at: Fake.onStack)
    let before = panels().count
    picker.show()
    check("opening twice makes one set of panels", panels().count == before)
    picker.close(cancelled: true)
    check("a second press of the shortcut closes it", !picker.isVisible && desk.cancelled == 1)

    check("it never made the app active or hid it", calls.isEmpty, "\(calls)")
    pump(0.1)
    check("nothing is held at the end", livePictures.total == 0, "\(livePictures.total) still held")
    check("nothing was shown", NSApp.windows.allSatisfy { !$0.isVisible })
}

/// The panels hold every display, so an app that hangs under them has to go.
@MainActor func stallCase() {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--stall"]
    let out = Pipe()
    child.standardOutput = out
    try! child.run()
    let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    child.waitUntilExit()
    check("a short stall while choosing is let be", said.contains("after the short stall"))
    check("an app that hangs while choosing quits, so the screen isn't held",
          child.terminationStatus == 3 && !said.contains("after the long stall"), "exit \(child.terminationStatus)")
}

@MainActor func stallChild() -> Never {
    let desk = Desk()
    desk.picker.stallLimit = 2
    desk.open(at: Fake.onStack)
    pump(3.6)
    Thread.sleep(forTimeInterval: 1.5)
    print("after the short stall")
    fflush(stdout)
    pump(0.2)
    Thread.sleep(forTimeInterval: 6)
    print("after the long stall")
    exit(0)
}
