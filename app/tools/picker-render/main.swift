// Draws the shipping highlight, spread, bar and larger picture over a made-up desktop:
// no panel, no app, no screen capture. Usage: picker-render <out-dir> [<folder>]
//
// The folder, laid out as the app's own (Backgrounds/, background.json, default.jpg),
// gives the bar real backgrounds. Without it they are made-up colours.

import AppKit
import ImageIO
import Metal
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

let scale: CGFloat = 2
guard [2, 3].contains(CommandLine.arguments.count) else { print("usage: picker-render <out-dir> [<folder>]"); exit(64) }
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
_ = NSApplication.shared

let main = Desktop.Screen(
    display: CapturableDisplay(id: 1, name: "Built-in Display", isMain: true, sizeInPoints: CGSize(width: 1440, height: 900)),
    frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 25, width: 1440, height: 875), scale: scale)
let side = Desktop.Screen(
    display: CapturableDisplay(id: 2, name: "Second Display", isMain: false, sizeInPoints: CGSize(width: 1440, height: 900)),
    frame: CGRect(x: 1440, y: 0, width: 1440, height: 900), visible: CGRect(x: 1440, y: 25, width: 1440, height: 875), scale: scale)

/// Finder's icon stands in for every app's.
let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier ?? 0

func window(_ id: CGWindowID, _ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CapturableWindow {
    CapturableWindow(id: id, app: "App", title: title, pid: finder, bounds: CGRect(x: x, y: y, width: w, height: h))
}

/// A made-up window: a title bar, a heading and some lines, in a colour of its own.
@MainActor func picture(of window: CapturableWindow) -> CGImage {
    let size = window.bounds.size
    let hue = CGFloat(window.id * 47 % 100) / 100
    let isDark = window.id % 3 == 0
    let context = canvas(size)
    let whole = CGRect(origin: .zero, size: size)
    context.addPath(CGPath(roundedRect: whole, cornerWidth: 16, cornerHeight: 16, transform: nil))
    context.clip()
    context.setFillColor(isDark ? NSColor(white: 0.11, alpha: 1).cgColor : NSColor(white: 0.98, alpha: 1).cgColor)
    context.fill(whole)
    context.setFillColor(isDark ? NSColor(white: 0.17, alpha: 1).cgColor : NSColor(white: 0.90, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: size.height - 38, width: size.width, height: 38))
    for (i, colour) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
        context.setFillColor(colour.cgColor)
        context.fillEllipse(in: CGRect(x: 16 + CGFloat(i) * 20, y: size.height - 25, width: 12, height: 12))
    }
    context.setFillColor(NSColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: size.height - 38 - size.height * 0.3, width: size.width, height: size.height * 0.3))
    context.setFillColor(NSColor(white: isDark ? 1 : 0, alpha: 0.16).cgColor)
    var y = size.height * 0.7 - 70
    var i: CGFloat = 0
    while y > 20 {
        let w = (size.width - 80) * (0.55 + 0.4 * abs(sin(i * 1.7 + hue * 9)))
        context.addPath(CGPath(roundedRect: CGRect(x: 40, y: y, width: w, height: 10), cornerWidth: 5, cornerHeight: 5, transform: nil))
        context.fillPath()
        y -= 26
        i += 1
    }
    return context.makeImage()!
}

func canvas(_ size: CGSize) -> CGContext {
    let context = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)
    return context
}

