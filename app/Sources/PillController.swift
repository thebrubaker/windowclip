// PillController — owns the floating pill panel: a borderless, non-activating
// NSPanel pinned bottom-center that must (a) float above everything, (b) survive
// space switches, and (c) never take key focus away from the app being recorded.

import AppKit
import SwiftUI

/// Borderless panel that never becomes key. Focus staying with the recorded app
/// is a hard requirement — the pill is chrome, not an app you interact with by
/// tabbing to it. Clicks still land (Stop button) because AppKit routes mouse
/// events to non-key windows of a non-activating panel.
final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The pill is up for a take that is warming, counting down or recording.
    fileprivate(set) var showsLiveTake = false

    /// `NSApp.hide` gives focus back but takes every window with it. A live take's
    /// pill stays; anything else hides as it always has.
    static func hideAppKeepingLiveTake(leavingItHidden: Bool = true) {
        let pills = NSApp.windows.compactMap { $0 as? PillPanel }
        guard let pill = pills.first(where: \.showsLiveTake) else {
            guard !leavingItHidden else { return NSApp.hide(nil) }
            // Or it would come back with the app.
            for pill in pills { pill.orderOut(nil) }
            NSApp.hide(nil)
            return NSApp.unhideWithoutActivation()
        }
        pill.canHide = false
        NSApp.hide(nil)
        // Not left hidden: the pill's later states must behave as if setup never opened.
        NSApp.unhideWithoutActivation()
        pill.canHide = true
    }
}

/// The pill window is inflated by `Theme.pillShadowMargin` on every side so the
/// SwiftUI drop shadow has room to draw. That margin must not eat clicks meant
/// for whatever is behind the pill, so hits outside the capsule fall through.
final class PillContainerView: NSView {
    var interactiveInset: CGFloat = Theme.pillShadowMargin
    /// Takes every press itself while this is set. SwiftUI has no way to begin a drag that
    /// says when it ends.
    var onPress: ((NSEvent) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let inner = bounds.insetBy(dx: interactiveInset, dy: interactiveInset)
        guard inner.contains(convert(point, from: superview)) else { return nil }
        return onPress == nil ? super.hitTest(point) : self
    }

    /// The panel is never key, so every click on it is a first one.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onPress != nil }

    override func mouseDown(with event: NSEvent) { onPress?(event) ?? super.mouseDown(with: event) }
    override func mouseDragged(with event: NSEvent) { onPress?(event) ?? super.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { onPress?(event) ?? super.mouseUp(with: event) }
}

@MainActor
final class PillController {
    private var panel: PillPanel?
    private var hosting: NSHostingView<PillView>?

    private let showMidline: Bool
    private let freezeAnimation: Bool
    private let forceHover: Bool
    var onStop: () -> Void = {}
    var onReveal: (URL) -> Void = { _ in }
    var onHoverChanged: (Bool) -> Void = { _ in }
    /// A press on the saved pill has ended, and whether something took what it carried.
    var onLetGo: (_ wasTaken: Bool) -> Void = { _ in }

    /// Set before `show` — decides whether the pill wears its agent treatment.
    var source: SessionSource = .human
    var showsEscapeHint = true
    /// Quick takes only. Its levels redraw the meter alone; the panel's size
    /// and position never change for them.
    var mic: PillMic?
    /// After a quick take's first Esc: the pill asks for the second.
    var escapeArmed = false {
        didSet {
            guard escapeArmed != oldValue, let panel else { return }
            hosting?.rootView = rootView()
            layout(panel)
        }
    }

