import CoreGraphics
import CoreMedia
import Foundation

// The events sidecar (RECORDER_EVENTS=1, display takes only): `<stem>.events.jsonl`
// beside the video, Windowclip events v1 (docs/windowclip-events.schema.json).
// The cursor is polled here; clicks and scrolls arrive on stdin from the app's
// global monitor, one line each (app/Sources/EventForwarder.swift). Everything is
// on the host clock, and t=0 is the first written frame's presentation time.

let eventsRequested = ProcessInfo.processInfo.environment["RECORDER_EVENTS"] == "1"
let POINTER_HZ = 60.0
let SCROLL_GAP_S = 0.25
let DRAG_POINTS = 4.0

func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

/// Test seam: `synthetic:<W>x<H>` is a display of W×H points whose pointer
/// follows `syntheticPointerPath`, in place of the real one.
let syntheticPointerBounds: CGSize? = {
    guard let raw = ProcessInfo.processInfo.environment["RECORDER_POINTER_SOURCE"], !raw.isEmpty else { return nil }
    let parts = raw.hasPrefix("synthetic:") ? raw.dropFirst("synthetic:".count).split(separator: "x") : []
    guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w >= 64, h >= 64 else {
        writeDiagnostic(Data("recorder: RECORDER_POINTER_SOURCE must be synthetic:<W>x<H> (points)\n".utf8))
        exit(64)
    }
    return CGSize(width: w, height: h)
}()

/// The synthetic pointer in video pixels, `seconds` after `syntheticEpoch`: a
/// circle clear of the barcode rows, once round every 3 s.
func syntheticPointerPath(_ seconds: Double, width: Int, height: Int) -> CGPoint {
    let r = Double(min(width, height)) * 0.3
    let a = seconds * 2 * .pi / 3
    return CGPoint(x: Double(width) / 2 + r * cos(a), y: Double(height) * 0.55 + r * sin(a))
}

struct PointerGeometry {
    /// The display in global points, top-left origin (CGDisplayBounds).
    let bounds: CGRect
    let videoW: Int
    let videoH: Int
    /// Backing pixels per point, reported only.
    let scale: Double

    func video(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - bounds.minX) * Double(videoW) / bounds.width,
                y: (p.y - bounds.minY) * Double(videoH) / bounds.height)
    }

    func points(fromVideo v: CGPoint) -> CGPoint {
        CGPoint(x: bounds.minX + v.x * bounds.width / Double(videoW),
                y: bounds.minY + v.y * bounds.height / Double(videoH))
    }
}

func eventsSidecarPath(for outputPath: String) -> String {
    URL(fileURLWithPath: outputPath).deletingPathExtension().appendingPathExtension("events.jsonl").path
}

/// Collects the take's pointer, clicks and scrolls in memory and writes the
/// sidecar once the video is saved: hidden first, then renamed beside it.
final class EventLog {
    private let geometry: PointerGeometry
    private let displayID: CGDirectDisplayID
    private let pointer: () -> CGPoint?
    private let queue = DispatchQueue(label: "windowclip.recorder.events")
    private var timer: DispatchSourceTimer?

    private var t0: Double?
    private var lastFrame: Double?
    private var lastPoint: CGPoint?
    private var moves: [(t: Double, x: Double, y: Double, inside: Bool)] = []
    private var buttons: [(t: Double, down: Bool, x: Double, y: Double, button: String, clicks: Int, inside: Bool, point: CGPoint)] = []
    private var scrolls: [(t: Double, x: Double, y: Double, inside: Bool)] = []
    private var lags: [Double] = []
    private var unreadable = 0
    /// The timestamp field of the last line kept per `down <button>`, `up <button>` and `scroll`.
    private var lastStamp: [String: Substring] = [:]
    private var repeated = 0

