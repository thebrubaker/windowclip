// RecordingDrag: a recording's file, carried out of the picker's bar or the saved pill to
// whatever takes files.
//
// AppKit runs a drag from the window it began in, so a panel can't go until the drag is over.
// Whoever has the panel sees to that.

import AppKit

@MainActor
final class RecordingDrag: NSObject, NSDraggingSource {
    /// Points the pointer moves with the button down before a click is a drag.
    static let threshold: CGFloat = 4

    private(set) var hasBegun = false
    private var hasEnded = false
    private weak var session: NSDraggingSession?
    private let onBegin: () -> Void
    private let onEnd: (_ wasTaken: Bool) -> Void

    /// Whether what nothing takes goes back to where it was picked up.
    var slidesBack = false {
        didSet { session?.animatesToStartingPositionsOnCancelOrFail = slidesBack }
    }

    init(onBegin: @escaping () -> Void, onEnd: @escaping (_ wasTaken: Bool) -> Void) {
        self.onBegin = onBegin
        self.onEnd = onEnd
    }

    /// `frame` is the picture's place in the view.
    func begin(_ file: URL, picture: CGImage?, at frame: CGRect, in view: NSView, with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(frame.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin), contents: Self.image(of: picture, size: frame.size))
        let session = view.beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = slidesBack
        self.session = session
    }

    /// Only ever a copy. Offered a move, Finder would take the recording from where it is,
    /// and offered a link, it would leave an alias.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        hasBegun = true
        onBegin()
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        note("dragging a recording out: \(operation.isEmpty ? "nothing took it" : "taken")")
        end(wasTaken: !operation.isEmpty)
    }

    func end(wasTaken: Bool = false) {
        guard !hasEnded else { return }
        hasEnded = true
        onEnd(wasTaken)
    }

    static let shadowMargin: CGFloat = 40

    /// The recording's picture, lifted. A bitmap at 2x like the picture, because a shadow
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
