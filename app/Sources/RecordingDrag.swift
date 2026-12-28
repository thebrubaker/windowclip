// RecordingDrag: the last recording's file, carried out of the picker's bar to whatever
// takes files.
//
// AppKit runs a drag from the window it began in, so the panel can't go until the drag is
// over. It turns clear and lets everything through instead, as if it had gone.

import AppKit

@MainActor
final class RecordingDrag: NSObject, NSDraggingSource {
    /// Points the pointer moves with the button down before a click is a drag.
    static let threshold: CGFloat = 4

    private let panel: NSPanel
    private var hasBegun = false
    private let onBegin: () -> Void
    private let onEnd: () -> Void

    init(from panel: NSPanel, onBegin: @escaping () -> Void, onEnd: @escaping () -> Void) {
        self.panel = panel
        self.onBegin = onBegin
        self.onEnd = onEnd
    }

    /// `frame` is the picture's place in the view.
    func begin(_ file: URL, picture: CGImage?, at frame: CGRect, in view: NSView, with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(frame.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin), contents: Self.image(of: picture, size: frame.size))
        let session = view.beginDraggingSession(with: [item], event: event, source: self)
        // The bar it would slide back to has gone.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    /// Only ever a copy. Offered a move, Finder would take the recording from where it is,
    /// and offered a link, it would leave an alias.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        hasBegun = true
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        onBegin()
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        note("dragging the last recording out: \(operation.isEmpty ? "nothing took it" : "taken")")
        end()
    }

    func end() {
        if hasBegun { panel.orderOut(nil) }
        onEnd()
    }

    /// True once the panel is clear and in nobody's way, until the drag ends.
    func holds(_ other: NSPanel) -> Bool { hasBegun && other === panel }

    static let shadowMargin: CGFloat = 40

    /// The bar's picture, lifted off it. A bitmap at 2x like the picture, because a shadow
    /// isn't scaled with what it is drawn in.
    static func image(of picture: CGImage?, size: CGSize) -> NSImage? {
        let whole = CGSize(width: size.width + shadowMargin * 2, height: size.height + shadowMargin * 2)
        guard let context = CGContext(
            data: nil, width: Int(whole.width * 2), height: Int(whole.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: 2, y: 2)
        let place = CGRect(origin: CGPoint(x: shadowMargin, y: shadowMargin), size: size)
        let shape = CGPath(roundedRect: place, cornerWidth: 7, cornerHeight: 7, transform: nil)
        context.setAlpha(0.85)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * 2), blur: 30 * 2, color: CGColor(gray: 0, alpha: 0.5))
        context.setFillColor(gray: 0.2, alpha: 1)
        context.addPath(shape)
        context.fillPath()
        context.restoreGState()
        if let picture {
            context.addPath(shape)
            context.clip()
            context.interpolationQuality = .high
            context.draw(picture, in: place)
        }
        context.endTransparencyLayer()
        return context.makeImage().map { NSImage(cgImage: $0, size: whole) }
    }
}
