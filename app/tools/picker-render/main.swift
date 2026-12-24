// Draws the shipping highlight, spread and bar over a made-up desktop: no panel, no
// app, no screen capture. Usage: picker-render <out-dir>

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

let scale: CGFloat = 2
guard CommandLine.arguments.count == 2 else { print("usage: picker-render <out-dir>"); exit(64) }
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

@MainActor func draw(_ slug: String, _ pointing: Pointing, pictures: Bool = true) {
    let photos = Dictionary(uniqueKeysWithValues: pointing.desktop.windows.map { ($0.id, picture(of: $0)) })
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
        let sky = CGGradient(colorsSpace: nil, colors: [NSColor(srgbRed: 0.17, green: 0.24, blue: 0.31, alpha: 1).cgColor,
                                                        NSColor(srgbRed: 0.44, green: 0.56, blue: 0.65, alpha: 1).cgColor] as CFArray, locations: nil)!
        context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: screen.frame.width, y: screen.frame.height), options: [])
        context.setFillColor(NSColor(white: 0, alpha: 0.25).cgColor)
        context.fill(CGRect(x: 0, y: screen.frame.height - 25, width: screen.frame.width, height: 25))
        for window in pointing.desktop.windows.reversed() {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: NSColor(white: 0, alpha: 0.4).cgColor)
            context.draw(photos[window.id]!, in: flipped(window.bounds))
            context.restoreGState()
        }

        let highlight = PickerHighlight(screen: screen)
        highlight.show(scene, animated: false)
        highlight.root.render(in: context)
        if let bar = pointing.bar, screen.frame.contains(pointing.pointer) {
            let renderer = ImageRenderer(content: PickerBarView(bar: bar, pointedAt: pointing.part, isSpread: pointing.spread != nil))
            renderer.scale = scale
            context.draw(renderer.cgImage!, in: flipped(bar.frame).insetBy(dx: -PickerBarView.shadowMargin, dy: -PickerBarView.shadowMargin))
        }
        if screen.frame.contains(pointing.pointer) {
            let cursor = NSCursor.arrow
            let p = flipped(CGRect(origin: pointing.pointer, size: .zero)).origin
            let size = cursor.image.size
            context.draw(cursor.image.cgImage(forProposedRect: nil, context: nil, hints: nil)!,
                         in: CGRect(x: p.x - cursor.hotSpot.x, y: p.y - size.height + cursor.hotSpot.y, width: size.width, height: size.height))
        }
        context.restoreGState()
    }
    let file = out.appendingPathComponent("\(slug).png")
    let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { print("could not write \(file.path)"); exit(1) }
    print(file.path)
}

MainActor.assumeIsolated {
    let front = window(11, "Field notes", 560, 130, 700, 480)
    let behind = window(12, "Tide tables", 180, 230, 760, 460)
    let hidden = window(13, "Tide tables, last week", 620, 170, 600, 400)
    let away = window(14, "Reading list", 1700, 160, 760, 520)
    let few = Desktop(windows: [front, behind, hidden], screens: [main])
    let tidy = Desktop(windows: [front, behind], screens: [main])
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
    func onBar(_ part: PickerBar.Part, _ desktop: Desktop) -> Pointing {
        let bar = Pointing(desktop: desktop, pointer: CGPoint(x: 700, y: 400)).bar!, f = bar.frame(of: part)!
        return Pointing(desktop: desktop, pointer: CGPoint(x: f.midX, y: f.midY))
    }

    draw("4A-window", Pointing(desktop: few, pointer: CGPoint(x: 880, y: 420)))
    draw("4B-window-partly-covered", Pointing(desktop: few, pointer: CGPoint(x: 330, y: 480)))
    draw("4C-nothing-hidden", Pointing(desktop: tidy, pointer: CGPoint(x: 880, y: 420)))
    draw("4D-screen-button", onBar(.screen, few))
    draw("4E-windows-button", onBar(.windows, many(11)))
    draw("4F-spread-opening", spread(many(11), over: 5), pictures: false)
    draw("4G-spread", spread(many(11), over: 5))
    draw("4H-spread-of-29", spread(many(29), over: 14))
    draw("4J-two-displays", Pointing(desktop: two, pointer: CGPoint(x: 2000, y: 420)))
}
