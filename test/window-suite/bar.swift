import AVFoundation
import AppKit
import SwiftUI

// The bar with something in it: the shipping shelf, backgrounds and recent recordings,
// on files this makes in a scratch folder. Finder is never asked for anything.

let hasSeatEdge = true

@MainActor func squareBar(isPointedAt: Bool) -> PickerBarView {
    PickerBarView(bar: PickerBar(on: Fake.main), pointedAt: isPointedAt ? .screen : nil)
}

/// Where each part goes, and what a point on it means.
@MainActor func barRules() {
    func bar(_ recording: Bool, _ backgrounds: Int, scrolled: CGFloat = 0) -> PickerBar {
        PickerBar(on: Fake.main, holding: BarHoldings(hasRecording: recording, backgrounds: backgrounds), scrolled: scrolled)
    }
    let square = bar(false, 0), full = bar(true, 8), many = bar(true, 30)
    check("the bar is a square until it holds more, and grows part by part",
          [square, bar(false, 1), bar(true, 0), bar(true, 1), full, many].map(\.frame.size)
              == [(64, 64), (64, 64), (188, 82), (188, 82), (407, 82), (407, 82)].map { CGSize(width: $0.0, height: $0.1) })
    check("its foot stays where it is, in the middle", [square, bar(true, 0), full, many].allSatisfy {
        $0.frame.maxY == square.frame.maxY && abs($0.frame.midX - 720) <= 0.5
    })
    func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    check("each part answers for itself", full.part(at: centre(full.recording!)) == .recording && full.part(at: centre(full.button)) == .screen
              && (0..<8).allSatisfy { full.part(at: centre(full.tile($0))) == .background($0) })
    check("and the space between them for nothing", (full.splits.map(centre) + [CGPoint(x: full.frame.minX + 3, y: full.frame.midY)]).allSatisfy { full.part(at: $0) == nil })
    check("backgrounds that fit read along the rows", full.tile(1).minX > full.tile(0).minX && full.tile(1).minY == full.tile(0).minY
              && full.tile(4).minX == full.tile(0).minX && full.tile(4).minY > full.tile(0).minY)
    check("more run down the columns", many.tile(1).minX == many.tile(0).minX && many.tile(2).minX > many.tile(0).minX && full.strip == many.strip)
    let row = stride(from: full.tile(0).minX, to: full.tile(3).maxX, by: 0.5).map { CGPoint(x: $0, y: full.tile(0).midY) }
    check("sweeping along them never lets go", row.allSatisfy { if case .background? = full.part(at: $0) { true } else { false } })
    let end = bar(true, 30, scrolled: 10_000)
    check("scrolling stops at the last one, in view", end.scrolled == end.maxScroll && end.strip!.contains(end.tile(29)) && bar(true, 30, scrolled: -50).scrolled == 0)
    let outside = stride(from: many.frame.minX, to: many.frame.maxX, by: 1).map { CGPoint(x: $0, y: many.tile(0).midY) }
        .filter { !many.strip!.insetBy(dx: -3, dy: -3).contains($0) }
    check("one scrolled out of sight can't be pointed at", outside.allSatisfy { p in
        [many, end, bar(true, 30, scrolled: 120)].allSatisfy { if case .background? = $0.part(at: p) { false } else { true } }
    })
    let box = CGSize(width: 240, height: 135)
    let over = [PickerBar.Part.recording, .background(0), .background(5), .background(7)].map { (full.larger(box, over: $0), $0) }
    check("the larger picture is over its part, inside the bar's ends", over.allSatisfy { $0.0.minX >= full.frame.minX && $0.0.maxX <= full.frame.maxX && $0.0.maxY == full.frame.minY - 10 }
              && over[0].0.minX == full.frame.minX && over[2].0.midX == full.tile(5).midX, "\(over.map(\.0))")
    let narrow = bar(true, 0)
    check("or in the middle of a bar narrower than it is", narrow.larger(box, over: .recording).midX == narrow.frame.midX)
    let shapes = [(CGSize(width: 700, height: 500), "wide"), (CGSize(width: 300, height: 900), "tall"), (CGSize(width: 1800, height: 300), "flat")]
    check("a window is set as the recorder sets it", shapes.allSatisfy { size, _ in
        let place = PickerLarger.place(size, in: PickerLarger.take)
        let recorder = fitTransform(srcW: Int(size.width), srcH: Int(size.height), outputW: OUTPUT_W, outputH: OUTPUT_H, padRatio: recorderPadding)
        return CGRect(origin: .zero, size: size).applying(recorder).insetBy(dx: -0.01, dy: -0.01).contains(place)
            && place.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: .zero, size: size).applying(recorder))
    } && PickerLarger.take == CGSize(width: OUTPUT_W, height: OUTPUT_H))
}

