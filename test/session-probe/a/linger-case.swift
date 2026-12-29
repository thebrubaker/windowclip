import Foundation

/// How long a saved pill stays, with every session here waiting at once. A plain take's waits
/// for whoever is at it, and goes when what it held is taken. A quick take's never does either.
@MainActor func lingerCases(_ w: CapturableWindow, scratch: String) {
    @MainActor final class Take {
        let pill = PillController(), s: SessionController, name: String
        /// Seconds from saved to each phase after it.
        var phases: [(String, TimeInterval)] = []
        private var last = ""
        init(_ name: String) { self.name = name; s = SessionController(pill: pill) }
        func look(_ now: TimeInterval) {
            let phase = s.describe(s.phase)
            if phase != last { phases.append((phase, now)); last = phase }
        }
        func went(_ phase: String, from: TimeInterval, to: TimeInterval) -> Bool {
            phases.dropFirst().first.map { $0.0 == phase && $0.1 >= from && $0.1 <= to } ?? false
        }
        var seen: String { phases.map { "\($0.0) \(String(format: "%.2f", $0.1))" }.joined(separator: ", ") }
    }
    let alone = Take("alone"), held = Take("held"), taken = Take("taken"), missed = Take("missed"), again = Take("again")
    let quick = Take("quick"), hovered = Take("hovered")
    let plain = [alone, held, taken, missed, again], all = plain + [quick, hovered]

    for take in plain { take.s.toggle(); pick(take.s, w) }
    pump(3.4)
    var sinks: [QuickSink] = []
    for take in [quick, hovered] {
        let folder = "\(scratch)/linger-\(take.name)"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let command = standInCommand(folder)
        sinks.append(quickSetup(take.s, scratch: folder) { command })
        take.s.quickToggle()
    }
    pump(0.3)
    // The stub's pill says no for a quick take, as the app's does.
    for take in [held, quick] { take.pill.heldUp = true }
    for take in plain { take.s.toggle() }
    for take in [quick, hovered] { take.s.quickToggle() }

    var steps: [(TimeInterval, () -> Void)] = [
        (1, { taken.pill.onLetGo(true) }),
        (1, { again.s.toggle() }),
        (1.2, { again.pill.onLetGo(false) }),
        (1.2, { again.pill.onLetGo(true) }),
        (1.5, { hovered.pill.onHoverChanged(true) }),
        (3, { missed.pill.onLetGo(false) }),
        (5, { held.pill.heldUp = false }),
        (5.5, { hovered.pill.onHoverChanged(false) }),
    ]
    let start = Date()
    while true {
        let now = Date().timeIntervalSince(start)
        if now > 10 { break }
        while let next = steps.first, next.0 <= now { steps.removeFirst(); next.1() }
        pump(0.01)
        for take in all { take.look(now) }
    }

    check("a quick take's pill goes 4 s after its text is copied, whoever is at it", quick.went("idle", from: 4, to: 4.9), quick.seen)
    check("one the pointer came to goes 4 s after it leaves", hovered.went("idle", from: 9.4, to: 9.8), hovered.seen)
    check("each copied once, showing what it always has", sinks.allSatisfy { $0.order == ["copy"] }
              && [quick, hovered].allSatisfy { $0.pill.states == ["starting", "recording", "finishing:Transcribing…", "done:Copied"] },
          "\(sinks.map(\.order)) \(quick.pill.states)")
    check("a plain take's goes 4 s after it is saved", alone.went("idle", from: 3.9, to: 4.4), alone.seen)
    check("one that is held up stays, and goes within 4 s of being left", held.went("idle", from: 7.8, to: 8.5), held.seen)
    check("one whose recording was taken goes at once", taken.went("idle", from: 0.9, to: 1.2), taken.seen)
    check("one whose recording came back has its 4 s again", missed.went("idle", from: 6.9, to: 7.4), missed.seen)
    check("the end of a drag does nothing to choosing that began meanwhile", again.phases.map(\.0) == ["saved", "picking"], again.seen)
}