    /// The bar turning into this pill.
    private var arrival: PickerExit?
    /// The bar's display, for a take picked there.
    private var barDisplay: CGDirectDisplayID?
    /// Where the pill would be if it hadn't gone there. Every other take still finds it here.
    private var usualFrame: NSRect?
    /// A display without its menu bar and Dock: one by its id, and whichever the pill is on.
    var room: (CGDirectDisplayID) -> NSRect? = { id in NSScreen.screens.first { $0.displayID == id }?.visibleFrame }
    var usualRoom: (NSWindow) -> NSRect? = { ($0.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame }

    /// Invalidates in-flight fades. Without it, a fade that gets cancelled
    /// mid-flight still runs its completion handler and hides the pill.
    private var fadeToken = 0
    private var isFading = false

    /// A press on the saved pill, until it is let go or what it carries is dropped.
    private struct Press {
        let start: NSPoint
        /// The second half of a double click, which may have begun on Stop.
        let isSecond: Bool
        var hasMoved = false
    }
    private var press: Press?
    /// Until AppKit says it is over, whatever the pill shows by then.
    private var drag: RecordingDrag?
    private var isCarried = false
    /// Out of the way, and only there for the drag that began in it.
    private var isClear = false
    /// The session has let the pill go, and a press caught it.
    private var isCaught = false
    private var isPointedAt = false
    private var pictured: (file: URL, image: CGImage?)?
    private var revealPlaces: [CGRect] = []
    /// AppKit's own coordinates.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

    private(set) var state: PillState = .countdown(remaining: 3, appName: "")

    init(showMidline: Bool = false, freezeAnimation: Bool = false, forceHover: Bool = false) {
        self.showMidline = showMidline
        self.freezeAnimation = freezeAnimation
        self.forceHover = forceHover
    }

    /// CGWindowID of the live pill panel — printed in debug mode so a screenshot
    /// can target the real rendered window (`screencapture -l <id>`).
    var windowID: CGWindowID? {
        guard let panel, panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    /// `x,y,w,h` in top-left screen coordinates — feeds `screencapture -R`, which
    /// (unlike `-l`) captures the pill over the real desktop instead of over
    /// transparency. Needed to judge the pill in the context it actually lives in.
    var captureRegion: String? {
        guard let panel, let primary = NSScreen.screens.first else { return nil }
        let f = panel.frame
        let top = primary.frame.maxY - f.maxY
        return "\(Int(f.minX)),\(Int(top)),\(Int(f.width)),\(Int(f.height))"
    }

    /// `exit` is what choosing left on screen, when a pick there began this take.
    func show(_ newState: PillState, from exit: PickerExit? = nil) {
        finishArriving()
        dropPress()
        pictured = nil
        // A fade still running from the last session must not hide this one.
        fadeToken += 1
        isFading = false
        let panel = panel ?? makePanel()
        if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
        isClear = false
        take(newState, on: panel)
        choosePlace(for: panel, on: exit?.display)
        layout(panel)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        if let exit { arrive(from: exit) }
    }

    func update(_ newState: PillState) {
        guard let panel else { return show(newState) }
        finishArriving()
        take(newState, on: panel)
        layout(panel)
        isPointedAt = savedFile != nil && isUnderPointer
        if isPointedAt { hosting?.rootView = rootView() }
    }

    private func take(_ newState: PillState, on panel: PillPanel) {
        state = newState
        isCarried = false
        panel.showsLiveTake = newState.isLiveTake
        (panel.contentView as? PillContainerView)?.onPress = savedFile == nil ? nil : { [weak self] in self?.pressed($0) }
        hosting?.rootView = rootView()
    }

    func hide() {
        finishArriving()
        dropPress()
        panel?.showsLiveTake = false
        guard drag == nil else {
            isClear = true
            panel?.ignoresMouseEvents = true
            panel?.alphaValue = 0
            return
        }
        panel?.orderOut(nil)
        panel?.alphaValue = 1
    }

    /// The "Saved ✓" flash doesn't blink out — it fades, so the end of a session
    /// reads as a settling rather than a disappearance.
    func fadeOut(duration: TimeInterval = 0.5, completion: @escaping () -> Void = {}) {
        finishArriving()
        guard let panel, panel.isVisible else { return completion() }
        dropPress()
        fadeToken += 1
        isFading = true
        let token = fadeToken
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, token == self.fadeToken else { return }
                self.isFading = false
                self.hide()
                completion()
            }
        }
    }

    func close() {
        finishArriving()
        panel?.showsLiveTake = false
        panel?.orderOut(nil)
        panel = nil
        hosting = nil
    }

    // MARK: - Internals

