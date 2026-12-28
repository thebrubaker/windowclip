import Foundation

let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let holderPath = CommandLine.arguments[2]
// Before anything logs: the log, the support folder and the quick-take home all live in scratch.
AppSupport.rootOverride = scratch.appendingPathComponent("support", isDirectory: true)
Log.directory = scratch.appendingPathComponent("logs", isDirectory: true)
QuickRecordSettings.homeOverride = scratch.appendingPathComponent("unused-home", isDirectory: true)

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("  \(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    if !ok { failures += 1 }
}

let fm = FileManager.default
let now = Date(timeIntervalSince1970: 1_800_000_000)
let hour = 3600.0
let keepDays = 3.0

func exists(_ path: String) -> Bool { fileFacts(path) != nil }
func write(_ path: String, _ text: String) {
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
}

/// A fresh quick-take folder, ledger and Desktop for one case.
struct World {
    let root: URL
    var home: URL { root.appendingPathComponent("Windowclip") }
    var ledger: URL { root.appendingPathComponent("support/quick-takes.jsonl") }
    var desktop: URL { root.appendingPathComponent("Desktop") }

    init(_ name: String) {
        root = scratch.appendingPathComponent(name, isDirectory: true)
        try! fm.createDirectory(at: home, withIntermediateDirectories: true)
        try! fm.createDirectory(at: desktop, withIntermediateDirectories: true)
    }

    struct Take { var video: String; var transcript: String; var events: String }

    /// Video, events sidecar and transcript on disk; with `ledger`, the line the app would write.
    @discardableResult
    func take(_ stem: String, in folder: URL? = nil, day: String = "2027-01-01", savedHoursAgo: Double,
              transcript: String? = "🎙 0:07 words he said", ledger: Bool = true) -> Take {
        let dir = folder ?? home.appendingPathComponent(day)
        let video = dir.appendingPathComponent("\(stem).mp4")
        write(video.path, String(repeating: "v", count: 8192))
        write(eventsSidecarURL(for: video).path, "{\"v\":1}\n")
        let text = transcriptURL(for: video)
        if let transcript { write(text.path, transcript) }
        if ledger {
            QuickRetention.record(KeptTake(video: video, transcript: text, events: eventsSidecarURL(for: video),
                                           savedAt: now.addingTimeInterval(-savedHoursAgo * hour)), ledger: self.ledger)
        }
        return Take(video: video.path, transcript: text.path, events: eventsSidecarURL(for: video).path)
    }

    func prune(scan: () -> Result<OpenFiles, OpenFiles.ScanFailure> = OpenFiles.scan) -> QuickRetention.Summary {
        QuickRetention.prune(now: now, keepDays: keepDays, home: home, ledger: ledger, scan: scan)
    }

    var entries: [QuickLedgerEntry] { QuickRetention.readLedger(ledger).entries }
}

/// Starts the holder on a file and waits until it holds it.
func hold(_ mode: String, _ path: String) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: holderPath)
    p.arguments = [mode, path]
    let out = Pipe()
    p.standardOutput = out
    try! p.run()
    let line = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
    precondition(line.hasPrefix("ready"), "holder did not start: \(line)")
    return p
}
func release(_ p: Process) { p.terminate(); p.waitUntilExit() }