    init(geometry: PointerGeometry, displayID: CGDirectDisplayID, pointer: @escaping () -> CGPoint?) {
        self.geometry = geometry
        self.displayID = displayID
        self.pointer = pointer
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / POINTER_HZ, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.poll() }
        self.timer = timer
        timer.resume()
        if isatty(STDIN_FILENO) == 0 { readInput() }
    }

    /// The first written frame: t=0.
    func sessionStarted(at pts: Double) {
        queue.async {
            self.t0 = pts
            self.lastFrame = pts
            if let p = self.lastPoint { self.addMove(at: 0, p) }
        }
    }

    func frameWritten(at pts: Double) {
        queue.async { self.lastFrame = pts }
    }

    private func poll() {
        guard let p = pointer() else { return }
        let host = hostSeconds()
        guard let t0, host >= t0 else { lastPoint = p; return }
        addMove(at: host - t0, p)
    }

    private func addMove(at t: Double, _ p: CGPoint) {
        let v = geometry.video(p)
        let x = (v.x * 10).rounded() / 10, y = (v.y * 10).rounded() / 10
        if let last = moves.last, last.x == x, last.y == y { return }
        moves.append((t, x, y, geometry.bounds.contains(p)))
    }

    private func readInput() {
        let thread = Thread { [weak self] in
            var pending = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(STDIN_FILENO, &chunk, chunk.count)
                if n <= 0 { return }
                let received = hostSeconds()
                pending.append(contentsOf: chunk[0..<n])
                while let newline = pending.firstIndex(of: 0x0A) {
                    let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    self?.queue.async { self?.ingest(line, received: received) }
                }
            }
        }
        thread.name = "windowclip.recorder.events.stdin"
        thread.start()
    }

    /// `down <ts> <x> <y> <button> <clicks>`, `up <ts> <x> <y> <button>`, `scroll <ts> <x> <y>`.
    func ingest(_ line: String, received: Double) {
        let f = line.split(separator: " ")
        guard f.count >= 4, let ts = Double(f[1]), let px = Double(f[2]), let py = Double(f[3]) else {
            unreadable += 1
            return
        }
        lags.append(received - ts)
        guard let t0, ts >= t0 else { return }
        let t = ts - t0
        let p = CGPoint(x: px, y: py)
        let v = geometry.video(p)
        let inside = geometry.bounds.contains(p)
        let key = f.count >= 5 ? "\(f[0]) \(f[4])" : String(f[0])
        if lastStamp[key] == f[1] {
            repeated += 1
            return
        }
        lastStamp[key] = f[1]
        switch (f[0], f.count) {
        case ("down", 6):
            buttons.append((t, true, v.x, v.y, String(f[4]), Int(f[5]) ?? 1, inside, p))
        case ("up", 5):
            buttons.append((t, false, v.x, v.y, String(f[4]), 0, inside, p))
        case ("scroll", 4):
            scrolls.append((t, v.x, v.y, inside))
        default:
            unreadable += 1
        }
    }

    /// Stops polling and writes `<stem>.events.jsonl` beside the saved video.
    func finish(outputPath: String, pid: pid_t) {
        let lines: [String]? = queue.sync {
            timer?.cancel()
            timer = nil
            guard let t0, let lastFrame else { return nil }
            return render(t0: t0, end: lastFrame - t0, videoFile: URL(fileURLWithPath: outputPath).lastPathComponent)
        }
        guard let lines else { return }
        let final = eventsSidecarPath(for: outputPath)
        let partial = (final as NSString).deletingLastPathComponent + "/."
            + URL(fileURLWithPath: outputPath).deletingPathExtension().lastPathComponent + ".partial-\(pid).events.jsonl"
        let body = Data((lines.joined(separator: "\n") + "\n").utf8)
        guard FileManager.default.createFile(atPath: partial, contents: body) else {
            writeDiagnostic(Data("recorder: events: could not write \(partial); the take has no sidecar\n".utf8))
            return
        }
        guard rename(partial, final) == 0 else {
            writeDiagnostic(Data("recorder: events: could not move the sidecar into place: \(String(cString: strerror(errno)))\n".utf8))
            try? FileManager.default.removeItem(atPath: partial)
            return
        }
        writeDiagnostic(Data("recorder: events: \(summary) → \(final)\n".utf8))
    }

    private var summary = ""

    private func render(t0: Double, end: Double, videoFile: String) -> [String] {
        func n1(_ v: Double) -> String { String(format: "%.1f", v) }
        func n3(_ v: Double) -> String { String(format: "%.3f", v) }
        var out: [String] = []
        out.append(header(t0: t0, videoFile: videoFile))

        let kept = moves.filter { $0.t <= end }
        for m in kept {
            out.append(#"{"kind":"move","t":\#(n3(m.t)),"x":\#(n1(m.x)),"y":\#(n1(m.y)),"in":\#(m.inside)}"#)
        }

        var downs: [String: (t: Double, point: CGPoint, x: Double, y: Double)] = [:]
        var clicks = 0
        var records: [(t: Double, line: String)] = []
        for b in buttons where b.t <= end {
            if b.down {
                downs[b.button] = (b.t, b.point, b.x, b.y)
                clicks += 1
                records.append((b.t, #"{"kind":"down","t":\#(n3(b.t)),"x":\#(n1(b.x)),"y":\#(n1(b.y)),"button":"\#(b.button)","n":\#(max(1, b.clicks)),"in":\#(b.inside)}"#))
            } else {
                var line = #"{"kind":"up","t":\#(n3(b.t)),"x":\#(n1(b.x)),"y":\#(n1(b.y)),"button":"\#(b.button)","in":\#(b.inside)"#
                if let d = downs.removeValue(forKey: b.button) {
                    let dragged = hypot(b.point.x - d.point.x, b.point.y - d.point.y) > DRAG_POINTS
                    line += #","dragged":\#(dragged)"#
                    if dragged { line += #","fromX":\#(n1(d.x)),"fromY":\#(n1(d.y))"# }
                }
                records.append((b.t, line + "}"))
            }
        }

        var bursts = 0
        var i = 0
        let keptScrolls = scrolls.filter { $0.t <= end }
        while i < keptScrolls.count {
            var j = i
            while j + 1 < keptScrolls.count, keptScrolls[j + 1].t - keptScrolls[j].t <= SCROLL_GAP_S { j += 1 }
            let s = keptScrolls[i]
            records.append((s.t, #"{"kind":"scroll","t":\#(n3(s.t)),"dur":\#(n3(keptScrolls[j].t - s.t)),"n":\#(j - i + 1),"x":\#(n1(s.x)),"y":\#(n1(s.y)),"in":\#(s.inside)}"#))
            bursts += 1
            i = j + 1
        }
        out += records.sorted { $0.t < $1.t }.map(\.line)
        out.append(#"{"kind":"end","t":\#(n3(end)),"reason":"stopped","records":\#(out.count + 1)}"#)

        let sorted = lags.sorted()
        let lag = sorted.isEmpty ? "no input lines" : String(format: "input lag ms min %.1f median %.1f max %.1f",
                                                              sorted[0] * 1000, sorted[sorted.count / 2] * 1000, sorted[sorted.count - 1] * 1000)
        let clockOff = !sorted.isEmpty && (sorted[sorted.count / 2] < -0.005 || sorted[sorted.count / 2] > 2)
        summary = "\(kept.count) moves, \(clicks) downs, \(bursts) scroll bursts; \(lag)"
            + (clockOff ? " (CLOCK MISMATCH: input times are not on the host clock)" : "")
            + (unreadable > 0 ? "; \(unreadable) unreadable input lines" : "")
            + (repeated > 0 ? "; \(repeated) repeated input lines dropped" : "")
        return out
    }

    private func header(t0: Double, videoFile: String) -> String {
        let wallAtT0 = Date(timeIntervalSinceNow: t0 - hostSeconds())
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        iso.timeZone = .current
        let b = geometry.bounds
        func rect(_ r: CGRect) -> [String: Double] { ["x": r.minX, "y": r.minY, "w": r.width, "h": r.height] }
        let header: [String: Any] = [
            "kind": "header", "schema": "windowclip-events", "version": 1, "coords": "video",
            "video": ["file": videoFile, "width": geometry.videoW, "height": geometry.videoH, "variableFrameRate": true],
            "clock": ["source": "host", "t0HostSeconds": t0],
            "startedAt": iso.string(from: wallAtT0),
            "timeZone": TimeZone.current.identifier,
            "utcOffsetSeconds": TimeZone.current.secondsFromGMT(for: wallAtT0),
            "target": ["type": "display", "displayId": Int(displayID), "bounds": rect(b)],
            "display": ["id": Int(displayID), "bounds": rect(b), "scale": geometry.scale],
            "contentRect": ["x": 0, "y": 0, "w": geometry.videoW, "h": geometry.videoH],
            "pointsToVideo": Double(geometry.videoW) / b.width,
            "capabilities": [
                "cursorHz": POINTER_HZ, "buttons": "events", "scroll": "count", "keys": "none", "chords": "none",
                "windowUnderCursor": false, "markers": false, "uiElement": false,
            ] as [String: Any],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