/// The padding in cmd/recorder/Composer.swift, handed over by run.sh.
let recorderPadding = CGFloat(Double(ProcessInfo.processInfo.environment["RECORDER_PADDING"] ?? "") ?? -1)

@MainActor func layers<T: CALayer>(_ type: T.Type) -> [T] {
    func below(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(below) }
    return panels().compactMap { $0.contentView?.subviews.first?.layer }.flatMap(below).compactMap { $0 as? T }
}

@MainActor func barShown() -> PickerBarView? {
    [Fake.main, Fake.side].flatMap { panel(over: $0)?.contentView?.subviews ?? [] }.lazy.compactMap { ($0 as? NSHostingView<PickerBarView>)?.rootView }.first
}

@MainActor func until(_ seconds: Double = 5, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !autoreleasepool(invoking: done), Date() < end { pump(0.01) }
    return autoreleasepool(invoking: done)
}

func scrolled(_ x: Int32, _ y: Int32) -> NSEvent {
    NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!)!
}

/// A folder laid out as the app's: a default, some backgrounds, and a list of recordings.
@MainActor final class Shelf {
    let root: URL
    let recents: RecentRecordings
    let shelf: BarShelf
    static let colours: [NSColor] = [NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1), NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1), NSColor(srgbRed: 0, green: 1, blue: 1, alpha: 1)]

    init(_ name: String, backgrounds: Int, recordings: [URL] = []) {
        root = scratch.appendingPathComponent(name)
        let folder = root.appendingPathComponent("Backgrounds/Colours")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 0..<backgrounds { Self.paint(Self.colours[i % 3], at: folder.appendingPathComponent(String(format: "%02d.png", i))) }
        recents = RecentRecordings(storeURL: root.appendingPathComponent("recents.json"))
        shelf = BarShelf(backgrounds: Backgrounds(root: root), recents: recents)
        for url in recordings.reversed() { recents.record(url) }
    }

    static func paint(_ colour: NSColor, at url: URL) {
        let context = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(colour.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
        try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
    }

    /// The choice as another process would read it.
    var saved: String? { Backgrounds(root: root).current?.id }
}

