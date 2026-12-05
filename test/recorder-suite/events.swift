import AVFoundation
import CoreMedia
import Foundation

// The events sidecar (RECORDER_EVENTS=1). The synthetic display is 1512x982
// points recorded at 1920x1246, so a points/pixels mix-up shows; the synthetic
// pointer circles and is drawn into each frame as a white square, so the file's
// frames and the sidecar's positions can be held against each other.

let eventsPoints = (w: 1512.0, h: 982.0)
let eventsVideo = (w: 1920, h: 1246)

func hostNow() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

func sidecarRecords(_ path: String) -> [[String: Any]]? {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    return text.split(separator: "\n").compactMap {
        (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
    }
}

func num(_ r: [String: Any], _ key: String) -> Double { (r[key] as? NSNumber)?.doubleValue ?? .nan }

/// Where the white square is in the file's frame at `t`, and that frame's own time.
func markerAt(_ path: String, _ t: Double) -> (time: Double, x: Double, y: Double)? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let sem = DispatchSemaphore(value: 0)
    var image: CGImage?
    var actual = CMTime.invalid
    generator.generateCGImageAsynchronously(for: CMTime(seconds: t, preferredTimescale: 600)) { img, time, _ in
        image = img; actual = time; sem.signal()
    }
    sem.wait()
    guard let image else { return nil }
    let w = image.width, h = image.height
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sx = 0.0, sy = 0.0, n = 0.0
    for y in 100..<h {
        for x in 0..<w {
            let i = (y * w + x) * 4
            if pixels[i] > 215 && pixels[i + 1] > 215 && pixels[i + 2] > 215 { sx += Double(x); sy += Double(y); n += 1 }
        }
    }
    guard n > 100 else { return nil }
    return (actual.seconds, sx / n + 0.5, sy / n + 0.5)
}

/// The sidecar's cursor at `t`, between the two moves around it.
func sidecarPosition(_ moves: [[String: Any]], _ t: Double) -> (x: Double, y: Double)? {
    guard let i = moves.lastIndex(where: { num($0, "t") <= t }) else { return nil }
    let a = moves[i]
    guard i + 1 < moves.count else { return (num(a, "x"), num(a, "y")) }
    let b = moves[i + 1]
    let f = (t - num(a, "t")) / (num(b, "t") - num(a, "t"))
    return (num(a, "x") + f * (num(b, "x") - num(a, "x")), num(a, "y") + f * (num(b, "y") - num(a, "y")))
}

func eventsTake(_ name: String, target: String = "display:main", duration: Double, handshake: Bool = false,
                events: Bool = true, input: Bool = true, viaParent: Bool = false) throws -> Take {
    var env = ["RECORDER_POINTER_SOURCE": "synthetic:\(Int(eventsPoints.w))x\(Int(eventsPoints.h))"]
    if events { env["RECORDER_EVENTS"] = "1" }
    let source = target.hasPrefix("display") ? "synthetic:\(eventsVideo.w)x\(eventsVideo.h)" : "synthetic"
    return try Take(name, target: target, duration: duration, source: source, handshake: handshake, env: env,
                    viaParent: viaParent, input: input)
}

