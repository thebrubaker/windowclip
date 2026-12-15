// Quick-take retention: a quick take's video and events sidecar are deleted
// `keepVideosDays` after it was saved; its transcript stays. Only takes in the
// ledger are candidates, and a take joins the ledger only when this app wrote
// its transcript, so nothing recorded before this code shipped, nothing outside
// the quick-take folder and nothing without a transcript is ever deleted.

import Darwin
import Foundation

/// One line of `quick-takes.jsonl`.
struct QuickLedgerEntry: Codable, Equatable {
    var video: String
    var transcript: String
    var events: String?
    /// Seconds since 1970.
    var savedAt: Double
    var inode: UInt64
    var size: UInt64
}

struct FileID: Hashable {
    var device: Int32
    var inode: UInt64
}

struct FileFacts: Equatable {
    var id: FileID
    var size: UInt64
    var regular: Bool
}

/// `lstat`, so a symlink is never taken for the file it points at.
func fileFacts(_ path: String) -> FileFacts? {
    var st = stat()
    guard lstat(path, &st) == 0 else { return nil }
    return FileFacts(id: FileID(device: st.st_dev, inode: UInt64(st.st_ino)), size: UInt64(st.st_size),
                     regular: (st.st_mode & S_IFMT) == S_IFREG)
}

func realPath(_ path: String) -> String? {
    guard let resolved = Darwin.realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

enum RetentionVerdict: Equatable {
    case remove
    /// Stays in the ledger and on disk; it may be removed on a later pass.
    case keep(String)
    /// Dropped from the ledger; nothing is deleted.
    case forget(String)
}

/// Every file some process has open or mapped, by device and inode.
struct OpenFiles {
    var ids: Set<FileID>
    var processes = 0
    /// Processes of other users (root and system accounts) that macOS won't let a user process inspect.
    var otherUsersSkipped = 0

    /// Fails only when the process list can't be read, or when one of this user's own
    /// processes can't be inspected: those are the ones that can hold the user's files.
    static func scan() -> Result<OpenFiles, ScanFailure> {
        let me = getuid()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return .failure(ScanFailure("could not count processes (errno \(errno))")) }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let listed = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard listed > 0 else { return .failure(ScanFailure("could not list processes (errno \(errno))")) }
        let regionFlavor = mappedRegionFlavor()
        var result = OpenFiles(ids: [])
        for pid in pids.prefix(Int(listed)) where pid > 0 {
            switch openFiles(of: pid, regionFlavor: regionFlavor, into: &result.ids) {
            case .ok: result.processes += 1
            case .gone: continue
            case let .refused(code):
                if owner(of: pid).map({ $0 != me }) ?? false {
                    result.otherUsersSkipped += 1
                } else if kill(pid, 0) != 0 && errno == ESRCH {
                    continue
                } else {
                    return .failure(ScanFailure("could not inspect pid \(pid) (\(name(of: pid))), one of this user's processes (errno \(code))"))
                }
            }
        }
        return .success(result)
    }

    struct ScanFailure: Error, Equatable {
        var reason: String
        init(_ reason: String) { self.reason = reason }
    }

    private enum Inspect { case ok, gone, refused(Int32) }

    /// 22 is xnu's PROC_PIDREGIONPATHINFO2 (file-backed regions only, about 0.3 s for every
    /// process on a busy Mac); 8, the public flavor, walks every region (about 3.5 s). The
    /// faster one is used only after it answers for this process, which always maps its own binary.
    private static func mappedRegionFlavor() -> Int32 {
        var region = proc_regionwithpathinfo()
        let fast: Int32 = 22
        return proc_pidinfo(getpid(), fast, 0, &region, Int32(MemoryLayout<proc_regionwithpathinfo>.size)) > 0
            && region.prp_vip.vip_vi.vi_stat.vst_ino != 0 ? fast : PROC_PIDREGIONPATHINFO
    }

    private static func openFiles(of pid: pid_t, regionFlavor: Int32, into ids: inout Set<FileID>) -> Inspect {
        errno = 0
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return errno == ESRCH ? .gone : .refused(errno) }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 32)
        let used = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard used > 0 else { return errno == ESRCH ? .gone : .refused(errno) }
        for fd in fds.prefix(Int(used) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            if proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 {
                let st = info.pvip.vip_vi.vi_stat
                ids.insert(FileID(device: Int32(bitPattern: st.vst_dev), inode: st.vst_ino))
            }
        }
        var address: UInt64 = 0
        var region = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
        while proc_pidinfo(pid, regionFlavor, address, &region, size) > 0 {
            let st = region.prp_vip.vip_vi.vi_stat
            if st.vst_ino != 0 { ids.insert(FileID(device: Int32(bitPattern: st.vst_dev), inode: st.vst_ino)) }
            let next = region.prp_prinfo.pri_address &+ region.prp_prinfo.pri_size
            guard next > address else { break }
            address = next
        }
        return .ok
    }

    private static func owner(of pid: pid_t) -> uid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? info.pbsi_uid : nil
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : "?"
    }
}

