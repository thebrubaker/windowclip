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

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: pill-render <out-dir>\n".utf8))
    exit(64)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
do {
    try MainActor.assumeIsolated {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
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
