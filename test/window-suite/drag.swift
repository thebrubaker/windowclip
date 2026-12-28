import AppKit

// The last recording carried out of the bar. The call that starts a drag is replaced, so
// none ever starts: a drag with no button down would drop its file on whatever the real
// pointer is over. The test answers for AppKit from there, and reads what a window
// receiving the drop would read.

enum FakeDrag {
    nonisolated(unsafe) static var begun: [(items: [NSDraggingItem], view: NSView, source: NSDraggingSource)] = []
    /// AppKit says when a drag begins. False is a drag it never began.
    nonisolated(unsafe) static var begins = true
    nonisolated(unsafe) static var gone: [NSWindow] = []
    nonisolated(unsafe) static let session = class_createInstance(NSDraggingSession.self, 0) as! NSDraggingSession
    nonisolated(unsafe) static var slidesBack = true

    static func install() {
        let begin: @convention(block) (NSView, NSArray, NSEvent, AnyObject) -> NSDraggingSession = { view, items, _, source in
            let source = source as! NSDraggingSource
            begun.append((items as! [NSDraggingItem], view, source))
            if begins { source.draggingSession?(session, willBeginAt: .zero) }
            return session
        }
        replace(NSView.self, NSSelectorFromString("beginDraggingSessionWithItems:event:source:"), begin)
        let slide: @convention(block) (NSDraggingSession, Bool) -> Void = { slidesBack = $1 }
        replace(NSDraggingSession.self, #selector(setter: NSDraggingSession.animatesToStartingPositionsOnCancelOrFail), slide)
        let out = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.orderOut(_:)))!
        typealias Out = @convention(c) (NSWindow, Selector, Any?) -> Void
        let original = unsafeBitCast(method_getImplementation(out), to: Out.self)
        let ordered: @convention(block) (NSWindow, Any?) -> Void = { window, sender in
            gone.append(window)
            original(window, #selector(NSWindow.orderOut(_:)), sender)
        }
        method_setImplementation(out, imp_implementationWithBlock(ordered))
    }
}

extension Shelf {
    func makeDiskWait(_ wait: @escaping @Sendable () -> Void) { recents.find = { wait(); return RecentRecordings.find($0) } }
}