enum QuickRetention {
    static let fileName = "quick-takes.jsonl"
    static func ledgerURL(in support: URL) -> URL { support.appendingPathComponent(fileName) }

    /// Every ledger read and write, and every pass, runs here, so a take recorded
    /// during a pass is never lost when the pass rewrites the ledger.
    static let queue = DispatchQueue(label: "windowclip.retention", qos: .utility)

    struct Ledger {
        var entries: [QuickLedgerEntry] = []
        /// Lines that didn't parse: kept as they are, and nothing they name is deleted.
        var unreadable: [String] = []
    }

    static func readLedger(_ url: URL) -> Ledger {
        var ledger = Ledger()
        guard let data = try? Data(contentsOf: url) else { return ledger }
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) where !line.allSatisfy(\.isWhitespace) {
            if let entry = try? JSONDecoder().decode(QuickLedgerEntry.self, from: Data(line.utf8)) {
                ledger.entries.append(entry)
            } else {
                ledger.unreadable.append(String(line))
            }
        }
        return ledger
    }

    static func line(_ entry: QuickLedgerEntry) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(entry)) ?? Data(), as: UTF8.self)
    }

    static func writeLedger(_ ledger: Ledger, to url: URL) throws {
        let lines = ledger.entries.map(line) + ledger.unreadable
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url, options: .atomic)
    }

    /// Call on `queue`.
    static func record(_ take: KeptTake, ledger url: URL) {
        guard let facts = fileFacts(take.video.path), facts.regular else {
            return Log.write("retention", "not adding \(take.video.path) to the ledger: it is not a plain file")
        }
        var ledger = readLedger(url)
        ledger.entries.append(QuickLedgerEntry(video: take.video.path, transcript: take.transcript.path, events: take.events?.path,
                                               savedAt: take.savedAt.timeIntervalSince1970, inode: facts.id.inode, size: facts.size))
        do {
            try writeLedger(ledger, to: url)
        } catch {
            Log.write("retention", "could not add \(take.video.lastPathComponent) to \(url.path), so it will be kept: \(error.localizedDescription)")
        }
    }

    /// Whether one ledger entry's video goes now. `isOpen` is asked last, and only
    /// for a take that passes everything else, so the process scan runs only when needed.
    static func verdict(for entry: QuickLedgerEntry, now: Date, keepSeconds: Double, home: String?,
                        links: Set<String>, isOpen: (FileID) -> Result<Bool, OpenFiles.ScanFailure>) -> RetentionVerdict {
        guard let facts = fileFacts(entry.video) else { return .forget("gone") }
        guard facts.regular else { return .forget("not a plain file") }
        guard facts.id.inode == entry.inode, facts.size == entry.size else { return .forget("changed since it was saved") }
        guard let home, inQuickFolder(entry.video, home: home) else { return .forget("outside the quick-take folder") }
        let age = now.timeIntervalSince1970 - entry.savedAt
        guard age >= keepSeconds else { return .keep("not due") }
        guard hasTranscript(entry) else { return .keep("no transcript beside it") }
        if let real = realPath(entry.video), links.contains(real) { return .keep("a link in the quick-take folder points at it") }
        switch isOpen(facts.id) {
        case .success(true): return .keep("open in a process")
        case .success(false): return .remove
        case let .failure(failure): return .keep("open-file scan failed: \(failure.reason)")
        }
    }

    /// An `.mp4` in a `<yyyy-MM-dd>` folder that really is in the quick-take folder (`home`, a real path).
    static func inQuickFolder(_ path: String, home: String) -> Bool {
        let day = URL(fileURLWithPath: path).deletingLastPathComponent()
        return path.hasSuffix(".mp4") && isDayFolderName(day.lastPathComponent)
            && realPath(day.path) == home + "/" + day.lastPathComponent
    }

    /// A non-empty plain file in the video's own folder.
    static func hasTranscript(_ entry: QuickLedgerEntry) -> Bool {
        guard let facts = fileFacts(entry.transcript) else { return false }
        return facts.regular && facts.size > 0
            && URL(fileURLWithPath: entry.transcript).deletingLastPathComponent() == URL(fileURLWithPath: entry.video).deletingLastPathComponent()
    }

    static func isDayFolderName(_ name: String) -> Bool {
        name.count == 10 && name.enumerated().allSatisfy { i, c in i == 4 || i == 7 ? c == "-" : c.isASCII && c.isNumber }
    }

    /// The real paths that symlinks directly in the quick-take folder point at (`latest.mp4`).
    static func linkTargets(in home: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        var targets = Set<String>()
        for name in names {
            let path = home.appendingPathComponent(name).path
            var st = stat()
            if lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK, let real = realPath(path) { targets.insert(real) }
        }
        return targets
    }

    struct Summary: Equatable {
        var removed: [String] = []
        var freedBytes: UInt64 = 0
        var kept: [String: Int] = [:]
        var forgotten: [String: Int] = [:]
        var notDue = 0
        var ledgerEntries = 0
        var failures: [String] = []
        var openScan: String?

        var eventful: Bool { !removed.isEmpty || !kept.isEmpty || !forgotten.isEmpty || !failures.isEmpty }
        var line: String {
            var parts = ["\(ledgerEntries) take(s) in the ledger", "removed \(removed.count)"
                + (removed.isEmpty ? "" : String(format: " (%.1f MB)", Double(freedBytes) / 1_000_000))]
            parts.append("\(notDue) not due")
            for (why, n) in kept.sorted(by: { $0.key < $1.key }) { parts.append("kept \(n): \(why)") }
            for (why, n) in forgotten.sorted(by: { $0.key < $1.key }) { parts.append("dropped \(n) from the ledger: \(why)") }
            if let openScan { parts.append(openScan) }
            parts += failures
            return parts.joined(separator: "; ")
        }
    }

    /// One pass: removes every due video in the ledger and rewrites the ledger. Call on `queue`.
    static func prune(now: Date, keepDays: Double, home: URL, ledger url: URL,
                      scan: () -> Result<OpenFiles, OpenFiles.ScanFailure> = OpenFiles.scan) -> Summary {
        var ledger = readLedger(url)
        var summary = Summary()
        let homeReal = realPath(home.path)
        let links = linkTargets(in: home)
        var scanned: Result<OpenFiles, OpenFiles.ScanFailure>?
        let isOpen: (FileID) -> Result<Bool, OpenFiles.ScanFailure> = { id in
            if scanned == nil {
                scanned = scan()
                switch scanned! {
                case let .success(open):
                    summary.openScan = "open-file scan: \(open.processes) processes, \(open.otherUsersSkipped) of other users skipped"
                case let .failure(failure):
                    summary.openScan = "open-file scan failed, nothing removed: \(failure.reason)"
                }
            }
            return scanned!.map { $0.ids.contains(id) }
        }
        var stay: [QuickLedgerEntry] = []
        for entry in ledger.entries {
            switch verdict(for: entry, now: now, keepSeconds: keepDays * 86_400, home: homeReal, links: links, isOpen: isOpen) {
            case .remove:
                if remove(entry, summary: &summary) { continue }
                stay.append(entry)
            case let .keep(why):
                if why == "not due" { summary.notDue += 1 } else {
                    summary.kept[why.hasPrefix("open-file scan failed") ? "open-file scan failed" : why, default: 0] += 1
                }
                stay.append(entry)
            case let .forget(why):
                summary.forgotten[why, default: 0] += 1
            }
        }
        summary.ledgerEntries = stay.count
        if stay.count != ledger.entries.count {
            ledger.entries = stay
            do { try writeLedger(ledger, to: url) } catch {
                summary.failures.append("could not rewrite \(url.path): \(error.localizedDescription)")
            }
        }
        return summary
    }

    /// Deletes the video, then its events sidecar, each only if it is still the file the
    /// ledger names. The transcript and everything else in the folder stay.
    private static func remove(_ entry: QuickLedgerEntry, summary: inout Summary) -> Bool {
        guard let facts = fileFacts(entry.video), facts.regular, facts.id.inode == entry.inode, facts.size == entry.size else {
            return true
        }
        guard unlink(entry.video) == 0 else {
            summary.failures.append("could not remove \(entry.video) (errno \(errno))")
            return false
        }
        let saved = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: entry.savedAt))
        var line = String(format: "removed %@ (saved %@, %.1f MB)", entry.video, saved, Double(entry.size) / 1_000_000)
        if let events = entry.events, URL(fileURLWithPath: events).deletingLastPathComponent().path == URL(fileURLWithPath: entry.video).deletingLastPathComponent().path,
           let sidecar = fileFacts(events), sidecar.regular {
            if unlink(events) == 0 { line += " and its events sidecar" } else { line += "; could not remove its events sidecar (errno \(errno))" }
        }
        Log.write("retention", line + "; its transcript stays")
        summary.removed.append(entry.video)
        summary.freedBytes += entry.size
        return true
    }
}