@MainActor func draw(_ slug: String, _ pointing: Pointing, _ contents: BarContents = BarContents(), pictures: Bool = true,
                     of photograph: @MainActor (CapturableWindow) -> CGImage = picture(of:)) {
    let photos = Dictionary(uniqueKeysWithValues: pointing.desktop.windows.map { ($0.id, photograph($0)) })
    let all = pointing.desktop.screens.reduce(CGRect.null) { $0.union($1.frame) }
    let context = canvas(all.size)
    let scene = pointing.scene(photos: pictures ? photos : [:])
    for screen in pointing.desktop.screens {
        context.saveGState()
        context.translateBy(x: screen.frame.minX - all.minX, y: all.maxY - screen.frame.maxY)
        context.clip(to: CGRect(origin: .zero, size: screen.frame.size))
        func flipped(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX - screen.frame.minX, y: screen.frame.maxY - r.maxY, width: r.width, height: r.height)
        }
        drawGround(screen.frame.size, in: context)
        if let icon = pointing.icon, screen.frame.contains(icon) { drawIcon(in: flipped(icon), in: context) }
        for window in pointing.desktop.windows.reversed() {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: NSColor(white: 0, alpha: 0.4).cgColor)
            context.draw(photos[window.id]!, in: flipped(window.bounds))
            context.restoreGState()
        }

        let highlight = PickerHighlight(screen: screen)
        highlight.show(scene, animated: false)
        let larger = PickerLarger()
        if screen.frame.contains(pointing.pointer),
           let (subject, place) = pointing.larger(contents, front: pointing.front.map { .init(window: $0, picture: photos[$0.id]) }) {
            larger.show(subject, at: flipped(place), on: highlight.root, scale: scale, animated: false)
        }
        context.draw(drawn(highlight.root), in: CGRect(origin: .zero, size: screen.frame.size))
        if let bar = pointing.bar, screen.frame.contains(pointing.pointer) {
            draw(PickerBarView(bar: bar, contents: contents, pointedAt: pointing.part), at: flipped(bar.frame), in: context)
        }
        if screen.frame.contains(pointing.pointer) {
            drawPointer(at: flipped(CGRect(origin: pointing.pointer, size: .zero)).origin, in: context)
        }
        context.restoreGState()
    }
    write(context.makeImage()!, slug)
}

func drawGround(_ size: CGSize, in context: CGContext) {
    let sky = CGGradient(colorsSpace: nil, colors: [NSColor(srgbRed: 0.17, green: 0.24, blue: 0.31, alpha: 1).cgColor,
                                                    NSColor(srgbRed: 0.44, green: 0.56, blue: 0.65, alpha: 1).cgColor] as CFArray, locations: nil)!
    context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
    context.setFillColor(NSColor(white: 0, alpha: 0.25).cgColor)
    context.fill(CGRect(x: 0, y: size.height - 25, width: size.width, height: 25))
}

/// The menu bar icon, lit as macOS lights one whose menu is open.
func drawIcon(in frame: CGRect, in context: CGContext) {
    context.setFillColor(NSColor(white: 1, alpha: 0.22).cgColor)
    context.addPath(CGPath(roundedRect: frame.insetBy(dx: 0, dy: 3), cornerWidth: 8, cornerHeight: 8, transform: nil))
    context.fillPath()
    let symbol = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: [.white])))!
    context.draw(symbol.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])!,
                 in: CGRect(x: frame.midX - symbol.size.width / 2, y: frame.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
}

func drawPointer(at p: CGPoint, in context: CGContext) {
    let cursor = NSCursor.arrow, size = cursor.image.size
    context.draw(cursor.image.cgImage(forProposedRect: nil, context: nil, hints: nil)!,
                 in: CGRect(x: p.x - cursor.hotSpot.x, y: p.y - size.height + cursor.hotSpot.y, width: size.width, height: size.height))
}

/// A layer as Core Animation puts it on a screen. `CALayer.render(in:)` draws shadows too
/// sharp at anything but 1x.
@MainActor func drawn(_ layer: CALayer) -> CGImage {
    let page = CALayer()
    page.frame = CGRect(x: 0, y: 0, width: layer.bounds.width * scale, height: layer.bounds.height * scale)
    layer.removeFromSuperlayer()
    layer.anchorPoint = .zero
    layer.position = .zero
    layer.transform = CATransform3DMakeScale(scale, scale, 1)
    page.addSublayer(layer)
    return Film(page).frame(at: 0)
}

