import AppKit
import SwiftUI

// A recording picked up from the saved pill: the shipping PillController, with presses handed
// to its panel and FakeDrag answering for AppKit. No pill is ever shown, so whether one is up
// is what it was last told. A quick take's pill must not notice any of it.

/// Pills as they would be on a screen.
private enum Up {
    nonisolated(unsafe) static var panels: Set<ObjectIdentifier> = []

    static func install() {
        let show: @convention(block) (NSWindow) -> Void = { panels.insert(ObjectIdentifier($0)) }
        let isUp: @convention(block) (NSWindow) -> Bool = { panels.contains(ObjectIdentifier($0)) }
        let original = class_getMethodImplementation(NSWindow.self, #selector(NSWindow.orderOut(_:)))!
        let out: @convention(block) (NSWindow, Any?) -> Void = { window, sender in
            panels.remove(ObjectIdentifier(window))
            unsafeBitCast(original, to: (@convention(c) (NSWindow, Selector, Any?) -> Void).self)(window, #selector(NSWindow.orderOut(_:)), sender)
        }
        for (selector, block, types) in [(#selector(NSWindow.orderFrontRegardless), show as Any, "v@:"),
                                         (#selector(getter: NSWindow.isVisible), isUp as Any, "B@:"),
                                         (#selector(NSWindow.orderOut(_:)), out as Any, "v@:@")] {
            guard class_addMethod(PillPanel.self, selector, imp_implementationWithBlock(block), types) else {
                print("  FAIL  PillPanel has its own \(selector); stopping before anything could show")
                exit(1)
            }
        }
    }
}

@MainActor private final class Hand {
    let pill = PillController()
    var revealed: [URL] = [], letGo: [Bool] = [], hovers: [Bool] = []
    var pointer = NSPoint(x: -5000, y: -5000)
    private var hit: NSView?

    /// `dismisses`: the pill goes once what it held was taken, as the session has it.
    init(dismisses: Bool = false) {
        pill.pointer = { [unowned self] in pointer }
        pill.onReveal = { [unowned self] in revealed.append($0) }
        pill.onHoverChanged = { [unowned self] in hovers.append($0) }
        pill.onLetGo = { [unowned self] in
            letGo.append($0)
            if dismisses, $0 { pill.fadeOut() }
        }
    }

    var panel: PillPanel { Mirror(reflecting: pill).children.first { $0.label == "panel" }!.value as! PillPanel }
    var hosting: NSHostingView<PillView> { panel.contentView!.subviews[0] as! NSHostingView<PillView> }
    var isUp: Bool { panel.isVisible }
    var middle: CGFloat { panel.frame.height / 2 }

    /// Whatever a press there is handed to.
    func hit(at p: NSPoint) -> NSView? { panel.contentView!.hitTest(p) }

    func down(_ p: NSPoint, clicks: Int = 1) {
        hit = hit(at: p)
        hit?.mouseDown(with: event(.leftMouseDown, p, clicks))
    }
    func move(_ p: NSPoint) { hit?.mouseDragged(with: event(.leftMouseDragged, p, 1)) }
    func up(_ p: NSPoint, clicks: Int = 1) { hit?.mouseUp(with: event(.leftMouseUp, p, clicks)) }
    func click(_ p: NSPoint, clicks: Int = 1) { down(p, clicks: clicks); up(p, clicks: clicks) }
    func pickUp(_ p: NSPoint) {
        FakeDrag.begun = []
        down(p)
        move(NSPoint(x: p.x, y: p.y + 6))
    }
    func drop(taken: Bool) {
        FakeDrag.begun[0].source.draggingSession?(FakeDrag.session, endedAt: .zero, operation: taken ? .copy : [])
        FakeDrag.begun = []
    }

    private func event(_ type: NSEvent.EventType, _ p: NSPoint, _ clicks: Int) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                           eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    /// How red the middle of the picture's place is right now, which `drawn` can't say: it
    /// draws a fade as if it were over.
    func redness() -> CGFloat {
        let view = hosting, rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        return rep.colorAt(x: Int((Theme.pillShadowMargin + 30) * scale), y: Int(middle * scale))!.redComponent
    }

    /// The pill as drawn, two pixels to a point.
    func drawn() -> Drawing { Drawing(hosting.rootView) }
}

private struct Drawing: Equatable {
    let width: Int, height: Int
    private(set) var pixels: [UInt8]

    @MainActor init(_ view: PillView) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = renderer.cgImage!
        (width, height) = (image.width, image.height)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func count(_ isIt: (_ r: Int, _ g: Int, _ b: Int) -> Bool) -> Int {
        stride(from: 0, to: pixels.count, by: 4).reduce(0) { $0 + (isIt(Int(pixels[$1]), Int(pixels[$1 + 1]), Int(pixels[$1 + 2])) ? 1 : 0) }
    }
    /// The check's.
    var green: Int { count { r, g, b in g > 120 && r < 60 && b > 80 && b < 150 } }
    /// The made-up picture's.
    var red: Int { count { r, g, b in r > 200 && g < 60 && b < 60 } }
}

private func onePicture(_ colour: NSColor) -> CGImage {
    let context = CGContext(data: nil, width: 198, height: 124, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(colour.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 198, height: 124))
    return context.makeImage()!
}

@MainActor func carryCases() {
    Up.install()
    try! FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let file = scratch.appendingPathComponent("carried.mp4"), other = scratch.appendingPathComponent("other.mp4")
    for url in [file, other] { try! Data("a recording".utf8).write(to: url) }
    let saved = PillState.saved(url: file, duration: 42), first = onePicture(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    let far = NSPoint(x: -5000, y: -5000)

    /// A pill for a take that has just been saved.
    func justSaved(dismisses: Bool = false, picture: Bool = true) -> Hand {
        let hand = Hand(dismisses: dismisses)
        hand.pill.show(.recording(elapsed: 42))
        hand.pill.update(saved)
        if picture { hand.pill.hold(first, of: file) }
        pump(0.05)
        return hand
    }

    // Whose presses these are.
    let quick: [(String, PillState)] = [
        ("starting", .starting), ("recording", .recording(elapsed: 5)), ("transcribing", .finishing(url: file, duration: 5, status: "Transcribing…", done: false)),
        ("pasted", .finishing(url: file, duration: 5, status: "Pasted", done: true)), ("no mic", .noMic(wanted: ["Mic"])),
    ]
    var hand = Hand()
    var taken: [String] = [], held: [String] = [], redrawn: [String] = []
    for (name, state) in quick + [("countdown", .countdown(remaining: 3, appName: "App"))] {
        hand.pill.show(state)
        hand.pointer = far
        pump(0.02)
        for x in stride(from: Theme.pillShadowMargin + 8, to: hand.panel.frame.width - Theme.pillShadowMargin - 8, by: 6) {
            let view = hand.hit(at: NSPoint(x: x, y: hand.middle))
            if view?.isDescendant(of: hand.hosting) != true || (view === hand.hosting && view!.acceptsFirstMouse(for: nil)) { taken.append("\(name) at \(x)") }
        }
        let before = hand.drawn()
        hand.pointer = NSPoint(x: hand.panel.frame.midX, y: hand.panel.frame.midY)
        hand.pill.hold(first, of: file)
        hand.hosting.rootView.onHoverChanged(true)
        if hand.pill.isHeldUp { held.append(name) }
        if hand.drawn() != before { redrawn.append(name) }
        hand.hosting.rootView.onHoverChanged(false)
    }
    check("a quick take's pill, and any that isn't saved yet, takes presses as it always did", taken.isEmpty, "\(taken.first ?? "")")
    check("a pointer on it holds nothing up", held.isEmpty, "\(held)")
    check("and it looks the same with one there and a picture ready", redrawn.isEmpty, "\(redrawn)")
    check("the session still hears the pointer come and go", hand.hovers == Array(repeating: [true, false], count: quick.count + 1).flatMap { $0 }, "\(hand.hovers)")

    // One calm arrival.
    hand = justSaved(picture: false)
    let empty = hand.drawn(), wide = hand.panel.frame
    check("nothing is in the picture's place until it is ready, not even the check", empty.green == 0 && empty.red == 0, "\(empty.green) green, \(empty.red) red")
    hand.pill.hold(first, of: file)
    var fade = [hand.redness()]
    for _ in 0..<40 { pump(0.01); fade.append(hand.redness()) }
    let filled = hand.drawn()
    check("then the picture is, and still no check", filled.red > 2000 && filled.green == 0, "\(filled.red) red, \(filled.green) green")
    check("coming in without a jump", fade[0] < 0.3 && fade.last! > 0.8 && zip(fade, fade.dropFirst()).allSatisfy { $1 >= $0 - 0.02 },
          fade.enumerated().filter { $0.offset % 5 == 0 }.map { String(format: "%.2f", $0.element) }.joined(separator: " "))
    check("and the pill is as wide as it was", hand.panel.frame == wide && filled.width == empty.width, "\(hand.panel.frame) \(wide)")
    hand.pill.hold(nil, of: file)
    let checked = hand.drawn()
    check("a recording that gives no picture has the check there, in the same width", checked.green > 200 && checked.width == empty.width, "\(checked.green) green")
    hand.hosting.rootView.onHoverChanged(true)
    let lit = hand.drawn()
    check("which lights up like a picture", lit != checked && abs(lit.green - checked.green) < 20, "differs=\(lit != checked), \(lit.green) green, was \(checked.green)")
    hand.hosting.rootView.onHoverChanged(false)
    hand.pickUp(NSPoint(x: hand.panel.frame.width / 2, y: hand.middle))
    check("and goes with the file like one", hand.drawn().green == 0)
    hand.drop(taken: false)
    hand.pill.show(.recording(elapsed: 1))
    hand.pill.hold(first, of: file)
    hand.pill.update(saved)
    check("a picture that is ready before the pill is shown with it", hand.drawn().red > 2000)
    hand.pill.show(.recording(elapsed: 1))
    hand.pill.update(saved)
    check("the next take doesn't show the last one's", hand.drawn().red == 0)
    hand.pill.hold(first, of: other)
    check("nor another recording's", hand.drawn().red == 0)
    let shelf = Shelf("carried", backgrounds: 0)
    var pictures: [(URL, Bool)] = []
    shelf.shelf.onPicture = { pictures.append(($1, $0 != nil)) }
    let movie = scratch.appendingPathComponent("pictured.mp4")
    makeMovie([.init(srgbRed: 1, green: 0, blue: 0, alpha: 1)], at: movie)
    shelf.recents.record(movie)
    check("saving a recording has its picture made for the pill", until { pictures.count == 1 } && pictures.first?.0.path == movie.path && pictures.first?.1 == true, "\(pictures)")
    shelf.recents.record(file)
    check("and says when there is none", until { pictures.count == 2 } && pictures.last?.0.path == file.path && pictures.last?.1 == false, "\(pictures)")

    // The name.
    let long = scratch.appendingPathComponent("a much longer name than the other one has.mp4")
    func named(_ state: (URL) -> PillState) -> Bool { Drawing(PillView(state: state(file), freezeAnimation: true)) != Drawing(PillView(state: state(long), freezeAnimation: true)) }
    check("the file's name isn't on the pill", !named { .saved(url: $0, duration: 42) })
    check("but it still is on a quick take's", named { .finishing(url: $0, duration: 5, status: "Pasted", done: true) })

    // Clicks.
    hand = justSaved()
    let xs = Array(stride(from: Theme.pillShadowMargin + 1, to: hand.panel.frame.width - Theme.pillShadowMargin, by: 1))
    check("the saved pill takes every press on it, and the first click", xs.allSatisfy { hand.hit(at: NSPoint(x: $0, y: hand.middle)) === hand.panel.contentView }
              && hand.panel.contentView!.acceptsFirstMouse(for: nil))
    check("but none beside it", hand.hit(at: NSPoint(x: 10, y: hand.middle)) == nil && hand.hit(at: NSPoint(x: hand.panel.frame.width / 2, y: 10)) == nil)
    let shows = xs.filter { x in
        hand.revealed = []
        hand.click(NSPoint(x: x, y: hand.middle))
        return hand.revealed == [file]
    }
    check("a click anywhere on it shows it in Finder, once", shows == xs, "\(shows.count) of \(xs.count) places")
    let onPicture = NSPoint(x: Theme.pillShadowMargin + 30, y: hand.middle), onWord = NSPoint(x: hand.panel.frame.width / 2, y: hand.middle),
        onTime = NSPoint(x: hand.panel.frame.width - Theme.pillShadowMargin - 20, y: hand.middle)
    check("each says it has been let go, with nothing taken", hand.letGo == Array(repeating: false, count: xs.count), "\(hand.letGo.count) of \(xs.count)")
    hand.revealed = []
    hand.click(onTime, clicks: 2)
    check("the second half of a double click, which may have begun on Stop, shows nothing", hand.revealed.isEmpty)
    FakeDrag.begun = []
    hand.down(onTime)
    hand.move(NSPoint(x: onTime.x + 2, y: onTime.y - 2))
    hand.up(NSPoint(x: onTime.x + 2, y: onTime.y - 2))
    check("a press that wavers is a click", FakeDrag.begun.isEmpty && hand.revealed == [file])

    // Picked up.
    for (name, place) in [("the picture", onPicture), ("the word", onWord), ("the time", onTime)] {
        hand = justSaved(dismisses: true)
        hand.pickUp(place)
        check("a press on \(name) that moves picks the recording up", FakeDrag.begun.count == 1 && FakeDrag.begun[0].items.count == 1 && FakeDrag.begun[0].view === hand.panel.contentView)
        let frame = FakeDrag.begun[0].items[0].draggingFrame.insetBy(dx: RecordingDrag.shadowMargin, dy: RecordingDrag.shadowMargin)
        check("as the bar's picture, under the pointer", frame.size == PickerBar.recordingSize && abs(frame.midX - place.x) < 1 && abs(frame.midY - place.y - 6) < 1, "\(frame)")
        hand.drop(taken: true)
        check("without showing it in Finder", hand.revealed.isEmpty)
    }
    let board = NSPasteboard.withUniqueName()
    hand = justSaved(dismisses: true)
    hand.pickUp(onPicture)
    board.writeObjects([FakeDrag.begun[0].items[0].item as! NSPasteboardWriting])
    check("what is carried is the file itself", board.string(forType: .fileURL).flatMap(URL.init(string:))?.path == file.path)
    board.releaseGlobally()
    let source = FakeDrag.begun[0].source
    check("as a copy, wherever it goes", [NSDraggingContext.outsideApplication, .withinApplication].allSatisfy { source.draggingSession(FakeDrag.session, sourceOperationMaskFor: $0) == .copy })
    check("the pill lets the drop through to what is under it", hand.panel.ignoresMouseEvents)
    check("its picture has gone from it", hand.drawn().red == 0)
    pump(0.3)
    check("it stays, faint", hand.isUp && abs(hand.panel.alphaValue - 0.45) < 0.01, "up=\(hand.isUp) alpha=\(hand.panel.alphaValue)")
    check("and is held up with the pointer far from it", hand.pill.isHeldUp)

    // Taken, and not.
    hand.drop(taken: true)
    check("once something takes it nothing holds the pill up", hand.letGo == [true] && !hand.pill.isHeldUp)
    check("and the picture doesn't come back to it", hand.drawn().red == 0)
    check("and it goes", until(1) { !hand.isUp } && hand.panel.alphaValue == 1 && !hand.panel.ignoresMouseEvents, "up=\(hand.isUp)")
    hand = justSaved(dismisses: true)
    hand.pickUp(onPicture)
    check("what nothing takes slides back", FakeDrag.slidesBack)
    pump(0.2)
    hand.drop(taken: false)
    pump(0.2)
    check("to a pill that is as it was", hand.isUp && hand.panel.alphaValue == 1 && !hand.panel.ignoresMouseEvents && hand.drawn().red > 2000 && hand.letGo == [false],
          "alpha=\(hand.panel.alphaValue) red=\(hand.drawn().red) \(hand.letGo)")
    hand.pickUp(onTime)
    check("and can be picked up again", FakeDrag.begun.count == 1)
    hand.drop(taken: true)

    // A drag AppKit never began, and a file that has gone.
    hand = justSaved()
    FakeDrag.begins = false
    hand.pickUp(onTime)
    hand.move(NSPoint(x: onTime.x, y: onTime.y + 40))
    check("a drag that never begins leaves the pill as it was", hand.isUp && hand.panel.alphaValue == 1 && !hand.panel.ignoresMouseEvents && FakeDrag.begun.count == 1)
    hand.up(onTime)
    check("and is let go like any press, showing nothing", hand.letGo == [false] && !hand.pill.isHeldUp && hand.revealed.isEmpty)
    FakeDrag.begins = true
    let gone = scratch.appendingPathComponent("gone.mp4")
    hand.pill.show(.recording(elapsed: 1))
    hand.pill.update(.saved(url: gone, duration: 1))
    pump(0.05)
    hand.pickUp(onWord)
    hand.up(onWord)
    check("a recording that has been deleted can't be picked up", FakeDrag.begun.isEmpty && !hand.pill.isHeldUp && hand.revealed.isEmpty)

    // Another take while something is being carried.
    let plain = Hand()
    plain.pill.show(.starting)
    pump(0.05)
    let usual = (frame: plain.panel.frame, look: plain.drawn())
    hand = justSaved(dismisses: true)
    hand.pickUp(onPicture)
    pump(0.2)
    hand.pill.show(.starting)
    func isUsual() -> Bool { hand.isUp && hand.panel.alphaValue == 1 && !hand.panel.ignoresMouseEvents && hand.hit(at: NSPoint(x: hand.panel.frame.width / 2, y: hand.middle)) === hand.hosting }
    check("a take that starts meanwhile has the pill any take has", isUsual() && hand.panel.frame == usual.frame && hand.drawn() == usual.look)
    check("what is still carried has nothing to slide back to", !FakeDrag.slidesBack)
    hand.pill.update(.recording(elapsed: 0))
    hand.drop(taken: true)
    pump(0.7)
    check("and the end of the drag does nothing to that pill", isUsual() && hand.letGo.isEmpty, "up=\(hand.isUp) alpha=\(hand.panel.alphaValue) \(hand.letGo)")

    hand = justSaved(dismisses: true)
    hand.pickUp(onPicture)
    hand.pill.show(.countdown(remaining: 3, appName: "App"))
    hand.pill.hide()
    check("one called off meanwhile leaves the panel for the drag, clear and in nobody's way", hand.isUp && hand.panel.alphaValue == 0 && hand.panel.ignoresMouseEvents)
    hand.drop(taken: true)
    check("until the drag is over", !hand.isUp && hand.panel.alphaValue == 1 && hand.letGo.isEmpty)
    hand.pill.show(.recording(elapsed: 0))
    check("and the next take's Stop can be pressed", isUsual())

    hand = justSaved(dismisses: true)
    hand.pickUp(onPicture)
    hand.pill.fadeOut()
    pump(0.2)
    hand.drop(taken: true)
    check("a drop while the pill is being put away leaves it going", until(1) { !hand.isUp })
    hand.pill.show(.recording(elapsed: 0))
    check("and the next take's Stop can be pressed then too", isUsual())
    hand = justSaved(dismisses: true)
    hand.pickUp(onPicture)
    hand.pill.fadeOut()
    pump(0.8)
    check("a pill put away under a drag stays for it, clear", hand.isUp && hand.panel.alphaValue == 0 && hand.panel.ignoresMouseEvents)
    hand.drop(taken: false)
    check("and goes with it", !hand.isUp && hand.letGo.isEmpty)

    // The last half second.
    for (name, act) in [("let go", { (hand: Hand) in hand.up(onWord) }), ("dropped", { hand in hand.move(NSPoint(x: onWord.x, y: onWord.y + 9)); pump(0.2); hand.drop(taken: false) })] {
        hand = justSaved()
        FakeDrag.begun = []
        hand.pill.fadeOut()
        pump(0.25)
        check("a pill on its way out is partly gone", hand.panel.alphaValue < 0.95 && hand.isUp, "\(hand.panel.alphaValue)")
        hand.down(onWord)
        pump(0.8)
        check("a press on it brings it back for as long as it lasts", hand.isUp && hand.panel.alphaValue == 1, "up=\(hand.isUp) alpha=\(hand.panel.alphaValue)")
        act(hand)
        check("\(name), it goes, and the session, which had let it go already, isn't told", until(1.5) { !hand.isUp } && hand.letGo.isEmpty, "up=\(hand.isUp) \(hand.letGo)")
        check(name == "let go" ? "having shown the file, as any click does" : "having shown nothing", hand.revealed == (name == "let go" ? [file] : []), "\(hand.revealed)")
    }

    // What the session asks before it lets the pill go.
    hand = justSaved()
    check("a saved pill nobody is at isn't held up", !hand.pill.isHeldUp)
    hand.pointer = NSPoint(x: hand.panel.frame.midX, y: hand.panel.frame.midY)
    check("one with the pointer on it is", hand.pill.isHeldUp)
    hand.pointer = NSPoint(x: hand.panel.frame.midX, y: hand.panel.frame.minY + 5)
    check("one with the pointer only in its shadow isn't", !hand.pill.isHeldUp)
    hand.pointer = far
    hand.down(onWord)
    check("one that is pressed is", hand.pill.isHeldUp)
    hand.up(onWord)
    check("until it is let go", !hand.pill.isHeldUp)
    let quiet = hand.drawn()
    hand.pointer = NSPoint(x: hand.panel.frame.midX, y: hand.panel.frame.midY)
    hand.pill.show(.recording(elapsed: 1))
    hand.pill.update(saved)
    hand.pill.hold(first, of: file)
    check("a pointer that was there before the take was saved lights the picture", hand.drawn() != quiet)
    hand.hosting.rootView.onHoverChanged(false)
    check("until it leaves", hand.drawn() == quiet)

    // What VoiceOver is told, which SwiftUI works out only once something asks.
    (NSApp as NSObject).accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    hand = justSaved()
    pump(0.2)
    let parts = hand.hosting.accessibilityChildren() as? [NSObject] ?? []
    func says(_ part: NSObject, _ key: String) -> String { part.value(forKey: key) as? String ?? "" }
    check("VoiceOver has the saved pill as one button that says the file's name", parts.count == 1 && says(parts[0], "accessibilityRole") == "AXButton"
              && says(parts[0], "accessibilityLabel") == "Saved carried.mp4, 0:42", "\(parts.map { "\(says($0, "accessibilityRole")) \(says($0, "accessibilityLabel"))" })")
    _ = parts.first?.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
    check("and pressing it shows the file in Finder", hand.revealed == [file], "\(hand.revealed)")
    hand.pill.show(.finishing(url: file, duration: 5, status: "Pasted", done: true))
    pump(0.2)
    let words = (hand.hosting.accessibilityChildren() as? [NSObject] ?? []).map { says($0, "accessibilityValue") }
    check("a quick take's is told as it always was", words == ["", "Saved ", "carried.mp4", " · 0:05", "Pasted"], "\(words)")
    check("nothing was shown", NSApp.windows.allSatisfy { $0 is PillPanel || !$0.isVisible })
}