print("-- settings")
do {
    func days(_ json: String) -> Double? {
        let url = scratch.appendingPathComponent("quick-record-\(UUID().uuidString).json")
        write(url.path, json)
        return QuickRecordSettings.load(from: url).keepVideosDays
    }
    let rows: [(String, Double?)] = [("{}", nil), (#"{"keepVideosDays": null}"#, nil), (#"{"keepVideosDays": 0}"#, nil),
                                     (#"{"keepVideosDays": -1}"#, nil), (#"{"keepVideosDays": false}"#, nil),
                                     (#"{"keepVideosDays": true}"#, nil), (#"{"keepVideosDays": "3"}"#, nil),
                                     (#"{"keepVideosDays": 3}"#, 3), (#"{"keepVideosDays": 0.5}"#, 0.5)]
    let wrong = rows.filter { days($0.0) != $0.1 }.map { "\($0.0) → \(String(describing: days($0.0)))" }
    check("keepVideosDays is off unless a positive number", wrong.isEmpty, wrong.joined(separator: "; "))
    check("the payload says it", QuickRecordSettings().payload["keepVideosDays"] is NSNull)
}

print("-- transcript and ledger line")
do {
    let w = World("record")
    let video = w.home.appendingPathComponent("2027-01-01/feedback-1.mp4")
    write(video.path, "video")
    let url = try! writeTranscript("🎙 0:03 hello", for: video)
    let text = String(decoding: try! Data(contentsOf: url), as: UTF8.self)
    check("the transcript is <stem>.txt, ending in one newline", url.lastPathComponent == "feedback-1.txt" && text == "🎙 0:03 hello\n", text)
    QuickRetention.record(KeptTake(video: video, transcript: url, events: nil, savedAt: now), ledger: w.ledger)
    let e = w.entries.first
    let facts = fileFacts(video.path)!
    check("the ledger line names the file by inode and size", w.entries.count == 1 && e?.inode == facts.id.inode && e?.size == 5
          && e?.savedAt == now.timeIntervalSince1970 && e?.transcript == url.path, String(describing: e))
    let link = w.home.appendingPathComponent("2027-01-01/link.mp4")
    try! fm.createSymbolicLink(at: link, withDestinationURL: video)
    QuickRetention.record(KeptTake(video: link, transcript: url, events: nil, savedAt: now), ledger: w.ledger)
    check("a symlink is never added", w.entries.count == 1, "\(w.entries.count) entries")
}

print("-- what goes and what stays")
do {
    let w = World("age")
    let due = w.take("feedback-due", savedHoursAgo: 72 + 1.0 / 60)
    let fresh = w.take("feedback-fresh", savedHoursAgo: 72 - 1.0 / 60)
    let s = w.prune()
    check("a take saved 72:01 ago loses its video and events sidecar", !exists(due.video) && !exists(due.events), s.line)
    check("its transcript stays", exists(due.transcript))
    check("one saved 71:59 ago keeps all three", exists(fresh.video) && exists(fresh.events) && exists(fresh.transcript))
    check("the ledger keeps only the take still on disk", w.entries.map(\.video) == [fresh.video], "\(w.entries.map(\.video))")
}
do {
    let w = World("backlog")
    let old = w.take("feedback-old", savedHoursAgo: 0, ledger: false)
    let past = Date(timeIntervalSince1970: 1_700_000_000)
    for p in [old.video, old.events, old.transcript] { try! fm.setAttributes([.modificationDate: past, .creationDate: past], ofItemAtPath: p) }
    let listed = w.take("feedback-listed", savedHoursAgo: 100)
    let s = w.prune()
    check("a take not in the ledger stays, though old and transcribed", exists(old.video) && exists(old.events) && exists(old.transcript), s.line)
    check("(the pass did run: the listed one went)", !exists(listed.video))
}
do {
    let w = World("desktop")
    let rec = w.take("recording-2027-01-01-120000", in: w.desktop, savedHoursAgo: 100)
    let s = w.prune()
    check("a Desktop recording in the ledger stays", exists(rec.video) && exists(rec.events), s.line)
    check("and is dropped from the ledger", w.entries.isEmpty && s.forgotten["outside the quick-take folder"] == 1, s.line)
}
do {
    let w = World("symlinked-day")
    let elsewhere = w.root.appendingPathComponent("elsewhere/2027-01-02")
    try! fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    try! fm.createSymbolicLink(at: w.home.appendingPathComponent("2027-01-02"), withDestinationURL: elsewhere)
    let t = w.take("feedback-linked", day: "2027-01-02", savedHoursAgo: 100)
    let s = w.prune()
    check("a day folder that is a link to elsewhere keeps its video", exists(t.video) && fm.fileExists(atPath: elsewhere.appendingPathComponent("feedback-linked.mp4").path), s.line)
}
do {
    let w = World("latest")
    let t = w.take("feedback-latest", savedHoursAgo: 100)
    let other = w.take("feedback-other", savedHoursAgo: 100)
    try! fm.createSymbolicLink(at: w.home.appendingPathComponent("latest.mp4"), withDestinationURL: URL(fileURLWithPath: t.video))
    let s = w.prune()
    check("latest.mp4's target stays", exists(t.video) && s.kept["a link in the quick-take folder points at it"] == 1, s.line)
    check("(the other due take went)", !exists(other.video))
    try! fm.removeItem(at: w.home.appendingPathComponent("latest.mp4"))
    _ = w.prune()
    check("once nothing points at it, it goes", !exists(t.video))
}
for mode in ["open", "map"] {
    let w = World("held-\(mode)")
    let t = w.take("feedback-held", savedHoursAgo: 100)
    let holder = hold(mode, t.video)
    let s = w.prune()
    check("a video another process holds (\(mode == "open" ? "open descriptor" : "mapped, descriptor closed")) stays",
          exists(t.video) && s.kept["open in a process"] == 1, s.line)
    release(holder)
    let after = w.prune()
    check("once it lets go, the video goes", !exists(t.video), after.line)
}
do {
    let w = World("replaced")
    let t = w.take("feedback-replaced", savedHoursAgo: 100)
    try! fm.removeItem(atPath: t.video)
    write(t.video, String(repeating: "n", count: 8192))
    let s = w.prune()
    check("a file replaced at the same path stays and leaves the ledger", exists(t.video) && w.entries.isEmpty
          && s.forgotten["changed since it was saved"] == 1, s.line)
}
do {
    let w = World("no-transcript")
    let missing = w.take("feedback-missing", savedHoursAgo: 100, transcript: nil)
    let empty = w.take("feedback-empty", savedHoursAgo: 100, transcript: "")
    let s = w.prune()
    check("a take whose transcript is missing or empty keeps its video", exists(missing.video) && exists(empty.video)
          && s.kept["no transcript beside it"] == 2 && w.entries.count == 2, s.line)
}
do {
    let w = World("corrupt")
    let t = w.take("feedback-corrupt", savedHoursAgo: 100, ledger: false)
    let garbage = ["not json", #"{"video": "\#(t.video)", "savedAt": 0}"#]
    write(w.ledger.path, garbage.joined(separator: "\n") + "\n")
    let s = w.prune()
    check("lines that don't parse delete nothing", exists(t.video), s.line)
    let good = w.take("feedback-good", savedHoursAgo: 100)
    _ = w.prune()
    let kept = QuickRetention.readLedger(w.ledger)
    check("and survive a pass that rewrites the ledger", !exists(good.video) && kept.unreadable == garbage && kept.entries.isEmpty,
          "\(kept.unreadable)")
}
do {
    let w = World("no-ledger")
    let t = w.take("feedback-unlisted", savedHoursAgo: 100, ledger: false)
    let s = w.prune()
    check("with no ledger, nothing is removed", exists(t.video) && s.removed.isEmpty && !exists(w.ledger.path), s.line)
}
do {
    let w = World("scan-failed")
    let t = w.take("feedback-scan", savedHoursAgo: 100)
    let s = w.prune(scan: { .failure(OpenFiles.ScanFailure("test")) })
    check("when the open-file scan fails, nothing is removed", exists(t.video) && w.entries.count == 1
          && s.kept["open-file scan failed"] == 1, s.line)
    var scans = 0
    let fresh = World("scan-lazy")
    fresh.take("feedback-new", savedHoursAgo: 1)
    _ = fresh.prune(scan: { scans += 1; return .failure(OpenFiles.ScanFailure("unused")) })
    check("no scan runs when nothing is due", scans == 0, "\(scans) scans")
}

print("-- quick takes in an old Recent Recordings list")
MainActor.assumeIsolated { recentsCases() }
print("-- following recordings that are renamed, moved or deleted")
MainActor.assumeIsolated { followCases() }

print("-- the open-file scan on this Mac")
switch OpenFiles.scan() {
case let .success(open):
    let me = fileFacts(CommandLine.arguments[0])!
    check("it reads every process of this user and sees this suite's own binary mapped", open.processes > 10 && open.ids.contains(me.id),
          "\(open.processes) processes, \(open.ids.count) files, \(open.otherUsersSkipped) processes of other users skipped")
case let .failure(failure):
    check("it reads every process of this user", false, failure.reason)
}

print("retention suite: \(failures) failing")
exit(failures == 0 ? 0 : 1)
