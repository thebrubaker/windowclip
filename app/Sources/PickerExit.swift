// What choosing shows, and what is left of it once something is picked: the bar shrinks into
// the pill and the dim fades. The panel over it, which took the keys and the clicks, has gone
// by then. Nothing here takes either, and nothing waits for it.

import AppKit
import QuartzCore
import SwiftUI

/// One display's dim, highlight and bar. Clicks fall through it.
final class PickerSheet: NSPanel {
    private(set) var highlight: PickerHighlight!
    /// Holds the bar, over the highlight.
    let shelf = NSView()

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(on screen: Desktop.Screen) {
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size)), drawing = NSView(frame: view.bounds)
        view.wantsLayer = true
        highlight = PickerHighlight(screen: screen)
        drawing.layer = highlight.root
        drawing.wantsLayer = true
        shelf.frame = view.bounds
        shelf.wantsLayer = true
        view.addSubview(drawing)
        view.addSubview(shelf)
        contentView = view
    }
}

@MainActor
final class PickerExit {
    struct Bar {
        let sheet: PickerSheet
        /// Without the room round it for its shadow.
        let place: CGRect
    }

    /// The display the bar was on, where the pill goes.
    let display: CGDirectDisplayID
    private var sheets: [PickerSheet]
    private var bar: Bar?
    private var hasBegun = false
    private var ending: Timer?

    static let duration: TimeInterval = 0.25
    private static let contentsGone: TimeInterval = 0.09
    /// The bar's shape stays under the pill until the pill is solid, then goes.
    private static let shapeGone: TimeInterval = 0.33

    /// Nothing in `sheets` is a plain cut. One that nobody shrinks goes at once.
    init(display: CGDirectDisplayID, sheets: [PickerSheet] = [], bar: Bar? = nil) {
        self.display = display
        self.sheets = sheets
        self.bar = bar
        DispatchQueue.main.async { [weak self] in
            if let self, !hasBegun { end() }
        }
    }

    /// Into the pill's capsule, in AppKit's desktop coordinates. False when it is a plain cut.
    func shrink(into pill: CGRect) -> Bool {
        guard !sheets.isEmpty, !hasBegun else { return false }
        hasBegun = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sheet in sheets {
            sheet.highlight.uncover()
            sheet.highlight.root.go("opacity", to: 0, in: Self.duration)
        }
        if let bar { shrink(bar, into: pill.offsetBy(dx: -bar.sheet.frame.minX, dy: -bar.sheet.frame.minY)) }
        CATransaction.commit()
        let ending = Timer(timeInterval: Self.shapeGone + 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.end() }
        }
        RunLoop.main.add(ending, forMode: .common)
        self.ending = ending
        return true
    }

    /// Everything off the screen now, however far it had got.
    func end() {
        ending?.invalidate()
        ending = nil
        hasBegun = true
        for sheet in sheets {
            sheet.highlight.show(PickerScene(), animated: false)
            sheet.orderOut(nil)
        }
        sheets = []
        bar = nil
    }

    private func shrink(_ bar: Bar, into pill: CGRect) {
        let shelf = bar.sheet.shelf
        let shape = CALayer(), window = CALayer()
        shape.borderWidth = 1
        shape.borderColor = NSColor(Theme.pillRing).cgColor
        shape.shadowColor = .black
        window.backgroundColor = .black
        for layer in [shape, window] {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0)
            layer.cornerCurve = .continuous
            layer.position = bar.place.foot
            layer.bounds.size = bar.place.size
            layer.cornerRadius = Theme.pickerCorner
            layer.go("position", to: pill.foot, in: Self.duration)
            layer.go("bounds.size", to: pill.size, in: Self.duration)
            layer.go("cornerRadius", to: pill.height / 2, in: Self.duration)
        }
        shape.backgroundColor = NSColor(Theme.pickerBar).cgColor
        shape.shadowOpacity = 0.55
        shape.shadowRadius = 25
        shape.shadowOffset = CGSize(width: 0, height: -18)
        shape.go("backgroundColor", to: NSColor(Theme.pillFill).cgColor, in: Self.duration)
        shape.go("shadowOpacity", to: 0.45, in: Self.duration)
        shape.go("shadowRadius", to: 16, in: Self.duration)
        shape.go("shadowOffset", to: CGSize(width: 0, height: -6), in: Self.duration)
        shape.hold("opacity", at: 1, until: Self.duration, then: 0, by: Self.shapeGone)

        let under = NSView(frame: shelf.frame)
        under.layer = CALayer()
        under.wantsLayer = true
        under.layer?.addSublayer(shape)
        shelf.superview?.addSubview(under, positioned: .below, relativeTo: shelf)
        // The bar's own drawing, seen through the shrinking shape.
        shelf.layer?.mask = window
        shelf.layer?.go("opacity", to: 0, in: Self.contentsGone)
        // AppKit keeps the layer's opacity in step with this.
        shelf.alphaValue = 0
    }
}

private extension CGRect {
    var foot: CGPoint { CGPoint(x: midX, y: minY) }
}

extension CALayer {
    /// Quick at first, and there at the end whether or not anything drew the way.
    func go(_ key: String, to value: Any, in duration: TimeInterval) {
        let move = CABasicAnimation(keyPath: key)
        move.fromValue = self.value(forKeyPath: key)
        move.toValue = value
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        setValue(value, forKeyPath: key)
        add(move, forKey: key)
    }

    /// One value for a while and then another. Said in one animation, so that it begins with the rest.
    func hold(_ key: String, at first: Any, until held: TimeInterval, then last: Any, by end: TimeInterval) {
        let move = CAKeyframeAnimation(keyPath: key)
        move.values = [first, first, last]
        move.keyTimes = [0, NSNumber(value: held / end), 1]
        move.duration = end
        setValue(last, forKeyPath: key)
        add(move, forKey: key)
    }
}