func eventsSidecar() throws {
    print("events sidecar")
    let t = try eventsTake("events", duration: 4)
    let at = { (x: Double, y: Double) in String(format: "%.2f %.2f", x, y) }
    Thread.sleep(forTimeInterval: 1.0)
    t.send("down \(hostNow()) \(at(100, 200)) left 1")
    t.send("up \(hostNow()) \(at(100, 200)) left")
    Thread.sleep(forTimeInterval: 0.2)
    let now = hostNow()
    t.send("scroll \(now) \(at(700, 500))")
    t.send("down \(now - 0.4) \(at(300, 300)) right 1")
    t.send("up \(now - 0.35) \(at(300, 300)) right")
    t.send("hello")
    Thread.sleep(forTimeInterval: 0.3)
    for n in [1, 2] {
        t.send("down \(hostNow()) \(at(400, 400)) left \(n)")
        Thread.sleep(forTimeInterval: 0.05)
        t.send("up \(hostNow()) \(at(400, 400)) left")
        Thread.sleep(forTimeInterval: 0.05)
    }
    t.send("down \(hostNow()) \(at(500, 600)) left 1")
    Thread.sleep(forTimeInterval: 0.2)
    t.send("up \(hostNow()) \(at(600, 600)) left")
    Thread.sleep(forTimeInterval: 0.2)
    let repeatedDown = "down \(hostNow()) \(at(900, 700)) left 1"
    t.send(repeatedDown)
    t.send(repeatedDown)
    Thread.sleep(forTimeInterval: 0.05)
    t.send("up \(hostNow()) \(at(900, 700)) left")
    Thread.sleep(forTimeInterval: 0.4)
    var scrollSent: [Double] = []
    for i in 0..<8 {
        let stamp = hostNow()
        scrollSent.append(stamp)
        let line = "scroll \(stamp) \(at(800, 500))"
        t.send(line)
        if i == 3 { t.send(line) }
        Thread.sleep(forTimeInterval: 0.02)
    }
    let status = t.finish(timeout: 20)
    let sidecar = "\(t.dir)/take.events.jsonl"
    guard status == 0, let records = sidecarRecords(sidecar) else {
        return check("a display take with RECORDER_EVENTS writes take.events.jsonl", false,
                     "\(describe(status)), sidecar \(fm.fileExists(atPath: sidecar) ? "unreadable" : "missing"), files \((try? fm.contentsOfDirectory(atPath: t.dir)) ?? [])")
    }
    let lineCount = ((try? String(contentsOfFile: sidecar, encoding: .utf8)) ?? "").split(separator: "\n").count
    check("a display take with RECORDER_EVENTS writes take.events.jsonl, and no partial is left", t.leftovers().isEmpty,
          "\(lineCount) lines, leftovers \(t.leftovers())")

    let header = records.first ?? [:]
    let video = header["video"] as? [String: Any] ?? [:]
    let caps = header["capabilities"] as? [String: Any] ?? [:]
    let headerOK = header["kind"] as? String == "header" && header["schema"] as? String == "windowclip-events"
        && (header["version"] as? Int) == 1 && header["coords"] as? String == "video"
        && video["file"] as? String == "take.mp4" && (video["width"] as? Int) == eventsVideo.w && (video["height"] as? Int) == eventsVideo.h
        && abs(num(header, "pointsToVideo") - Double(eventsVideo.w) / eventsPoints.w) < 1e-6
        && caps["buttons"] as? String == "events" && caps["scroll"] as? String == "count" && caps["keys"] as? String == "none"
    check("header: windowclip-events v1 in video pixels, 1920x1246 from 1512 points, no keys",
          headerOK, "video \(video["width"] ?? "-")x\(video["height"] ?? "-") \(video["file"] ?? "-"), pointsToVideo \(num(header, "pointsToVideo")), capabilities \(caps)")

    let end = records.last ?? [:]
    let d = videoDuration(t.output) ?? -1
    check("the last line is end, counting every line, at the video's length",
          end["kind"] as? String == "end" && (end["records"] as? Int) == lineCount && abs(num(end, "t") - d) < 0.1,
          "end t \(num(end, "t")) records \(end["records"] ?? "-") lines \(lineCount), video \(String(format: "%.3f", d)) s")

    let moves = records.filter { $0["kind"] as? String == "move" }
    let times = moves.map { num($0, "t") }
    check("moves start at t=0 and run in order through the take",
          times.first == 0 && zip(times, times.dropFirst()).allSatisfy { $0 <= $1 } && moves.count > 100 && (times.last ?? 0) <= num(end, "t"),
          "\(moves.count) moves, \(times.first ?? -1) to \(times.last ?? -1) s")

    var worst = 0.0
    var seen: [String] = []
    for want in [0.3, 0.8, 1.4, 2.1, 2.9, 3.6] {
        guard let m = markerAt(t.output, want), let s = sidecarPosition(moves, m.time) else { seen.append("\(want): none"); worst = .infinity; continue }
        let off = hypot(m.x - s.x, m.y - s.y)
        worst = max(worst, off)
        seen.append(String(format: "%.2f s: frame (%.0f, %.0f) sidecar (%.0f, %.0f)", m.time, m.x, m.y, s.x, s.y))
    }
    check("the sidecar's cursor sits on the square drawn in the file's frames, within 12 px", worst <= 12,
          String(format: "worst %.1f px; ", worst) + seen.joined(separator: "; "))

    let downs = records.filter { $0["kind"] as? String == "down" }
    let ups = records.filter { $0["kind"] as? String == "up" }
    let first = downs.first { $0["button"] as? String == "left" } ?? [:]
    let k = Double(eventsVideo.w) / eventsPoints.w, ky = Double(eventsVideo.h) / eventsPoints.h
    check("a click at (100, 200) points lands at video (127.0, 253.8)",
          abs(num(first, "x") - 100 * k) < 0.06 && abs(num(first, "y") - 200 * ky) < 0.06 && first["button"] as? String == "left",
          "\(first)")
    let scrolls = records.filter { $0["kind"] as? String == "scroll" }
    let right = downs.first { $0["button"] as? String == "right" } ?? [:]
    let reference = scrolls.first ?? [:]
    check("a click is placed at its own time, not when the line arrived (0.4 s back-dated)",
          abs((num(reference, "t") - num(right, "t")) - 0.4) < 0.002,
          String(format: "scroll at %.3f, back-dated right down at %.3f", num(reference, "t"), num(right, "t")))
    check("a double click carries n 2", downs.contains { ($0["n"] as? Int) == 2 }, "downs n: \(downs.map { $0["n"] ?? "-" })")
    let drag = ups.first { ($0["dragged"] as? Bool) == true }
    check("a press moved 100 points before release is one drag, from where it went down",
          ups.filter { ($0["dragged"] as? Bool) == true }.count == 1 && abs(num(drag ?? [:], "fromX") - 500 * k) < 0.06,
          "ups: \(ups.map { "\($0["dragged"] ?? "-")" })")
    let sentSpan = (scrollSent.last ?? 0) - (scrollSent.first ?? 0)
    check("scrolls become bursts with counts: one alone, then eight about 20 ms apart, one of them sent twice",
          scrolls.count == 2 && (scrolls.first?["n"] as? Int) == 1 && (scrolls.last?["n"] as? Int) == 8
            && abs(num(scrolls.last ?? [:], "dur") - sentSpan) < 0.002,
          "\(scrolls.map { "n=\($0["n"] ?? "-") dur=\($0["dur"] ?? "-")" }), sent over \(String(format: "%.3f", sentSpan)) s")
    let repeatedAt = downs.filter { abs(num($0, "x") - 900 * k) < 0.06 && abs(num($0, "y") - 700 * ky) < 0.06 }
    check("a press whose down line arrives twice is one down",
          repeatedAt.count == 1, "\(repeatedAt.count) downs at (900, 700) points")
    let summary = t.stderr.split(separator: "\n").first { $0.contains("recorder: events:") } ?? "none"
    check("the recorder names what it wrote, the line it couldn't read, and the repeats it dropped",
          summary.contains("6 downs") && summary.contains("1 unreadable") && summary.contains("2 repeated input lines dropped")
            && !summary.contains("MISMATCH"), String(summary))
}