extension QuickRetention {
    static var ledgerURL: URL { ledgerURL(in: AppSupport.directory) }
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?

    /// The app's passes: a minute after launch, then every 6 hours, and after each kept take.
    /// Each pass reads `keepVideosDays` afresh, so a changed file applies without a relaunch.
    static func start() {
        let days = QuickRecordSettings.load().keepVideosDays
        Log.write("retention", days.map { "quick takes' videos are deleted \(format($0)) day(s) after they are saved; transcripts stay (ledger \(ledgerURL.path))" }
            ?? "off: quick takes' videos are kept (quick-record.json has no keepVideosDays)")
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + 60, repeating: 6 * 3600)
        source.setEventHandler { pass(alwaysLog: true) }
        source.resume()
        timer = source
    }

    /// The live `SessionEffects.keep`.
    static func keep(_ take: KeptTake) {
        queue.async {
            record(take, ledger: ledgerURL)
            pass(alwaysLog: false)
        }
    }

    private static func pass(alwaysLog: Bool) {
        guard let days = QuickRecordSettings.load().keepVideosDays else { return }
        let summary = prune(now: Date(), keepDays: days, home: QuickRecordSettings.defaultHome, ledger: ledgerURL)
        if alwaysLog || summary.eventful { Log.write("retention", summary.line) }
    }

    static func format(_ days: Double) -> String {
        days == days.rounded() ? String(Int(days)) : String(days)
    }

    /// What `--doctor` says about retention, from the files alone.
    static func report(support: URL, keepVideosDays: Double?, now: Date = Date()) -> [String: Any] {
        let url = ledgerURL(in: support)
        let ledger = readLedger(url)
        var out: [String: Any] = ["keepVideosDays": keepVideosDays ?? NSNull(), "ledger": url.path,
                                  "takes": ledger.entries.count, "unreadableLines": ledger.unreadable.count]
        if let oldest = ledger.entries.map(\.savedAt).min() {
            out["oldestSavedAt"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: oldest))
        }
        if let days = keepVideosDays {
            out["dueByAge"] = ledger.entries.filter { now.timeIntervalSince1970 - $0.savedAt >= days * 86_400 }.count
        }
        return out
    }
}
