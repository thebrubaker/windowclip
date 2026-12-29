// The bar with something in it, over a corner of a desktop laid out like the approved
// drawings (600 x 450 points), so each can be put beside its own.

import AppKit
import SwiftUI

func note(_ message: String) { print(message) }

/// What Backgrounds.swift asks of the rest of the app.
enum AppSupport { static let directory = given ?? madeUp }
enum Recorder {
    static var defaultBackgroundURL: URL? {
        let file = AppSupport.directory.appendingPathComponent("default.jpg")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}

private let given = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil

/// Eight flat colours with a sun, the first of them the default.
private let madeUp: URL = {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("picker-render-\(getpid())")
    let folder = root.appendingPathComponent("Backgrounds/Colours")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for i in 0..<8 {
        let image = NSImage(size: NSSize(width: 960, height: 540), flipped: false) { all in
            let hue = CGFloat(i) / 8
            NSGradient(starting: NSColor(hue: hue, saturation: 0.7, brightness: 0.35, alpha: 1),
                       ending: NSColor(hue: hue + 0.08, saturation: 0.5, brightness: 0.85, alpha: 1))!.draw(in: all, angle: 70)
            NSColor(white: 1, alpha: 0.7).setFill()
            NSBezierPath(ovalIn: CGRect(x: 640, y: 330, width: 110, height: 110)).fill()
            return true
        }
        let jpeg = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .jpeg, properties: [:])!
        try! jpeg.write(to: i == 0 ? root.appendingPathComponent("default.jpg") : folder.appendingPathComponent("\(i).jpg"))
    }
    try! Data(#"{"selected": "Colours/6.jpg"}"#.utf8).write(to: root.appendingPathComponent("background.json"))
    return root
}()

/// A window of made-up lines, or of pictures.
private struct MadeUpWindow: View {
    enum Kind { case chart, code, pictures([CGImage]) }
    let kind: Kind

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch kind {
            case .chart:
                Color.white
                Color(red: 0.953, green: 0.957, blue: 0.965).frame(width: 118)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(0..<4) { i in Capsule().fill(.black.opacity(i == 0 ? 0.7 : 0.25)).frame(width: 60 + CGFloat(i * 13 % 25), height: 7) }
                }
                .padding(.leading, 16).padding(.top, 42)
                Capsule().fill(.black.opacity(0.75)).frame(width: 90, height: 18).offset(x: 136, y: 42)
                wave.fill(Color(red: 0.859, green: 0.918, blue: 0.996))
                wave.stroke(Color(red: 0.145, green: 0.388, blue: 0.922), lineWidth: 2.5)
            case .code:
                Color(red: 0.09, green: 0.094, blue: 0.106)
                VStack(alignment: .leading, spacing: 11) {
                    ForEach([64, 120, 88, 150, 40, 0, 96, 132, 70], id: \.self) { width in
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.7)).frame(width: width, height: 8)
                    }
                }
                .padding(.leading, 46).padding(.top, 44)
            case let .pictures(images):
                Color.white
                ForEach(0..<6) { i in
                    Image(decorative: images[i % images.count], scale: 1).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 122, height: 105).clipShape(RoundedRectangle(cornerRadius: 3))
                        .offset(x: 10 + CGFloat(i % 3) * 129, y: 34 + CGFloat(i / 3) * 111)
                }
            }
            HStack(spacing: 7) {
                ForEach([Color(red: 1, green: 0.373, blue: 0.341), Color(red: 0.996, green: 0.737, blue: 0.18), Color(red: 0.157, green: 0.784, blue: 0.251)], id: \.self) {
                    Circle().fill($0).frame(width: 10, height: 10)
                }
            }
            .padding(11)
        }
        .frame(width: 400, height: 260, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var wave: Path {
        var path = Path()
        path.move(to: CGPoint(x: 118, y: 184))
        path.addCurve(to: CGPoint(x: 202, y: 116), control1: CGPoint(x: 152, y: 184), control2: CGPoint(x: 164, y: 116))
        path.addCurve(to: CGPoint(x: 290, y: 220), control1: CGPoint(x: 240, y: 116), control2: CGPoint(x: 254, y: 220))
        path.addCurve(to: CGPoint(x: 400, y: 134), control1: CGPoint(x: 326, y: 220), control2: CGPoint(x: 344, y: 140))
        path.addLine(to: CGPoint(x: 400, y: 260))
        path.addLine(to: CGPoint(x: 118, y: 260))
        path.closeSubpath()
        return path
    }

    @MainActor var image: CGImage {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 3
        return renderer.cgImage!
    }
}

/// A made-up window that takes files.
struct TakesFiles: View {
    /// One is over its field.
    var isOver = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            Color(red: 0.953, green: 0.957, blue: 0.965).frame(width: 138)
            ForEach(0..<4) { i in
                Circle().fill(.black.opacity(0.18)).frame(width: 20, height: 20).offset(x: 12, y: 42 + CGFloat(i) * 34)
                Capsule().fill(.black.opacity(0.18)).frame(width: [71, 50, 64, 43][i], height: 7).offset(x: 40, y: 49 + CGFloat(i) * 34)
            }
            ForEach(Array([(154, 24, 168, false), (154, 56, 99, false), (311, 88, 133, true), (154, 120, 180, false), (357, 152, 87, true)].enumerated()), id: \.offset) { _, said in
                Capsule().fill(said.3 ? Color(red: 0.04, green: 0.52, blue: 1) : .black.opacity(0.08))
                    .frame(width: CGFloat(said.2), height: 24).offset(x: CGFloat(said.0), y: CGFloat(said.1))
            }
            Capsule().strokeBorder(isOver ? Color(red: 0.04, green: 0.52, blue: 1) : .black.opacity(0.18), lineWidth: isOver ? 2 : 1).frame(width: 290, height: 28).offset(x: 154, y: 288)
        }
        .frame(width: 460, height: 330, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .compositingGroup()
        .shadow(color: .black.opacity(0.4), radius: 15, y: 10)
        .padding(40)
    }
}