@MainActor func barCases() {
    barRules()
    let desk = Desk()
    let picker = desk.picker
    calls = []
    let movie = scratch.appendingPathComponent("last.mp4"), older = scratch.appendingPathComponent("older.mp4")
    makeMovie([.init(srgbRed: 1, green: 0, blue: 0, alpha: 1), .init(srgbRed: 0, green: 1, blue: 0, alpha: 1)], at: movie)
    makeMovie([.init(srgbRed: 0, green: 0, blue: 1, alpha: 1)], at: older)
    let fallback = scratch.appendingPathComponent("default.png")
    Shelf.paint(NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), at: fallback)
    Recorder.defaultBackgroundURL = fallback
    let sources = Shelf("few", backgrounds: 3, recordings: [movie, older])
    picker.shelf = sources.shelf
    func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    func colour(at p: CGPoint) -> String {
        guard let pixel = pixel(at: p) else { return "no panel" }
        return pixel.prefix(3).map { $0 > 150 ? "1" : $0 < 100 ? "0" : "-" }.joined()
    }

    // What it holds.
    check("a recording's picture is made as it is saved, before the bar is opened", until { sources.shelf.contents.recording?.small != nil })
    desk.open(at: Fake.onStack)
    check("the screen dims before the bar has looked at anything", seen(at: Fake.onTides) == .dim && seen(at: Fake.onStack) == .clear && barShown() == nil)
    check("then the bar comes", until(1) { barShown() != nil })
    check("its pictures too", until { barShown()?.contents.backgrounds.allSatisfy { $0.small != nil && $0.large != nil } == true })
    var bar = barShown()!.bar
    check("with the last recording, its length and every background, the default first",
          barShown()?.contents.recording?.url == movie && barShown()?.contents.recording?.length == "0:02"
              && barShown()?.contents.recording?.small != nil && barShown()?.contents.backgrounds.map(\.id) == ["default", "Colours/00.png", "Colours/01.png", "Colours/02.png"]
              && barShown()?.contents.selected == "default", "\(String(describing: barShown()?.contents.recording?.length)) \(barShown()?.contents.backgrounds.map(\.id) ?? [])")

    // The last recording, larger and playing.
    let larger = bar.larger(CGSize(width: 240, height: 135), over: .recording)
    check("nothing is over the bar until a part is pointed at", seen(at: centre(larger)) == .dim)
    desk.point(at: centre(bar.recording!))
    check("pointing at the recording shows its first frame larger", colour(at: centre(larger)) == "100" && barShown()?.pointedAt == .recording, colour(at: centre(larger)))
    check("and lights nothing", seen(at: Fake.onStack) == .dim)
    var player: AVPlayer? { autoreleasepool { layers(AVPlayerLayer.self).first?.player } }
    check("then plays it", until { player?.currentItem?.status == .readyToPlay && (player?.rate ?? 0) > 0 && layers(AVPlayerLayer.self).first?.isReadyForDisplay == true })
    let film = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    autoreleasepool { player?.currentItem?.add(film) }
    /// The strongest channel of the frame playing now.
    func playing() -> String? {
        guard let item = player?.currentItem, let frame = film.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) else { return nil }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let at = CVPixelBufferGetBaseAddress(frame)!.advanced(by: 90 * CVPixelBufferGetBytesPerRow(frame) + 160 * 4).assumingMemoryBound(to: UInt8.self)
        return [("blue", at[0]), ("green", at[1]), ("red", at[2])].max { $0.1 < $1.1 }!.0
    }
    check("frame after frame", until { playing() == "green" })
    check("and round again", until { playing() == "red" })
    let sound = AVURLAsset(url: movie).tracks(withMediaType: .audio).count, played = autoreleasepool { player?.currentItem?.asset.tracks(withMediaType: .audio).count }
    check("without the sound the file has", sound == 1 && played == 0, "\(sound) in the file, \(played.map(String.init) ?? "none") played")
    weak var last: AVPlayer?
    autoreleasepool { last = player }
    desk.point(at: Fake.onStack)
    check("moving off stops it", until { last == nil } && layers(AVPlayerLayer.self).isEmpty && seen(at: Fake.onStack) == .clear,
          "player \(last == nil ? "gone" : "held, rate \(last!.rate)"), \(layers(AVPlayerLayer.self).count) layers, \(seen(at: Fake.onStack))")
    desk.point(at: centre(bar.recording!))
    _ = until { player != nil }
    autoreleasepool {
        last = player
        press(.esc)
    }
    desk.ended("esc ends it while one plays")
    check("and stops it", until { last == nil })

    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    desk.click(centre(bar.recording!))
    desk.ended("a click on it stops choosing")
    check("and shows it in Finder", revealed == [movie], "\(revealed.map(\.lastPathComponent))")

    // A background, with the front window on it.
    FakeScreen.colour = .blue
    FakeScreen.captures = 0
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    let onSecond = centre(bar.tile(1)), take = bar.larger(CGSize(width: 240, height: 135), over: .background(1))
    let margin = CGPoint(x: take.minX + 4, y: take.midY)
    desk.point(at: onSecond)
    check("pointing at a background shows it larger", colour(at: margin) == "110", colour(at: margin))
    check("with the front window set on it", until { colour(at: centre(take)) == "001" }, colour(at: centre(take)))
    let shot = PickerLarger.place(Fake.editor.bounds.size, in: take.size).size
    check("photographed at the size it is drawn", FakeScreen.asked[Fake.editor.id] == CGSize(width: shot.width.rounded(), height: shot.height.rounded()), "\(String(describing: FakeScreen.asked[Fake.editor.id]))")
    for i in [0, 1, 2, 3] { desk.point(at: centre(bar.tile(i))) }
    check("one photograph does for them all", FakeScreen.captures == 1 && livePictures.total == 1, "\(FakeScreen.captures)")
    check("each shows its own", colour(at: CGPoint(x: bar.larger(take.size, over: .background(3)).minX + 4, y: take.midY)) == "011")
    FakeScreen.colour = .green
    desk.point(at: Fake.onStack)
    pump(0.05)
    check("it is let go on leaving", livePictures.total == 0 && seen(at: centre(take)) != .picture(.blue, faint: false), "\(livePictures.total) held")
    desk.point(at: onSecond)
    check("and taken again on coming back", until { colour(at: centre(take)) == "010" } && FakeScreen.captures == 2)
    desk.desktop = Fake.without(Fake.editor)
    desk.relook()
    check("another window in front is photographed instead", until { FakeScreen.asked[Fake.tides.id] != nil } && FakeScreen.captures == 3)
    FakeScreen.holding = [Fake.editor.id]
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    desk.point(at: onSecond)
    pump(0.1)
    check("a slow one leaves the background by itself meanwhile", colour(at: centre(take)) == "110", colour(at: centre(take)))
    FakeScreen.deliverHeld()
    check("then comes", until { colour(at: centre(take)) == "010" })
    FakeScreen.refused = true
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    desk.point(at: onSecond)
    let corner = CGPoint(x: take.midX - shot.width / 2 + 12, y: take.midY)
    check("a window that can't be photographed is a card", until { seen(at: corner) == .card(faint: false) }, "\(seen(at: corner))")
    FakeScreen.refused = false

    // Choosing one.
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    check("the default is in use", sources.saved == "default")
    desk.click(onSecond)
    check("a click on a background chooses it, for everything that reads the choice", sources.saved == "Colours/00.png" && barShown()?.contents.selected == "Colours/00.png",
          "\(sources.saved ?? "none")")
    check("and choosing a window goes on", picker.isVisible && desk.picked.isEmpty && desk.cancelled == 0)
    let host = panel(over: Fake.main)?.contentView
    desk.point(at: centre(bar.tile(2)))
    host?.mouseDown(with: mouse(.leftMouseDown))
    desk.pointer = centre(bar.tile(3))
    host?.mouseUp(with: mouse(.leftMouseUp))
    check("a press on one let go on another chooses neither", sources.saved == "Colours/00.png")
    desk.click(centre(bar.tile(0)))
    check("the default can be chosen again", sources.saved == "default")
    desk.click(Fake.onStack)
    check("then a click picks the window", desk.picked == ["main.swift"], "\(desk.picked)")

    // The rest of what choosing does, from the bar.
    desk.open(at: onSecond)
    _ = until { barShown() != nil }
    press(.tab)
    check("tab spreads the windows with the pointer on the bar", seen(at: CGPoint(x: 20, y: 400)) == .ground && barShown()?.bar == bar)
    let right = panel(over: Fake.main)?.contentView
    right?.rightMouseDown(with: mouse(.rightMouseDown))
    right?.rightMouseUp(with: mouse(.rightMouseUp))
    desk.ended("a right click on the bar ends it")
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    let blank = stride(from: bar.frame.minX + 1, to: bar.frame.maxX, by: 5).flatMap { x in
        stride(from: bar.frame.minY + 1, to: bar.frame.maxY, by: 9).map { CGPoint(x: x, y: $0) }
    }.filter { bar.part(at: $0) == nil }
    blank.forEach(desk.click)
    check("no click between its parts picks, chooses or shows anything", blank.count > 100 && picker.isVisible && desk.picked.isEmpty && sources.saved == "default" && revealed.count == 1)
    desk.point(at: Fake.onNotes)
    check("the bar goes whole to the other display", barShown().map { $0.bar.frame.midX == 1940.5 || $0.bar.frame.midX == 1939.5 || $0.bar.frame.midX == 1940 } == true
              && barShown()?.contents.backgrounds.count == 4, "\(String(describing: barShown()?.bar.frame))")

    // A disk that won't answer.
    let slow = Shelf("slow", backgrounds: 3, recordings: [movie])
    _ = until { slow.shelf.contents.recording?.small != nil }
    let answer = DispatchSemaphore(value: 0)
    slow.makeDiskWait { _ = answer.wait(timeout: .now() + 3) }
    picker.shelf = slow.shelf
    let began = Date()
    desk.open(at: Fake.onStack)
    check("a disk that won't answer holds up neither the dim", Date().timeIntervalSince(began) < 1 && seen(at: Fake.onTides) == .dim)
    desk.click(Fake.onStack)
    check("nor the first click", desk.picked == ["main.swift"])
    desk.open(at: Fake.onStack)
    pump(0.3)
    let without = barShown()?.bar
    check("the bar comes without the recording", without != nil && without?.recording == nil && without?.strip != nil)
    desk.point(at: centre(without!.button))
    answer.signal()
    answer.signal()
    pump(0.2)
    check("a late answer doesn't move the bar under the pointer", !slow.shelf.isLooking && slow.shelf.contents.recording != nil && barShown()?.bar == without,
          "looking \(slow.shelf.isLooking), found \(slow.shelf.contents.recording != nil), \(String(describing: barShown()?.bar.frame))")
    desk.point(at: Fake.onStack)
    check("it joins once the pointer is off it", barShown()?.bar.recording != nil && barShown()?.contents.recording?.small != nil)

    // Dragging it out, and following it.
    picker.shelf = sources.shelf
    dragCases(desk, sources, movie)

    // Recordings that go.
    try! FileManager.default.removeItem(at: movie)
    desk.open(at: Fake.onStack)
    check("a deleted recording gives way to the one before it", until { barShown()?.contents.recording?.url == older })
    check("with its own picture and length", until { barShown()?.contents.recording?.length == "0:01" })
    desk.point(at: centre(bar.recording!))
    check("and plays that", colour(at: centre(larger)) == "001", colour(at: centre(larger)))
    try! FileManager.default.removeItem(at: older)
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    check("with none left there is no place for one", barShown()?.bar.recording == nil && barShown()?.bar.strip != nil)
    let broken = scratch.appendingPathComponent("broken.mp4")
    try! Data("not a movie".utf8).write(to: broken)
    let odd = Shelf("odd", backgrounds: 0, recordings: [broken])
    picker.shelf = odd.shelf
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    check("a file that won't open keeps its place, and one background is no choice", barShown()?.bar.recording != nil && barShown()?.bar.strip == nil)
    desk.point(at: centre(barShown()!.bar.recording!))
    pump(0.2)
    desk.click(centre(barShown()!.bar.recording!))
    check("and is still shown in Finder", revealed.last == broken)

    // More backgrounds than fit.
    let many = Shelf("many", backgrounds: 29)
    try! Data(#"{"selected": "Colours/20.png"}"#.utf8).write(to: many.root.appendingPathComponent("background.json"))
    picker.shelf = many.shelf
    desk.open(at: Fake.onStack)
    _ = until { barShown() != nil }
    bar = barShown()!.bar
    check("the one in use is in view as it opens", bar.strip!.contains(bar.tile(21)) && bar.scrolled > 0 && barShown()?.contents.selectedIndex == 21, "\(bar.scrolled)")
    func scroll(_ x: Int32, _ y: Int32) -> CGFloat {
        clicked(at: desk.pointer)?.scrollWheel(with: scrolled(x, y))
        return barShown()!.bar.scrolled
    }
    check("scrolling elsewhere leaves it", scroll(-60, 0) == bar.scrolled)
    desk.point(at: centre(bar.strip!))
    check("a swipe scrolls it sideways, and so does a wheel", scroll(-60, 3) == bar.scrolled + 60 && scroll(0, 40) == bar.scrolled + 20, "\(bar.scrolled) \(barShown()!.bar.scrolled)")
    check("as far as its ends", scroll(9000, 0) == 0 && scroll(-9000, 0) == bar.maxScroll)
    bar = barShown()!.bar
    desk.click(centre(bar.tile(29)))
    check("a click chooses what is under the pointer now", many.saved == "Colours/28.png", many.saved ?? "none")
    desk.open(at: Fake.onStack)
    picker.close(cancelled: true)

    check("it never made the app active or hid it", calls.isEmpty, "\(calls)")
    pump(0.1)
    check("nothing is held at the end", livePictures.total == 0 && layers(AVPlayerLayer.self).isEmpty, "\(livePictures.total) still held")
    check("nothing was shown", NSApp.windows.allSatisfy { !$0.isVisible })
    try? FileManager.default.removeItem(at: scratch)
}