@MainActor func dragCases(_ desk: Desk, _ sources: Shelf, _ movie: URL) {
    FakeDrag.install()
    let picker = desk.picker
    func centre(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    func open() -> (bar: PickerBar, panels: [PickerPanel]) {
        desk.open(at: Fake.onStack)
        FakeDrag.begun = []
        FakeDrag.gone = []
        _ = until { barShown()?.contents.recording?.small != nil }
        return (barShown()!.bar, [Fake.main, Fake.side].compactMap { panel(over: $0) })
    }
    var hit: NSView?
    func down(_ p: CGPoint) {
        desk.point(at: p)
        hit = clicked(at: p)
        hit?.mouseDown(with: mouse(.leftMouseDown))
    }
    func move(_ p: CGPoint) {
        desk.pointer = p
        hit?.mouseDragged(with: mouse(.leftMouseDragged))
    }
    func up() { hit?.mouseUp(with: mouse(.leftMouseUp)) }
    func isGone(_ panel: NSPanel) -> Bool { FakeDrag.gone.contains(panel) }
    /// The file as a window reads it from the drop, the new way and the old.
    func carried() -> [String] {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects([FakeDrag.begun[0].items[0].item as! NSPasteboardWriting])
        let url = board.string(forType: .fileURL).flatMap(URL.init(string:))
        return [url?.path ?? "no url"] + (board.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] ?? ["no name"])
    }
    let before = try! FileManager.default.attributesOfItem(atPath: movie.path)

    // A click with an unsteady hand is still a click.
    var (bar, screens) = open()
    revealed = []
    var grip = centre(bar.recording!)
    down(grip)
    move(CGPoint(x: grip.x + 2, y: grip.y - 2))
    check("a press that wavers is not a drag", FakeDrag.begun.isEmpty && picker.isVisible)
    up()
    check("it is a click", revealed.map(\.path) == [movie.path] && !picker.isVisible, "\(revealed.map(\.lastPathComponent))")

    // Out of the bar.
    (bar, screens) = open()
    grip = centre(bar.recording!)
    down(grip)
    move(CGPoint(x: grip.x + 3, y: grip.y - 3))
    check("a few points further it is", FakeDrag.begun.count == 1 && FakeDrag.begun.first?.items.count == 1)
    desk.ended("choosing stops as the drag begins")
    let from = screens[0]
    check("the other display's panel goes", isGone(screens[1]))
    check("the one it began in stays for AppKit, clear and in nobody's way", !isGone(from) && from.alphaValue == 0 && from.ignoresMouseEvents)
    var source: NSDraggingSource! = FakeDrag.begun[0].source
    let everywhere = [NSDraggingContext.outsideApplication, .withinApplication].map { source.draggingSession(FakeDrag.session, sourceOperationMaskFor: $0) }
    check("only a copy is offered, whatever keys are held", everywhere == [.copy, .copy] && source.ignoreModifierKeys?(for: FakeDrag.session) == true, "\(everywhere.map(\.rawValue))")
    check("what is carried is the file itself", carried() == [movie.path, movie.path], "\(carried())")
    let frame = FakeDrag.begun[0].items[0].draggingFrame.insetBy(dx: RecordingDrag.shadowMargin, dy: RecordingDrag.shadowMargin)
    let place = bar.recording!
    check("its picture starts where the bar had it", frame == CGRect(x: place.minX, y: 900 - place.maxY, width: 99, height: 62), "\(frame)")
    check("and doesn't slide back to a bar that has gone", !FakeDrag.slidesBack)
    move(CGPoint(x: grip.x + 50, y: grip.y - 50))
    up()
    check("the rest of the press does nothing more", FakeDrag.begun.count == 1 && revealed.count == 1 && desk.picked.isEmpty && desk.cancelled == 1)
    weak var carrier = source as AnyObject
    FakeDrag.begun = []
    source = nil
    check("it is held until the drag ends", carrier != nil)
    autoreleasepool { (carrier as! NSDraggingSource).draggingSession?(FakeDrag.session, endedAt: .zero, operation: .copy) }
    check("then nothing is left on screen", screens.allSatisfy(isGone))

    // Given up.
    (bar, screens) = open()
    down(grip)
    move(CGPoint(x: grip.x, y: grip.y - 30))
    desk.ended("choosing stops for a drag that is given up")
    autoreleasepool { FakeDrag.begun[0].source.draggingSession?(FakeDrag.session, endedAt: .zero, operation: []) }
    check("and nothing is left on screen", screens.allSatisfy(isGone))
    check("nor of either drag", { FakeDrag.begun = []; return until { carrier == nil } }())

    // Choosing again while something is still being carried.
    (bar, screens) = open()
    down(grip)
    move(CGPoint(x: grip.x, y: grip.y - 30))
    let carrying = FakeDrag.begun[0].source, first = screens
    (bar, screens) = open()
    check("choosing can start again before the drag ends", picker.isVisible && screens.allSatisfy { !first.contains($0) && $0.alphaValue == 1 && !$0.ignoresMouseEvents })
    carrying.draggingSession?(FakeDrag.session, endedAt: .zero, operation: .copy)
    check("and the end of it doesn't stop that", picker.isVisible && isGone(first[0]) && !screens.contains(where: isGone))

    // A drag AppKit never began.
    FakeDrag.begins = false
    down(grip)
    move(CGPoint(x: grip.x, y: grip.y - 30))
    move(CGPoint(x: grip.x, y: grip.y - 60))
    check("a drag that never begins leaves choosing as it was", FakeDrag.begun.count == 1 && picker.isVisible && screens.allSatisfy { $0.alphaValue == 1 && !$0.ignoresMouseEvents })
    desk.pointer = Fake.onTides
    up()
    check("and letting go over a window doesn't record it", desk.picked.isEmpty && picker.isVisible, "\(desk.picked)")
    press(.esc)
    desk.ended("esc ends it still")
    check("and every panel goes", screens.allSatisfy(isGone))
    FakeDrag.begins = true

    // Let go after choosing has stopped.
    (bar, screens) = open()
    down(Fake.onTides)
    press(.esc)
    up()
    desk.ended("a button let go after esc records nothing")

    // Only the recording can be dragged.
    (bar, screens) = open()
    for start in [centre(bar.tile(1)), centre(bar.button), Fake.onTides] {
        down(start)
        move(CGPoint(x: start.x, y: start.y - 20))
        desk.pointer = Fake.onDesktop
        up()
    }
    check("nothing else in the picker can be dragged", FakeDrag.begun.isEmpty, "\(FakeDrag.begun.count)")

    let after = try! FileManager.default.attributesOfItem(atPath: movie.path)
    check("the recording is where it was, untouched", before[.systemFileNumber] as? Int == after[.systemFileNumber] as? Int
              && before[.size] as? Int == after[.size] as? Int && before[.modificationDate] as? Date == after[.modificationDate] as? Date)

    // Renamed while the app runs.
    let renamed = movie.deletingLastPathComponent().appendingPathComponent("moved/a better name.mp4")
    try! FileManager.default.createDirectory(at: renamed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! FileManager.default.moveItem(at: movie, to: renamed)
    (bar, screens) = open()
    check("one that was renamed and moved is still the last", barShown()?.contents.recording?.url.path == renamed.path && barShown()?.contents.recording?.length == "0:02",
          "\(barShown()?.contents.recording?.url.lastPathComponent ?? "none")")
    down(grip)
    move(CGPoint(x: grip.x, y: grip.y - 30))
    check("and is what a drag carries", carried() == [renamed.path, renamed.path], "\(carried())")
    FakeDrag.begun[0].source.draggingSession?(FakeDrag.session, endedAt: .zero, operation: .copy)
    FakeDrag.begun = []
    let trash = movie.deletingLastPathComponent().appendingPathComponent(".Trash")
    try! FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    try! FileManager.default.moveItem(at: renamed, to: trash.appendingPathComponent("a better name.mp4"))
    desk.open(at: Fake.onStack)
    check("one in the Trash gives way to the one before it", until { barShown()?.contents.recording?.url.lastPathComponent == "older.mp4" })
    try! FileManager.default.moveItem(at: trash.appendingPathComponent("a better name.mp4"), to: movie)
    desk.open(at: Fake.onStack)
    check("and is the last again when it is put back", until { barShown()?.contents.recording?.url.path == movie.path })
}
