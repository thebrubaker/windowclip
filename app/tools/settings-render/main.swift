// Draws the shipping settings window into PNGs without showing it.
// Usage: settings-render <out-dir> [<folder>]

import AppKit

func note(_ message: String) { print(message) }

enum SessionSource: Equatable {
    case human
    case agent(label: String)
    var isAgent: Bool { self != .human }
    var label: String? { if case let .agent(label) = self { label } else { nil } }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// What Backgrounds.swift asks of the rest of the app.
enum AppSupport { static let directory = given ?? madeUp }
enum Recorder {
    static var defaultBackgroundURL: URL? {
        let file = AppSupport.directory.appendingPathComponent("default.jpg")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}

guard [2, 3].contains(CommandLine.arguments.count) else { print("usage: settings-render <out-dir> [<folder>]"); exit(64) }
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let given = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil
let madeUp = FileManager.default.temporaryDirectory.appendingPathComponent("settings-render-\(getpid())")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

func paint(_ i: Int, to path: String) {
    let file = madeUp.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let image = NSImage(size: NSSize(width: 960, height: 540), flipped: false) { all in
        let hue = CGFloat(i) / 8
        NSGradient(starting: NSColor(hue: hue, saturation: 0.7, brightness: 0.35, alpha: 1),
                   ending: NSColor(hue: hue + 0.08, saturation: 0.5, brightness: 0.85, alpha: 1))!.draw(in: all, angle: 70)
        return true
    }
    try! NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .jpeg, properties: [:])!.write(to: file)
}

@MainActor func draw(_ slug: String, _ settings: SettingsController, _ pane: SettingsController.Pane) {
    settings.prepare(pane)
    let deadline = Date().addingTimeInterval(20)
    while !settings.backgrounds.store.all.allSatisfy({ settings.backgrounds.store.pictures(for: $0) != nil }), Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let window = settings.window
    let frame = window.contentView!.superview!
    frame.layoutSubtreeIfNeeded()
    let bounds = frame.bounds
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = bounds.size
    frame.cacheDisplay(in: bounds, to: rep)
    guard !window.isVisible else { print("the window is on screen"); exit(1) }
    let file = out.appendingPathComponent("\(slug).png")
    try! rep.representation(using: .png, properties: [:])!.write(to: file)
    print("\(file.path) \(Int(bounds.width))x\(Int(bounds.height)) pt")
}

/// As it looks in front, though it never is.
let yes: @convention(block) (NSWindow) -> Bool = { _ in true }
for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance"] {
    guard let method = class_getInstanceMethod(NSWindow.self, Selector((name))) else { print("no \(name)"); continue }
    method_setImplementation(method, imp_implementationWithBlock(yes))
}

MainActor.assumeIsolated {
    if given == nil {
        for (i, path) in ["default.jpg", "Backgrounds/Coast/1A-first-light.jpg", "Backgrounds/Coast/1B-low-tide.jpg",
                          "Backgrounds/Town/2A-rooftops.jpg", "Backgrounds/Town/2B-late-tram.jpg", "Backgrounds/Town/2C-market-square.jpg",
                          "Backgrounds/Town/2D-river-steps.jpg", "Backgrounds/Town/2E-lamp-light.jpg"].enumerated() { paint(i, to: path) }
        try! Data(#"{"selected": "Coast/1B-low-tide.jpg"}"#.utf8).write(to: madeUp.appendingPathComponent("background.json"))
    }
    let permissions = SetupModel()
    let settings = SettingsController(store: .shared, permissions: permissions)
    draw("5A-backgrounds", settings, .backgrounds)
    (permissions.screenRecording, permissions.microphone, permissions.accessibility) = (.granted, .granted, .granted)
    draw("5B-status", settings, .status)
    (permissions.screenRecording, permissions.microphone, permissions.accessibility) = (.denied, .needed, .denied)
    draw("5C-status-missing", settings, .status)
    if given == nil { try? FileManager.default.removeItem(at: madeUp) }
}