    private func rootView() -> PillView {
        PillView(
            state: state,
            source: source,
            showsEscapeHint: showsEscapeHint,
            showMidline: showMidline,
            freezeAnimation: freezeAnimation,
            forceHover: forceHover,
            mic: mic,
            escapeArmed: escapeArmed,
            picture: picture,
            isPointedAt: isPointedAt,
            isCarried: isCarried,
            onStop: { [weak self] in self?.onStop() },
            onReveal: { [weak self] url in self?.onReveal(url) },
            onHoverChanged: { [weak self] hovering in self?.hovered(hovering) },
            onRevealPlaces: { [weak self] in self?.revealPlaces = $0 }
        )
    }

    private func makePanel() -> PillPanel {
        let panel = PillPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        // We draw our own shadow inside the window so it can be tuned; the system
        // window shadow would trace the full (inflated) window rect.
        panel.hasShadow = false
        // Above full-screen apps and the menu bar — this is session chrome.
        panel.level = .screenSaver
        panel.collectionBehavior = [
            .canJoinAllSpaces,      // survives space switches
            .stationary,            // doesn't slide in Mission Control
            .fullScreenAuxiliary,   // shows over full-screen apps
            .ignoresCycle,          // not in cmd-` rotation
        ]
        panel.ignoresMouseEvents = false
        panel.animationBehavior = .none

        let container = PillContainerView()
        let hostingView = NSHostingView(rootView: rootView())
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        panel.contentView = container

        self.hosting = hostingView
        self.panel = panel
        return panel
    }

    // MARK: - Picking up what was saved

    /// Faint enough to see what is under it, which is often where the file is going.
    private static let carriedAlpha: CGFloat = 0.45

    /// Set for a plain take only: a quick take is sent as it is saved.
    private var savedFile: URL? { if case let .saved(url, _) = state { url } else { nil } }

    /// Someone is pressing, carrying or pointing at what was saved, so its pill must stay.
    /// Asks where the pointer is, because one that was there before the take was saved never
    /// arrives, and AppKit may say nothing of one that leaves during a drag.
    var isHeldUp: Bool { savedFile != nil && (press != nil || isUnderPointer) }

    private var isUnderPointer: Bool {
        guard let panel else { return false }
        return panel.frame.insetBy(dx: Theme.pillShadowMargin, dy: Theme.pillShadowMargin).contains(pointer())
    }

    private var picture: SavedPicture {
        guard let pictured, pictured.file.standardizedFileURL == savedFile?.standardizedFileURL else { return .coming }
        return pictured.image.map(SavedPicture.here) ?? .none
    }

    /// A recording's first frame, or nil if it gave none. It can come before its pill does.
    func hold(_ image: CGImage?, of file: URL) {
        pictured = (file, image)
        if savedFile != nil { hosting?.rootView = rootView() }
    }

    private func hovered(_ isOn: Bool) {
        if savedFile != nil {
            isPointedAt = isOn
            hosting?.rootView = rootView()
        }
        onHoverChanged(isOn)
    }

    private func pressed(_ event: NSEvent) {
        guard let file = savedFile else { return }
        let p = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            drag?.end()
            press = Press(start: p, isSecond: event.clickCount > 1)
            if isFading { catchFade() }
            if isCarried { putBack() }
        case .leftMouseDragged:
            guard let press, !press.hasMoved, hypot(p.x - press.start.x, p.y - press.start.y) >= RecordingDrag.threshold else { return }
            self.press?.hasMoved = true
            carry(file, from: p, with: event)
        case .leftMouseUp:
            guard let press, drag?.hasBegun != true else { return }
            if let drag { return drag.end() }
            if !press.hasMoved, !press.isSecond, let hosting, revealPlaces.contains(where: { $0.contains(hosting.convert(p, from: nil)) }) {
                onReveal(file)
            }
            letGo(wasTaken: false)
        default: break
        }
    }

