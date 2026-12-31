// A recording carried out of the saved pill, frame by frame: the shipping PillController,
// given presses and drawn as it is at that moment. The call that starts a drag is replaced, so
// none ever starts, and the picture under the pointer is what the drag was given.

import AppKit
import SwiftUI

private enum Stage {
    nonisolated(unsafe) static var isUp = false
    nonisolated(unsafe) static var carried: (item: NSDraggingItem, source: NSDraggingSource)?
    nonisolated(unsafe) static let session = class_createInstance(NSDraggingSession.self, 0) as! NSDraggingSession

    static func set() {
        let show: @convention(block) (NSWindow) -> Void = { _ in isUp = true }
        let out: @convention(block) (NSWindow, Any?) -> Void = { _, _ in isUp = false }
        let seen: @convention(block) (NSWindow) -> Bool = { _ in isUp }
        class_addMethod(PillPanel.self, #selector(NSWindow.orderFrontRegardless), imp_implementationWithBlock(show), "v@:")
        class_addMethod(PillPanel.self, #selector(NSWindow.orderOut(_:)), imp_implementationWithBlock(out), "v@:@")
        class_addMethod(PillPanel.self, #selector(getter: NSWindow.isVisible), imp_implementationWithBlock(seen), "B@:")
        let begin: @convention(block) (NSView, NSArray, NSEvent, AnyObject) -> NSDraggingSession = { _, items, _, source in
            carried = (items[0] as! NSDraggingItem, source as! NSDraggingSource)
            carried!.source.draggingSession?(session, willBeginAt: .zero)
            return session
        }
        let slide: @convention(block) (NSDraggingSession, Bool) -> Void = { _, _ in }
        for (type, selector, block) in [(NSView.self, NSSelectorFromString("beginDraggingSessionWithItems:event:source:"), begin as Any),
                                        (NSDraggingSession.self, #selector(setter: NSDraggingSession.animatesToStartingPositionsOnCancelOrFail), slide as Any)] as [(AnyClass, Selector, Any)] {
            guard let method = class_getInstanceMethod(type, selector) else { print("no \(selector) to replace"); exit(1) }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }
}

@MainActor func drawCarry(_ picture: CGImage) {
    Stage.set()
    let size = CGSize(width: 460, height: 150)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("recording-2026-12-07-134032.mp4")
    try! Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004)) }
    }

    func strip(_ slug: String, isTaken: Bool) {
        let pill = PillController(freezeAnimation: true)
        var pointer: CGPoint?, start = CGPoint.zero, frames: [CGImage] = [], saved = Date()
        pill.usualRoom = { _ in CGRect(x: 0, y: 0, width: size.width, height: 400) }
        pill.pointer = { pointer ?? CGPoint(x: -1000, y: -1000) }
        pill.onLetGo = { if $0 { pill.fadeOut() } }
        pill.show(.recording(elapsed: 42))
        let panel = NSApp.windows.last { $0 is PillPanel }!, view = panel.contentView!.subviews[0] as! NSHostingView<PillView>

        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x - panel.frame.minX, y: p.y - panel.frame.minY), modifierFlags: [], timestamp: 0,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        /// `ImageRenderer` draws a fade as if it were over, and a view's own drawing turns its
        /// shadow upside down. So the capsule comes from one and what is round it from the other.
        func drawnNow() -> CGImage {
            let all = view.bounds, capsule = all.insetBy(dx: Theme.pillShadowMargin, dy: Theme.pillShadowMargin)
            let settled = ImageRenderer(content: view.rootView.environment(\.colorScheme, .dark))
            settled.scale = scale
            let now = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(all.width * scale), pixelsHigh: Int(all.height * scale), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            now.size = all.size
            view.cacheDisplay(in: all, to: now)
            let context = canvas(all.size)
            context.draw(settled.cgImage!, in: all)
            context.addPath(CGPath(roundedRect: capsule, cornerWidth: capsule.height / 2, cornerHeight: capsule.height / 2, transform: nil))
            context.clip()
            context.clear(all)
            context.draw(now.cgImage!, in: all)
            return context.makeImage()!
        }
        func frame(_ name: String) {
            let context = canvas(size)
            let isOver = Stage.carried != nil && pointer.map { $0.y < 60 } == true
            let window = ImageRenderer(content: TakesFiles(isOver: isOver))
            window.scale = scale
            // Its field is under the pill, where a chat's often is.
            context.draw(window.cgImage!, in: CGRect(x: 0, y: 6, width: 460, height: 330).insetBy(dx: -40, dy: -40))
            context.setFillColor(CGColor(gray: 0.9, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 6))
            if Stage.isUp {
                context.saveGState()
                context.setAlpha(panel.alphaValue)
                context.draw(drawnNow(), in: panel.frame)
                context.restoreGState()
            }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            if let carried = Stage.carried, let pointer {
                let image = carried.item.imageComponents!.first!.contents as! NSImage
                image.draw(in: carried.item.draggingFrame.offsetBy(dx: panel.frame.minX + pointer.x - start.x, dy: panel.frame.minY + pointer.y - start.y))
            }
            NSAttributedString(string: name, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor(white: 0, alpha: 0.6)])
                .draw(at: CGPoint(x: 10, y: size.height - 20))
            NSGraphicsContext.current = nil
            if let pointer { drawPointer(at: pointer, in: context) }
            frames.append(context.makeImage()!)
        }
        /// What has really gone by since it was saved.
        func now() -> String { String(format: "%.2f s", Date().timeIntervalSince(saved)) }

        pill.update(.saved(url: file, duration: 42))
        view.layoutSubtreeIfNeeded()
        saved = Date()
        frame("saved")
        wait(0.03)
        pill.hold(picture, of: file)
        wait(0.07)
        frame(now())
        wait(0.2)
        frame(now())
        start = CGPoint(x: panel.frame.minX + Theme.pillShadowMargin + 32, y: panel.frame.midY - 3)
        pointer = start
        view.rootView.onHoverChanged(true)
        wait(0.1)
        frame("pointer on it")
        let hit = panel.contentView!.hitTest(event(.leftMouseDown, start).locationInWindow)!
        hit.mouseDown(with: event(.leftMouseDown, start))
        let lifted = CGPoint(x: start.x + 2, y: start.y + 5)
        hit.mouseDragged(with: event(.leftMouseDragged, lifted))
        start = lifted
        pointer = CGPoint(x: lifted.x + 40, y: lifted.y + 48)
        wait(0.2)
        frame("carried")
        pointer = isTaken ? CGPoint(x: 280, y: 34) : CGPoint(x: 210, y: 104)
        frame("carried")
        let source = Stage.carried!.source
        Stage.carried = nil
        source.draggingSession?(Stage.session, endedAt: .zero, operation: isTaken ? .copy : [])
        wait(isTaken ? 0.3 : 0.06)
        frame(isTaken ? "taken" : "not taken")
        wait(0.6)
        frame(isTaken ? "0.9 s later" : "0.7 s later")
        pill.close()
        Stage.isUp = false

        let gap: CGFloat = 4, columns = 2, rows = (frames.count + 1) / columns
        let context = canvas(CGSize(width: size.width * 2 + gap, height: CGFloat(rows) * (size.height + gap) - gap))
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
        for (i, frame) in frames.enumerated() {
            context.draw(frame, in: CGRect(x: CGFloat(i % columns) * (size.width + gap), y: CGFloat(rows - 1 - i / columns) * (size.height + gap), width: size.width, height: size.height))
        }
        write(context.makeImage()!, slug)
    }
    strip("8A-carried-and-taken", isTaken: true)
    strip("8B-carried-and-not-taken", isTaken: false)
}
