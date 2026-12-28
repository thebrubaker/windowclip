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

    override func hitTest(_ point: NSPoint) -> NSView? {
        let inner = bounds.insetBy(dx: interactiveInset, dy: interactiveInset)
        guard inner.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }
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
        state = newState
        // A fade still running from the last session must not hide this one.
        fadeToken += 1
        let panel = panel ?? makePanel()
        panel.showsLiveTake = newState.isLiveTake
        hosting?.rootView = rootView()
        choosePlace(for: panel, on: exit?.display)
        layout(panel)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        if let exit { arrive(from: exit) }
    }

    func update(_ newState: PillState) {
        guard panel != nil else { return show(newState) }
        finishArriving()
        state = newState
        panel?.showsLiveTake = newState.isLiveTake
        hosting?.rootView = rootView()
        if let panel { layout(panel) }
    }

    func hide() {
        finishArriving()
        panel?.showsLiveTake = false
        panel?.orderOut(nil)
        panel?.alphaValue = 1
    }

    /// The "Saved ✓" flash doesn't blink out — it fades, so the end of a session
    /// reads as a settling rather than a disappearance.
    func fadeOut(duration: TimeInterval = 0.5, completion: @escaping () -> Void = {}) {
        finishArriving()
        guard let panel, panel.isVisible else { return completion() }
        fadeToken += 1
        let token = fadeToken
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, token == self.fadeToken else { return }
                self.hide()
                completion()
            }
        }
    }

    /// Catch a fade that has already started — the user reached for the pill just
    /// as it began to go. Snaps back to full opacity and voids the pending hide.
    func cancelFade() {
        guard let panel, panel.isVisible else { return }
        fadeToken += 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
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
            onStop: { [weak self] in self?.onStop() },
            onReveal: { [weak self] url in self?.onReveal(url) },
            onHoverChanged: { [weak self] hovering in self?.onHoverChanged(hovering) }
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
