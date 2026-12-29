// PickerController: choosing what to record by pointing at it. Every display is
// dimmed except what a click would record. Tab spreads every window out, so one behind
// others can be pointed at too.
//
// The app never becomes active: the panels take the keys and the clicks, and the
// app the user was in keeps its place and gets the keyboard back when they go.

import AppKit
import SwiftUI

final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Takes every click on one display, so none reaches the app beneath.
final class PickerOverlayView: NSView {
    var onPress: () -> Void = {}
    var onClick: () -> Void = {}
    var onCancel: () -> Void = {}
    var onDrag: (NSEvent) -> Void = { _ in }
    var onScroll: (NSEvent) -> Void = { _ in }
    private var pressed = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        onPress()
    }

    override func mouseDragged(with event: NSEvent) {
        if pressed { onDrag(event) }
    }

    /// On release, so the app beneath never sees half a click.
    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        onClick()
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) { onCancel() }
    override func scrollWheel(with event: NSEvent) { onScroll(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

@MainActor
final class PickerController {
    /// Called with the chosen window or display. The picker closes itself first.
    var onPick: (CaptureTarget) -> Void = { _ in }
    /// Called when the user dismissed without choosing.
    var onCancel: () -> Void = {}

    var look: () -> Desktop = Desktop.current
    var pointer: () -> CGPoint = {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
    }
    /// Seconds with the pointer and keys untouched before it gives the screen back.
    var idleLimit: TimeInterval = 60
    /// Seconds the main thread may stop for while the panels are up.
    var stallLimit = 10
    /// What the bar holds.
    var shelf = BarShelf.shared
    /// Seconds the bar waits to learn whether the last recording is still there. The dim never waits.
    var shelfLimit: TimeInterval = 0.15
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private struct Overlay {
        /// Takes the keys and the clicks, and shows nothing.
        let panel: PickerPanel
        /// Under it, shows everything.
        let sheet: PickerSheet
        let screen: Desktop.Screen
    }

    /// What the last pick left on screen, for the pill to take over.
    private(set) var exit: PickerExit?

    private var overlays: [Overlay] = []
    private var pointing = Pointing(desktop: Desktop(windows: [], screens: []), pointer: .zero)
    private var pressedOn: PickerBar.Part?
    private var pressedOnIcon = false
    /// Where a press that could still become a drag began.
    private var pressedAt: CGPoint?
    /// The last recording being dragged out, and the panel that began in.
    private var dragged: (drag: RecordingDrag, panel: NSPanel)?
    private var opened = Desktop(windows: [], screens: [])
    private var shown: PickerScene?
    private var bar: NSHostingView<PickerBarView>?
    private var contents = BarContents()
    private let larger = PickerLarger()

    private var timer: Timer?
    private var stall: StallGuard?
    private var keyMonitor: Any?
    private var sleepObservers: [NSObjectProtocol] = []
    private var lastLook: TimeInterval = 0
    private var lastTouch: TimeInterval = 0
    private var openedAt: TimeInterval = 0

    /// Pictures of the spread windows, taken as it opened and let go as it closes.
    private var photos: [CGWindowID: CGImage] = [:]
    private var photoTask: Task<Void, Never>?
    /// The front window, photographed each time the pointer comes to the backgrounds.
    private var front: PickerLarger.Shot?
    private var frontIsReady = false
    private var frontTask: Task<Void, Never>?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var isVisible: Bool { !overlays.isEmpty }

    private var overlayUnderPointer: Overlay? {
        overlays.first { $0.screen.frame.contains(pointing.pointer) } ?? overlays.first
    }

    var windowID: CGWindowID? {
        guard let panel = overlayUnderPointer?.panel, panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    /// `x,y,w,h` in top-left screen coordinates, for `screencapture -R`.
    var captureRegion: String? {
        guard let f = overlayUnderPointer?.screen.frame else { return nil }
        return "\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))"
    }

    // MARK: - Opening and closing

    /// `icon` is the menu bar icon, when a click on it opened this.
    func show(icon: CGRect? = nil) {
        guard !isVisible else { return }
        exit?.end()
        exit = nil
        opened = look()
        guard !opened.screens.isEmpty else { return onCancel() }
        pointing = Pointing(desktop: opened, pointer: pointer(), icon: icon, holdings: nil)
        lastLook = now
        lastTouch = now
        openedAt = now
        shelf.refresh()
        overlays = opened.screens.map(makeOverlay)
        draw(animated: false)
        for overlay in overlays {
            overlay.sheet.orderFrontRegardless()
            overlay.panel.orderFrontRegardless()
        }
        takeKeys()
        installKeyMonitor()
        watchForSleep()

        stall = StallGuard(limit: stallLimit)
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close(cancelled: Bool) {
        timer?.invalidate()
        timer = nil
        stall = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        sleepObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        sleepObservers = []
        dropPhotos()
        dropFront()
        larger.show(nil, animated: false)
        let isCut = cancelled || reducesMotion()
        if !cancelled { exit = makeExit(isCut: isCut) }
        for overlay in overlays {
            if isCut {
                overlay.sheet.highlight.show(PickerScene(), animated: false)
                overlay.sheet.orderOut(nil)
            }
            if dragged?.drag.hasBegun == true, dragged?.panel === overlay.panel { continue }
            overlay.panel.orderOut(nil)
        }
        overlays = []
        shown = nil
        bar = nil
        contents = BarContents()
        if cancelled { onCancel() }
    }

    private func makeExit(isCut: Bool) -> PickerExit? {
        guard let here = overlays.first(where: { bar != nil && bar?.superview === $0.sheet.shelf }) ?? overlayUnderPointer else { return nil }
        guard !isCut else { return PickerExit(display: here.screen.display.id) }
        let margin = PickerBarView.shadowMargin
        return PickerExit(display: here.screen.display.id, sheets: overlays.map(\.sheet),
                          bar: bar.map { .init(sheet: here.sheet, place: $0.frame.insetBy(dx: margin, dy: margin)) })
    }

    private func end(_ why: String) {
        note("pointing ended: \(why)")
        close(cancelled: true)
    }

    private func makeOverlay(for screen: Desktop.Screen) -> Overlay {
        let main = opened.screens.first { $0.frame.origin == .zero } ?? screen
        let frame = CGRect(x: screen.frame.minX, y: main.frame.maxY - screen.frame.maxY,
                           width: screen.frame.width, height: screen.frame.height)
        func cover<Panel: NSPanel>(_: Panel.Type) -> Panel {
            let panel = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.animationBehavior = .none
            panel.isReleasedWhenClosed = false
            return panel
        }
        let panel = cover(PickerPanel.self), sheet = cover(PickerSheet.self)
        sheet.show(on: screen)
        // Said outright, because a clear panel otherwise lets clicks fall through it.
        panel.ignoresMouseEvents = false
        sheet.ignoresMouseEvents = true

        let view = PickerOverlayView(frame: CGRect(origin: .zero, size: frame.size))
        view.onPress = { [weak self] in self?.press() }
        view.onClick = { [weak self] in self?.release() }
        view.onCancel = { [weak self] in self?.end("right click") }
        view.onDrag = { [weak self, weak view] in if let view { self?.drag($0, from: view) } }
        view.onScroll = { [weak self] in self?.scroll($0) }
        panel.contentView = view
        panel.setFrame(frame, display: false)
        sheet.setFrame(frame, display: false)
        return Overlay(panel: panel, sheet: sheet, screen: screen)
    }

    /// Only one panel can hold the keyboard, and something else may take it meanwhile.
    private func takeKeys() {
        guard !overlays.contains(where: \.panel.isKeyWindow) else { return }
        overlayUnderPointer?.panel.makeKey()
    }

    private func watchForSleep() {
        let center = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            (NSWorkspace.screensDidSleepNotification, "the display slept"),
            (NSWorkspace.sessionDidResignActiveNotification, "another user's session"),
        ].map { name, why in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.end(why) }
            }
        }
    }

    // MARK: - Following

    private func tick() {
        stall?.beat()
        let p = pointer()
        if p != pointing.pointer { lastTouch = now }
        if now - lastTouch > idleLimit { return end("left alone") }
        if now - lastLook > 0.25 {
            lastLook = now
            pointing.see(look())
            guard pointing.desktop.hasSameScreens(as: opened) else { return end("the displays changed") }
            takeKeys()
        }
        pointing.move(to: p)
        draw()
    }

    private func draw(animated: Bool = true) {
        stock()
        let scene = pointing.scene(photos: photos)
        if scene != shown {
            shown = scene
            for overlay in overlays { overlay.sheet.highlight.show(scene, animated: animated) }
        }
        drawBar()
        drawLarger(animated: animated)
    }

    /// Takes what the shelf has. The bar never changes shape under the pointer.
    private func stock() {
        let now = shelf.contents
        if pointing.holdings == nil {
            guard !shelf.isLooking || self.now - openedAt > shelfLimit else { return }
        } else if pointing.holdings != now.holdings, pointing.isOnBar {
            return
        }
        guard now != contents || pointing.holdings == nil else { return }
        contents = now
        pointing.hold(now.holdings, showing: now.selectedIndex)
    }

    private func drawBar() {
        guard let layout = pointing.bar, let overlay = overlayUnderPointer else { return }
        let view = overlay.sheet.shelf
        let content = PickerBarView(bar: layout, contents: contents, pointedAt: pointing.part)
        if bar?.superview === view, bar?.rootView == content { return }
        let host = bar ?? NSHostingView(rootView: content)
        host.rootView = content
        bar = host
        if host.superview !== view { view.addSubview(host) }
        let f = layout.frame, screen = overlay.screen.frame
        host.frame = CGRect(x: f.minX - screen.minX, y: screen.maxY - f.maxY, width: f.width, height: f.height)
            .insetBy(dx: -PickerBarView.shadowMargin, dy: -PickerBarView.shadowMargin)
    }

    private func drawLarger(animated: Bool) {
        if case .background? = pointing.part { photographFront() } else { dropFront() }
        guard let (subject, place) = pointing.larger(contents, front: frontIsReady ? front : nil), let overlay = overlayUnderPointer else {
            return larger.show(nil, animated: animated)
        }
        let screen = overlay.screen.frame
        larger.show(subject, at: CGRect(x: place.minX - screen.minX, y: screen.maxY - place.maxY, width: place.width, height: place.height),
                    on: overlay.sheet.highlight.root, scale: overlay.screen.scale, animated: animated)
    }

    /// Taken as the pointer comes to the backgrounds, and again if another window is in
    /// front by then. One that can't be taken is left to its card.
    private func photographFront() {
        let window = pointing.front
        guard window?.id != front?.window.id || window?.bounds.size != front?.window.bounds.size else { return }
        dropFront()
        guard let window else { return }
        front = .init(window: window)
        let size = PickerLarger.place(window.bounds.size, in: PickerLarger.size(of: .take(background: nil, window: nil))).size
        let scale = overlayUnderPointer?.screen.scale ?? 2
        frontTask = Task { [weak self] in
            var picture: CGImage?
            await WindowCamera.photograph([(window.id, CGSize(width: size.width * scale, height: size.height * scale))]) { picture = $1 }
            guard let self, !Task.isCancelled else { return }
            front?.picture = picture
            frontIsReady = true
            draw()
        }
    }

    private func dropFront() {
        frontTask?.cancel()
        frontTask = nil
        front = nil
        frontIsReady = false
    }

    private func scroll(_ event: NSEvent) {
        lastTouch = now
        let (x, y) = (event.scrollingDeltaX, event.scrollingDeltaY)
        let distance = abs(x) > abs(y) ? x : y
        pointing.scroll(by: -distance * (event.hasPreciseScrollingDeltas ? 1 : 25))
        draw()
    }

    // MARK: - Spreading the windows out

    private func toggleSpread() {
        pointing.toggleSpread()
        dropPhotos()
        if let spread = pointing.spread { photograph(spread) }
        draw()
    }

    private func photograph(_ spread: Spread) {
        let sizes = spread.seats.map { seat -> (id: CGWindowID, pixels: CGSize) in
            let scale = pointing.desktop.screen(of: seat.window)?.scale ?? 2
            return (seat.window.id, CGSize(width: seat.frame.width * scale, height: seat.frame.height * scale))
        }
        photoTask = Task { [weak self] in
            await WindowCamera.photograph(sizes) { id, image in
                self?.photos[id] = image
                self?.draw()
            }
        }
    }

    private func dropPhotos() {
        photoTask?.cancel()
        photoTask = nil
        photos = [:]
    }

    // MARK: - Choosing

    private func press() {
        lastTouch = now
        pointing.press(at: pointer())
        pressedOn = pointing.part
        pressedOnIcon = pointing.isOnIcon
        pressedAt = pointing.pointer
        draw()
    }

    /// The picker goes as the drag begins, and leaves the drag to end by itself.
    private func drag(_ event: NSEvent, from view: PickerOverlayView) {
        let p = pointer()
        guard pressedOn == .recording, let pressedAt, hypot(p.x - pressedAt.x, p.y - pressedAt.y) >= RecordingDrag.threshold,
              let recording = contents.recording, let place = pointing.bar?.recording,
              let overlay = overlays.first(where: { $0.panel.contentView === view }) else { return }
        self.pressedAt = nil
        dragged?.drag.end()
        let panel = overlay.panel
        // The panel can't go until the drag is over, so it turns clear and lets everything
        // through instead. What nothing takes doesn't slide back: the bar has gone.
        let drag = RecordingDrag(onBegin: { [weak self] in
            panel.alphaValue = 0
            panel.ignoresMouseEvents = true
            self?.end("dragging the last recording out")
        }, onEnd: { [weak self] _ in
            if panel.ignoresMouseEvents { panel.orderOut(nil) }
            self?.dragged = nil
        })
        dragged = (drag, panel)
        let screen = overlay.screen.frame
        drag.begin(recording.url, picture: recording.small,
                   at: CGRect(x: place.minX - screen.minX, y: screen.maxY - place.maxY, width: place.width, height: place.height), in: view, with: event)
    }

    private func release() {
        guard isVisible else { return }
        pointing.move(to: pointer())
        guard pointing.part == pressedOn, pointing.isOnIcon == pressedOnIcon else { return draw() }
        if pressedOnIcon { return end("the icon again") }
        switch pointing.part {
        case .recording?: showRecording()
        case let .background(i)?:
            shelf.choose(contents.backgrounds[i].id)
            draw()
        case .screen?, nil: pick()
        }
    }

    /// Finder comes forward, so choosing is over.
    private func showRecording() {
        guard let url = contents.recording?.url else { return }
        end("showing the last recording")
        shelf.reveal(url)
    }

    /// Records what was lit, or nothing: if it has gone since, what is there now lights up instead.
    private func pick() {
        let seen = pointing.lit?.recorderArgument
        pointing.see(look())
        guard let target = pointing.lit, target.recorderArgument == seen else { return draw() }
        close(cancelled: false)
        onPick(target)
    }

    private func go(_ arrow: Pointing.Arrow) {
        pointing.go(arrow)
        draw()
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated { self.handle(event) }
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        lastTouch = now
        switch event.keyCode {
        case 53: end("esc")
        case 36, 76: pick()                                                   // return, enter
        case 48: toggleSpread()                                               // tab
        case 123: go(.left)
        case 124: go(.right)
        case 125: go(.down)
        case 126: go(.up)
        default: break
        }
    }
}

/// The panels hold every display. If the main thread stops for good under them nothing
/// on this Mac can be clicked, so the app quits and they go with it. No take is live
/// while choosing. It counts its own missed checks, not time, so a Mac that was asleep
/// or starved doesn't trip it.
final class StallGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var missed = 0
    private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))

    init(limit: Int) {
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, self.miss() > limit else { return }
            DispatchQueue.global().async { note("the app stopped responding while choosing a window; quitting so the screen isn't held") }
            Thread.sleep(forTimeInterval: 0.3)
            _exit(3)
        }
        timer.resume()
    }

    deinit { timer.cancel() }

    func beat() { lock.withLock { missed = 0 } }
    private func miss() -> Int { lock.withLock { missed += 1; return missed } }
}