/// Core Animation's own renderer, on a layer in pixels.
@MainActor final class Film {
    private let page: CALayer
    private let queue: MTLCommandQueue
    private let texture: MTLTexture
    private let renderer: CARenderer
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    init(_ page: CALayer) {
        self.page = page
        let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(page.bounds.width), height: Int(page.bounds.height), mipmapped: false)
        kind.usage = [.renderTarget, .shaderRead]
        kind.storageMode = .shared
        let device = MTLCreateSystemDefaultDevice()!
        queue = device.makeCommandQueue()!
        texture = device.makeTexture(descriptor: kind)!
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: sRGB, kCARendererMetalCommandQueue: queue])
        renderer.layer = page
        renderer.bounds = page.bounds
        CATransaction.flush()
    }

    /// `time` moves a page whose own clock is stopped.
    func frame(at time: TimeInterval) -> CGImage {
        page.timeOffset = time
        CATransaction.flush()
        // Each frame is drawn over what the texture holds.
        let width = texture.width, height = texture.height
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: width * height * 4), bytesPerRow: width * 4)
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(page.bounds)
        renderer.render()
        renderer.endFrame()
        let wait = queue.makeCommandBuffer()!
        wait.commit()
        wait.waitUntilCompleted()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: sRGB,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        // Its first row is the bottom one.
        for y in 0..<height {
            texture.getBytes(context.data! + (height - 1 - y) * width * 4, bytesPerRow: width * 4, from: MTLRegionMake2D(0, y, width, 1), mipmapLevel: 0)
        }
        return context.makeImage()!
    }
}

@MainActor func draw(_ view: PickerBarView, at frame: CGRect, in context: CGContext) {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    context.draw(renderer.cgImage!, in: frame.insetBy(dx: -PickerBarView.shadowMargin, dy: -PickerBarView.shadowMargin))
}

func write(_ image: CGImage, _ slug: String) {
    let file = out.appendingPathComponent("\(slug).png")
    let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { print("could not write \(file.path)"); exit(1) }
    print(file.path)
}

MainActor.assumeIsolated {
    let front = window(11, "Field notes", 560, 130, 700, 480)
    let behind = window(12, "Tide tables", 180, 230, 760, 460)
    let hidden = window(13, "Tide tables, last week", 620, 170, 600, 400)
    let away = window(14, "Reading list", 1700, 160, 760, 520)
    let few = Desktop(windows: [front, behind, hidden], screens: [main])
    let two = Desktop(windows: [front, behind, hidden, away], screens: [main, side])
    let titles = ["Field notes", "Tide tables", "Tide tables, last week", "Reading list", "Packing list for the long weekend in the hills"]
    func many(_ n: Int) -> Desktop {
        Desktop(windows: (0..<n).map { i in
            let w: CGFloat = [1240, 900, 760, 1100, 620][i % 5], h: CGFloat = [780, 640, 520, 700, 460][(i * 3) % 5]
            return window(CGWindowID(40 + i), titles[i % 5], CGFloat(30 + i * 23 % 170), CGFloat(40 + i * 11 % 70), w, h)
        }, screens: [main])
    }
    func spread(_ desktop: Desktop, over seat: Int) -> Pointing {
        var pointing = Pointing(desktop: desktop, pointer: .zero)
        pointing.toggleSpread()
        let f = pointing.spread!.seats[seat].frame
        pointing.move(to: CGPoint(x: f.midX + 12, y: f.midY))
        return pointing
    }
    let button = PickerBar(on: main).button

    draw("5A-window", Pointing(desktop: few, pointer: CGPoint(x: 880, y: 420)))
    draw("5B-window-partly-covered", Pointing(desktop: few, pointer: CGPoint(x: 330, y: 480)))
    draw("5C-screen-button", Pointing(desktop: few, pointer: CGPoint(x: button.midX, y: button.midY)))
    draw("5D-spread-opening", spread(many(11), over: 5), pictures: false)
    draw("5E-spread", spread(many(11), over: 5))
    draw("5F-spread-of-29", spread(many(29), over: 14))
    draw("5G-two-displays", Pointing(desktop: two, pointer: CGPoint(x: 2000, y: 420)))
    let icon = CGRect(x: 1120, y: 0, width: 34, height: 25)
    var clicked = Pointing(desktop: few, pointer: CGPoint(x: icon.midX, y: icon.midY), icon: icon)
    draw("5H-icon-clicked", clicked)
    clicked.move(to: CGPoint(x: 880, y: 420))
    draw("5I-icon-clicked-then-a-window", clicked)
    drawBar()
}