/// The picture under the pointer once the picker has gone.
@MainActor private func drawDrag(of recording: CGImage) {
    let context = canvas(CGSize(width: 600, height: 450))
    drawGround(CGSize(width: 600, height: 450), in: context)
    let window = ImageRenderer(content: TakesFiles())
    window.scale = scale
    context.draw(window.cgImage!, in: CGRect(x: 84, y: 58, width: 460, height: 330).insetBy(dx: -40, dy: -40))
    let place = CGRect(x: 351, y: 62, width: PickerBar.recordingSize.width, height: PickerBar.recordingSize.height)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    RecordingDrag.image(of: recording, size: place.size)!.draw(in: place.insetBy(dx: -RecordingDrag.shadowMargin, dy: -RecordingDrag.shadowMargin))
    NSGraphicsContext.current = nil
    drawPointer(at: CGPoint(x: place.minX + 44, y: place.maxY - 30), in: context)
    write(context.makeImage()!, "4D-drag-the-recording-out")
}

@MainActor func drawBar() {
    let store = Backgrounds()
    var contents = BarContents(backgrounds: store.all.map {
        let pictures = BackgroundPictures(of: $0.url)
        return .init(id: $0.id, url: $0.url, small: pictures?.small, large: pictures?.large)
    }, selected: store.current?.id)

    let screen = Desktop.Screen(
        display: CapturableDisplay(id: 1, name: "Built-in Display", isMain: true, sizeInPoints: CGSize(width: 600, height: 450)),
        frame: CGRect(x: 0, y: 0, width: 600, height: 450), visible: CGRect(x: 0, y: -100, width: 600, height: 550), scale: scale)
    let chart = window(1, "Chart", 184, 48, 324, 210), code = window(2, "Code", 20, 74, 330, 214)
    let desktop = Desktop(windows: [chart, code], screens: [screen])
    let chartPicture = MadeUpWindow(kind: .chart).image, codePicture = MadeUpWindow(kind: .code).image
    func photograph(_ window: CapturableWindow) -> CGImage { window.id == chart.id ? chartPicture : codePicture }

    // The last recording: a window of pictures on the second background, drawn by the app's own view of a take.
    let take = PickerLarger(), size = PickerLarger.size(of: .take(background: nil, window: nil))
    let photos = MadeUpWindow(kind: .pictures(contents.backgrounds.reversed().compactMap(\.large))).image
    take.show(.take(background: contents.backgrounds[1].large, window: .init(window: window(3, "Pictures", 0, 0, 400, 260), picture: photos)),
              at: CGRect(origin: .zero, size: size), animated: false)
    let first = drawn(take.root.sublayers![0])
    contents.recording = .init(url: URL(fileURLWithPath: "/recording.mp4"), length: "0:24", small: first.filling(PickerBar.recordingSize), large: first)

    func pointing(at p: CGPoint, holding contents: BarContents) -> Pointing {
        var pointing = Pointing(desktop: desktop, pointer: p, holdings: nil)
        pointing.hold(contents.holdings, showing: contents.selectedIndex)
        return pointing
    }
    let bar = pointing(at: .zero, holding: contents).bar!
    func within(_ r: CGRect, _ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x, y: r.minY + y) }
    draw("4A-bar-at-rest", pointing(at: CGPoint(x: 376, y: 180), holding: contents), contents, of: photograph)
    draw("4B-point-at-a-background", pointing(at: within(bar.tile(min(5, contents.backgrounds.count - 1)), 22, 13), holding: contents), contents, of: photograph)
    draw("4C-point-at-the-last-recording", pointing(at: within(bar.recording!, 44, 30), holding: contents), contents, of: photograph)
    draw("4E-point-at-the-screen-icon", pointing(at: within(bar.button, 24, 33), holding: contents), contents, of: photograph)

    drawDrag(of: contents.recording!.small!)

    // From the square to thirty backgrounds.
    var alone = contents, one = contents, many = contents
    alone.recording = nil
    alone.backgrounds = []
    one.backgrounds = Array(contents.backgrounds.prefix(1))
    many.backgrounds = (0..<30).map { i in
        let from = contents.backgrounds[(i + 4) % contents.backgrounds.count]
        return .init(id: i == 10 ? "in use" : "\(i)", url: from.url, small: from.small, large: from.large)
    }
    many.selected = "in use"
    let context = canvas(screen.frame.size)
    context.setFillColor(NSColor(srgbRed: 0.12, green: 0.16, blue: 0.2, alpha: 1).cgColor)
    context.fill(screen.frame)
    var y: CGFloat = 56
    for (contents, scroll) in [(alone, 0), (one, 0), (contents, 0), (many, 0), (many, -1000)] as [(BarContents, CGFloat)] {
        var pointing = pointing(at: CGPoint(x: 300, y: 400), holding: contents)
        pointing.scroll(by: scroll)
        let bar = pointing.bar!
        if y + bar.frame.height > 450 { break }
        draw(PickerBarView(bar: bar, contents: contents), at: CGRect(x: bar.frame.minX, y: 450 - y - bar.frame.height, width: bar.frame.width, height: bar.frame.height), in: context)
        y += bar.frame.height + 18
    }
    write(context.makeImage()!, "4F-bar-from-square-to-full")
    drawFilm(contents, picked: chartPicture, over: codePicture)
    drawCarry(contents.recording!.small!)
}