func eventsLifecycle() throws {
    print("events sidecar lifecycle")
    func sidecars(_ t: Take) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: t.dir)) ?? []).filter { $0.contains("events") }
    }

    let off = try eventsTake("events-off", duration: 1, events: false)
    let offStatus = off.finish(timeout: 15)
    check("without RECORDER_EVENTS no sidecar is written", offStatus == 0 && sidecars(off).isEmpty,
          "\(describe(offStatus)), \(sidecars(off))")

    let window = try eventsTake("events-window", target: "1", duration: 1)
    let windowStatus = window.finish(timeout: 15)
    check("a window take writes no sidecar, and says so", windowStatus == 0 && sidecars(window).isEmpty
            && window.stderr.contains("window takes write no sidecar"), "\(describe(windowStatus)), \(sidecars(window))")

    let discarded = try eventsTake("events-discard", duration: 0)
    Thread.sleep(forTimeInterval: 1.5)
    discarded.signal(SIGUSR2)
    let discardStatus = discarded.finish(timeout: 15)
    check("a discarded take (SIGUSR2) leaves no sidecar", discardStatus == 2 && sidecars(discarded).isEmpty && discarded.leftovers().isEmpty,
          "\(describe(discardStatus)), \(sidecars(discarded)) leftovers \(discarded.leftovers())")

    let early = try eventsTake("events-early", duration: 0, handshake: true)
    _ = early.waitForLine("windowclip:armed", timeout: 10)
    early.signal(SIGTERM)
    let earlyStatus = early.finish(timeout: 15)
    check("a take stopped before its first frame (exit 3) leaves no sidecar", earlyStatus == 3 && sidecars(early).isEmpty,
          "\(describe(earlyStatus)), \(sidecars(early))")

    let gated = try eventsTake("events-gated", duration: 1, handshake: true)
    _ = gated.waitForLine("windowclip:armed", timeout: 10)
    gated.send("down \(hostNow()) 100.00 100.00 left 1")
    gated.send("up \(hostNow()) 100.00 100.00 left")
    Thread.sleep(forTimeInterval: 0.3)
    gated.signal(SIGUSR1)
    _ = gated.waitForLine("windowclip:capturing", timeout: 5)
    Thread.sleep(forTimeInterval: 0.3)
    gated.send("down \(hostNow() - 5) 100.00 100.00 left 1")
    let gatedStatus = gated.finish(timeout: 15)
    let gatedRecords = sidecarRecords("\(gated.dir)/take.events.jsonl") ?? []
    let earlyClicks = gatedRecords.filter { ["down", "up"].contains($0["kind"] as? String) }.count
    check("clicks from before the first frame stay out, sent during warm-up or arriving late", gatedStatus == 0 && !gatedRecords.isEmpty && earlyClicks == 0,
          "\(describe(gatedStatus)), \(gatedRecords.count) records, \(earlyClicks) clicks")

    let orphan = try eventsTake("events-orphan", duration: 0, input: false, viaParent: true)
    Thread.sleep(forTimeInterval: 1.5)
    let reader = orphan.readerPID
    if reader > 0 { kill(reader, SIGKILL) }
    Thread.sleep(forTimeInterval: 0.2)
    kill(orphan.parentPID, SIGKILL)
    orphan.process.waitUntilExit()
    let gone = orphan.waitGone(timeout: 15)
    let saved = sidecarRecords("\(orphan.dir)/take.events.jsonl")
    check("parent SIGKILL: the take and its sidecar are both saved",
          gone && videoDuration(orphan.output) != nil && (saved?.last?["kind"] as? String) == "end",
          "recorder \(gone ? "exited" : "killed"), sidecar \(saved.map { "\($0.count) records" } ?? "missing")")
}
