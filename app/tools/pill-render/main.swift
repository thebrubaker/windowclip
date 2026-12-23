// Renders the real PillView states to PNGs offscreen with ImageRenderer: no
// window, no app, no screen capture. Usage: pill-render <out-dir>

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// SessionSource lives in SessionController.swift, which drags in the whole app.
enum SessionSource: Equatable {
    case human
    case agent(label: String)
    var isAgent: Bool { self != .human }
    var label: String? {
        if case let .agent(label) = self { return label }
        return nil
    }
}

let scale: CGFloat = 2

@MainActor func mic(_ status: PillMic.Status, name: String? = "USB MIC/INPUT Adapter", levels: [Double] = []) -> PillMic {
    let mic = PillMic()
    mic.deviceName = name
    mic.status = status
    for level in levels { mic.push(dBFS: level) }
    return mic
}

struct Shot {
    let slug: String
    let title: String
    let view: PillView
}

@MainActor func shots() -> [Shot] {
    let speaking: [Double] = [-64, -58, -47, -41, -38, -44, -52, -40, -36, -39, -46, -55, -43, -37, -41]
    let quiet: [Double] = [-50, -57, -63, -66, -65, -67, -66, -64, -66, -67, -65, -66, -66, -64, -66]
    return [
        Shot(slug: "1-today", title: "Today: quick take, no meter",
             view: PillView(state: .recording(elapsed: 12), showsEscapeHint: false, freezeAnimation: true)),
        Shot(slug: "2-speaking", title: "Speaking",
             view: PillView(state: .recording(elapsed: 12), showsEscapeHint: false, freezeAnimation: true,
                            mic: mic(.live, levels: speaking))),
        Shot(slug: "3-quiet", title: "Quiet between words (room at -66 dBFS)",
             view: PillView(state: .recording(elapsed: 14), showsEscapeHint: false, freezeAnimation: true,
                            mic: mic(.live, levels: quiet))),
        Shot(slug: "4-silent", title: "Silent: below -80 dBFS for 3 s (amber)",
             view: PillView(state: .recording(elapsed: 31), showsEscapeHint: false, freezeAnimation: true,
                            mic: mic(.silent, levels: Array(repeating: -120, count: 15)))),
        Shot(slug: "5-no-mic", title: "No mic: recorder opened none (red)",
             view: PillView(state: .recording(elapsed: 3), showsEscapeHint: false, freezeAnimation: true,
                            mic: mic(.none(reason: "Cannot use USB MIC/INPUT Adapter"), name: nil))),
        Shot(slug: "6-mic-lost", title: "Mic lost mid-take (red)",
             view: PillView(state: .recording(elapsed: 47), showsEscapeHint: false, freezeAnimation: true,
                            mic: mic(.lost(reason: "USB MIC/INPUT Adapter disconnected")))),
        Shot(slug: "7-esc-once", title: "After one Esc: a second within 1.5 s cancels",
             view: PillView(state: .recording(elapsed: 12), showsEscapeHint: false, freezeAnimation: true,
                            mic: mic(.live, levels: speaking), escapeArmed: true)),
    ]
}

struct Backdrop: View {
    let dark: Bool
    var body: some View {
        dark
            ? LinearGradient(colors: [Color(white: 0.16), Color(white: 0.26)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [Color(white: 0.97), Color(white: 0.90)], startPoint: .top, endPoint: .bottom)
    }
}

struct OnBackdrop: View {
    let pill: PillView
    let dark: Bool
    var body: some View {
        pill.background(Backdrop(dark: dark))
    }
}

struct Sheet: View {
    let shots: [Shot]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(shots, id: \.slug) { shot in
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(shot.slug)  \(shot.title)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(white: 0.85))
                        .padding(.leading, 4)
                    HStack(alignment: .top, spacing: 12) {
                        OnBackdrop(pill: shot.view, dark: true)
                        OnBackdrop(pill: shot.view, dark: false)
                    }
                }
            }
        }
        .padding(20)
        .background(Color(white: 0.08))
    }
}

@MainActor func write(_ view: some View, to url: URL) throws {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    guard let image = renderer.cgImage,
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw NSError(domain: "pill-render", code: 1, userInfo: [NSLocalizedDescriptionKey: "render failed: \(url.lastPathComponent)"]) }
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "pill-render", code: 2, userInfo: [NSLocalizedDescriptionKey: "write failed: \(url.path)"])
    }
    print("\(url.path)  \(image.width)x\(image.height)")
}

// MARK: - State sheets: one image per group of states, a few pills each, sized
// to read in a half-screen pane. Rendered through an offscreen NSHostingView in
// the pill panel's dark appearance, because ImageRenderer can't draw the AppKit
// spinner the Transcribing state uses.

@MainActor func hosted(_ view: some View, dark: Bool) -> NSImage {
    let host = NSHostingView(rootView: view.background(Backdrop(dark: dark)))
    host.appearance = NSAppearance(named: .darkAqua)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    host.layoutSubtreeIfNeeded()
    let size = host.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    let image = NSImage(size: size)
    image.addRepresentation(rep)
    return image
}

struct StateTile {
    let title: String
    let dark: NSImage
    let light: NSImage
    @MainActor init(_ title: String, _ view: PillView) {
        self.title = title
        dark = hosted(view, dark: true)
        light = hosted(view, dark: false)
    }
}

struct GroupSheet: View {
    let heading: String
    let tiles: [StateTile]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(white: 0.92))
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                VStack(alignment: .leading, spacing: 2) {
                    Text(tile.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(white: 0.75))
                    Image(nsImage: tile.dark)
                    Image(nsImage: tile.light)
                }
            }
            Text("The faint tick just outside each end of the capsule is drawn by this offscreen renderer; the ImageRenderer sheets (30A) have none.")
                .font(.system(size: 11))
                .foregroundStyle(Color(white: 0.55))
                .frame(width: 300, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color(white: 0.08))
    }
}

