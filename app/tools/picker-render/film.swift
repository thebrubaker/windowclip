// The bar turning into the pill, frame by frame: the shipping PickerExit and PillController,
// with their clock held still at each moment. Their panels are made and never shown.

import AppKit
import ObjectiveC
import SwiftUI

enum SessionSource: Equatable {
    case human
    case agent(label: String)
    var isAgent: Bool { self != .human }
    var label: String? { if case let .agent(label) = self { label } else { nil } }
}

private func neverShow() {
    let nothing: @convention(block) (NSWindow) -> Void = { _ in }
    let nothingFrom: @convention(block) (NSWindow, Any?) -> Void = { _, _ in }
    for (selector, block) in [(#selector(NSWindow.orderFrontRegardless), nothing as Any), (#selector(NSWindow.orderOut(_:)), nothingFrom as Any)] {
        guard let method = class_getInstanceMethod(NSWindow.self, selector) else { print("no \(selector) to replace"); exit(1) }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

/// A view's layer with those of the views in it, which AppKit joins only when a window draws.
@MainActor private func joined(_ view: NSView) -> CALayer {
    view.wantsLayer = true
    let layer = view.layer!
    layer.frame = view.frame
    func picture(_ content: some View) {
        let renderer = ImageRenderer(content: content.environment(\.colorScheme, .dark))
        renderer.scale = scale
        let drawing = CALayer()
        drawing.frame = layer.bounds
        drawing.contents = renderer.cgImage!
        layer.isGeometryFlipped = false
        layer.contents = nil
        layer.sublayers = [drawing]
    }
    switch view {
    case let bar as NSHostingView<PickerBarView>: picture(bar.rootView)
    case let pill as NSHostingView<PillView>: picture(pill.rootView)
    default: for child in view.subviews { layer.addSublayer(joined(child)) }
    }
    return layer
}

@MainActor func drawFilm(_ contents: BarContents, picked: CGImage, over: CGImage) {
    neverShow()
    let size = CGSize(width: 600, height: 111)
    // The foot of a taller display: the bar keeps its place from the foot up.
    let screen = Desktop.Screen(
        display: CapturableDisplay(id: 1, name: "Built-in Display", isMain: true, sizeInPoints: size),
        frame: CGRect(origin: .zero, size: size), visible: CGRect(x: 0, y: size.height - 350, width: size.width, height: 350), scale: scale)
    let chart = window(1, "Chart", 150, size.height + 26 - 273, 420, 273), code = window(2, "Code", 64, size.height - 34 - 195, 300, 195)

    var pointing = Pointing(desktop: Desktop(windows: [code, chart], screens: [screen]), pointer: CGPoint(x: 540, y: 30), holdings: nil)
    pointing.hold(contents.holdings, showing: contents.selectedIndex)
    let bar = pointing.bar!
    var views: [NSView] = []

    /// A new pick, and its frames at these moments.
    func moments(_ times: [TimeInterval], isOver: Bool = false) -> [CGImage] {
        let sheet = PickerSheet(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        sheet.show(on: screen)
        sheet.highlight.show(pointing.scene(photos: [:]), animated: false)
        let place = CGRect(x: bar.frame.minX, y: size.height - bar.frame.maxY, width: bar.frame.width, height: bar.frame.height)
        let host = NSHostingView(rootView: PickerBarView(bar: bar, contents: contents, pointedAt: pointing.part))
        host.frame = place.insetBy(dx: -PickerBarView.shadowMargin, dy: -PickerBarView.shadowMargin)

        sheet.shelf.addSubview(host)
        let exit = PickerExit(display: 1, sheets: [sheet], bar: .init(sheet: sheet, place: place))
        let pill = PillController(freezeAnimation: true)
        pill.room = { _ in CGRect(x: 0, y: 0, width: size.width, height: 350) }
        sheet.contentView!.layoutSubtreeIfNeeded()

        let page = CALayer(), stage = CALayer()
        page.speed = 0
        page.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        stage.anchorPoint = .zero
        stage.bounds.size = size
        stage.transform = CATransform3DMakeScale(scale, scale, 1)
        page.addSublayer(stage)
        pill.show(.countdown(remaining: 3, appName: "Tide Tables"), from: exit)
        let panel = NSApp.windows.last { $0 is PillPanel }!
        if isOver { pill.update(.recording(elapsed: 0)) }
        for panel in isOver ? [panel] : [sheet, panel] {
            let view = panel.contentView!
            view.layoutSubtreeIfNeeded()
            // Or the window takes its layers back.
            panel.contentView = nil
            views.append(view)
            stage.addSublayer(joined(view))
            view.layer!.frame = panel.frame
        }
        let film = Film(page)
        return times.map { time in
            let context = canvas(size)
            drawGround(CGSize(width: size.width, height: 450), in: context)
            // The picked window comes to the front as the bar goes.
            for (window, image) in time == 0 ? [(chart, picked), (code, over)] : [(code, over), (chart, picked)] {
                context.saveGState()
                context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale, color: NSColor(white: 0, alpha: 0.4).cgColor)
                context.draw(image, in: CGRect(x: window.bounds.minX, y: size.height - window.bounds.maxY, width: window.bounds.width, height: window.bounds.height))
                context.restoreGState()
            }
            context.draw(film.frame(at: time), in: CGRect(origin: .zero, size: size))
            let said = NSAttributedString(string: time == 3 ? "3 s" : "\(time.formatted(.number.precision(.fractionLength(0...3)))) s",
                                          attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.8)])
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            said.draw(at: CGPoint(x: 12, y: size.height - 24))
            NSGraphicsContext.current = nil
            return context.makeImage()!
        }
    }

    func strip(_ frames: [CGImage], _ slug: String) {
        let step = size.height + 2
        let context = canvas(CGSize(width: size.width, height: CGFloat(frames.count) * step - 2))
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
        for (i, frame) in frames.enumerated() {
            context.draw(frame, in: CGRect(x: 0, y: CGFloat(frames.count - 1 - i) * step, width: size.width, height: size.height))
        }
        write(context.makeImage()!, slug)
    }
    strip(moments([0, 0.1, 0.25]) + moments([3], isOver: true), "6A-bar-becomes-the-pill")
    strip(moments([0, 0.03, 0.06, 0.09, 0.12, 0.15, 0.18, 0.21, 0.24, 0.27, 0.3, 0.33]), "6B-every-thirty-milliseconds")
}