    /// The pill stays where the file was picked up, faint, and lets the drop through.
    private func carry(_ file: URL, from p: NSPoint, with event: NSEvent) {
        guard let panel, let view = panel.contentView else { return }
        guard FileManager.default.fileExists(atPath: file.path) else { return note("nothing to drag: \(file.path) is gone") }
        let drag = RecordingDrag(onBegin: { [weak self] in
            guard let self, press != nil else { return }
            isCarried = true
            hosting?.rootView = rootView()
            panel.ignoresMouseEvents = true
            fade(panel, to: Self.carriedAlpha)
        }, onEnd: { [weak self] in self?.dropped(wasTaken: $0) })
        drag.slidesBack = true
        self.drag = drag
        let size = PickerBar.recordingSize
        drag.begin(file, picture: pictured?.image, at: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
                   in: view, with: event)
    }

    private func dropped(wasTaken: Bool) {
        drag = nil
        if isClear {
            isClear = false
            hide()
        }
        // Or the pill has gone, or is another take's.
        guard press != nil, let panel else { return }
        panel.ignoresMouseEvents = false
        if !wasTaken {
            putBack()
            fade(panel, to: 1)
        }
        letGo(wasTaken: wasTaken)
    }

    private func putBack() {
        isCarried = false
        isPointedAt = isUnderPointer
        hosting?.rootView = rootView()
    }

    private func letGo(wasTaken: Bool) {
        press = nil
        if isCaught { return fadeOut() }
        onLetGo(wasTaken)
    }

    /// What was being carried still is, but no longer by this pill.
    private func dropPress() {
        press = nil
        isCaught = false
        drag?.slidesBack = false
    }

    /// The session counts the pill as gone once its fade begins, so only a press brings it
    /// back, and only until it is let go.
    private func catchFade() {
        guard let panel else { return }
        fadeToken += 1
        isFading = false
        isCaught = true
        fade(panel, to: 1)
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = alpha
        }
    }

    // MARK: - Turning into the pill

    private static let arriving = "arriving"

    /// The bar's shape shrinks to the pill's under it, and the pill comes in as it gets there.
    private func arrive(from exit: PickerExit) {
        guard let panel, let hosting,
              exit.shrink(into: panel.frame.insetBy(dx: Theme.pillShadowMargin, dy: Theme.pillShadowMargin)) else { return }
        arrival = exit
        hosting.wantsLayer = true
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 0, 1]
        fade.keyTimes = [0, 0.5, 1]
        fade.duration = PickerExit.duration
        hosting.layer?.add(fade, forKey: Self.arriving)
    }

    private func finishArriving() {
        guard let arrival else { return }
        self.arrival = nil
        arrival.end()
        hosting?.layer?.removeAnimation(forKey: Self.arriving)
    }

    // MARK: - Where it goes

    private func choosePlace(for panel: PillPanel, on display: CGDirectDisplayID?) {
        barDisplay = display
        if display == nil {
            if let usualFrame { panel.setFrame(usualFrame, display: false) }
            usualFrame = nil
        } else if usualFrame == nil {
            usualFrame = usualRoom(panel).map { Self.place(panel.frame.size, in: $0) }
        }
    }

    private static func place(_ size: NSSize, in visible: NSRect) -> NSRect {
        let pillBottom = visible.minY + visible.height * Theme.pillBottomFraction
        return NSRect(
            x: (visible.midX - size.width / 2).rounded(),
            // The window bottom sits a shadow-margin below the capsule bottom.
            y: (pillBottom - Theme.pillShadowMargin).rounded(),
            width: size.width, height: size.height
        )
    }

    /// Size to the SwiftUI content and pin bottom-center, `pillBottomFraction` of
    /// the visible frame above the bottom (mockup's `bottom-[4%]`). The visible
    /// frame excludes the Dock, so the pill never lands under it.
    private func layout(_ panel: PillPanel) {
        guard let hosting else { return }
        // The pill changes width between states (a filename is longer than an
        // elapsed clock). fittingSize is stale until SwiftUI has laid the new
        // content out, so force the pass before trusting it.
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        guard let visible = barDisplay.flatMap(room) ?? usualRoom(panel) else { return }
        panel.setFrame(Self.place(size, in: visible), display: true)
        hosting.frame = panel.contentView?.bounds ?? NSRect(origin: .zero, size: size)
    }
}