let home = FileManager.default.homeDirectoryForCurrentUser
let take = home.appendingPathComponent("Windowclip/2026-12-07/feedback-2026-12-07-134032.mp4")
let plainTake = home.appendingPathComponent("Desktop/recording-2026-12-07-134032.mp4")
let takeLength: TimeInterval = 92.77
let speakingLevels: [Double] = [-64, -58, -47, -41, -38, -44, -52, -40, -36, -39, -46, -55, -43, -37, -41]
let quietLevels: [Double] = [-50, -57, -63, -66, -65, -67, -66, -64, -66, -67, -65, -66, -66, -64, -66]

@MainActor func labelled(_ mic: PillMic, _ label: String) -> PillMic {
    mic.label = label
    return mic
}

@MainActor func unlabelled(_ mic: PillMic) -> PillMic {
    mic.showsLabel = false
    return mic
}

@MainActor func pill(_ state: PillState, mic: PillMic? = nil, escArmed: Bool = false) -> PillView {
    PillView(state: state, showsEscapeHint: false, freezeAnimation: true, mic: mic, escapeArmed: escArmed)
}

@MainActor func after(_ status: String, done: Bool = true, escArmed: Bool = false) -> PillView {
    pill(.finishing(url: take, duration: takeLength, status: status, done: done), escArmed: escArmed)
}

@MainActor func groups(_ code: String) -> [(String, GroupSheet)] {
    [
        ("\(code)M-mic", GroupSheet(heading: "\(code)M  Which mic", tiles: [
            StateTile("1  Starting, MV7 from the mic list", pill(.starting, mic: labelled(mic(.waiting, name: nil), "MV7"))),
            StateTile("2  Recording, MV7", pill(.recording(elapsed: 12), mic: labelled(mic(.live, name: "Shure MV7", levels: speakingLevels), "MV7"))),
            StateTile("3  Recording, no list: the device's name, cut", pill(.recording(elapsed: 12), mic: mic(.live, name: "Joel’s AirPods Pro", levels: speakingLevels))),
            StateTile("4  Quick take refused: none of the list connected", pill(.noMic(wanted: ["MV7", "Lav"]))),
            StateTile("5  Window take, none of the list connected", pill(.recording(elapsed: 3), mic: unlabelled(mic(.none(reason: "MV7 and Lav not connected"), name: nil)))),
        ])),
        ("\(code)A-recording", GroupSheet(heading: "\(code)A  Recording", tiles: [
            StateTile("1  Speaking", pill(.recording(elapsed: 12), mic: mic(.live, levels: speakingLevels))),
            StateTile("2  Quiet between words", pill(.recording(elapsed: 14), mic: mic(.live, levels: quietLevels))),
            StateTile("3  After one Esc: a second within 1.5 s throws the take away",
                      pill(.recording(elapsed: 12), mic: mic(.live, levels: speakingLevels), escArmed: true)),
        ])),
        ("\(code)B-mic-warnings", GroupSheet(heading: "\(code)B  Mic warnings", tiles: [
            StateTile("1  No sound: below -80 dBFS for 3 s", pill(.recording(elapsed: 31), mic: mic(.silent))),
            StateTile("2  No mic: none could be opened", pill(.recording(elapsed: 3), mic: mic(.none(reason: "Cannot use USB MIC/INPUT Adapter"), name: nil))),
            StateTile("3  Mic lost mid-take", pill(.recording(elapsed: 47), mic: mic(.lost(reason: "USB MIC/INPUT Adapter disconnected")))),
        ])),
        ("\(code)C-transcribing", GroupSheet(heading: "\(code)C  After Stop: transcribing", tiles: [
            StateTile("1  Transcribing", after("Transcribing…", done: false)),
            StateTile("2  After one Esc while transcribing", after("Transcribing…", done: false, escArmed: true)),
            StateTile("3  Pasted into the app in front", after("Pasted")),
        ])),
        ("\(code)D-results", GroupSheet(heading: "\(code)D  After Stop: the other results", tiles: [
            StateTile("1  Copied (also a take with no after-stop command)", after("Copied")),
            StateTile("2  Sent to Assistant: the command delivered the text itself", after("Sent to Assistant")),
            StateTile("3  Copied path only: the command failed", after(PillView.pathOnlyStatus)),
        ])),
        ("\(code)E-plain-take", GroupSheet(heading: "\(code)E  A plain (not quick) take", tiles: [
            StateTile("1  Saved", pill(.saved(url: plainTake, duration: 42))),
            StateTile("2  Saved, pointer on the filename", PillView(state: .saved(url: plainTake, duration: 42), showsEscapeHint: false, freezeAnimation: true, forceHover: true)),
        ])),
    ]
}

let args = CommandLine.arguments
guard args.count == 2 || (args.count == 4 && args[2] == "states") else {
    FileHandle.standardError.write(Data("usage: pill-render <out-dir> [states <code>]\n".utf8))
    exit(64)
}
let out = URL(fileURLWithPath: args[1], isDirectory: true)
do {
    try MainActor.assumeIsolated {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        if args.count == 4 {
            for (name, sheet) in groups(args[3]) {
                try write(sheet, to: out.appendingPathComponent("\(name).png"))
            }
            return
        }
        let all = shots()
        for shot in all {
            try write(OnBackdrop(pill: shot.view, dark: true), to: out.appendingPathComponent("\(shot.slug).png"))
        }
        try write(Sheet(shots: all), to: out.appendingPathComponent("sheet.png"))
    }
} catch {
    FileHandle.standardError.write(Data("pill-render: \(error.localizedDescription)\n".utf8))
    exit(1)
}
