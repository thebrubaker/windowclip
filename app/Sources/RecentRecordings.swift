// RecentRecordings — the app's memory of where recordings landed (DIG-795).
//
// A recording is announced once, by a pill that fades in four seconds. After
// that the file is findable only by whoever remembers the `--output` they
// passed. This is the app remembering for them: the last five saves, newest
// first, hanging off the status item.
//
// Recorded at save-time by SessionController, because every session — hotkey,
// CLI, agent — funnels through the same app. There is no second place a
// recording can come from, so there is no second place this has to be wired.
// Quick takes are not recordings to keep, and SessionController leaves them out.
//
// Persisted as JSON next to the control socket rather than in UserDefaults:
// the file is the verification surface (you can cat it after a relaunch and
// see exactly what the menu will show), and cfprefsd's write coalescing makes
// "is it on disk yet?" an unanswerable question in a test.

import Foundation

@MainActor
final class RecentRecordings {
    static let shared = RecentRecordings()

    struct Entry: Equatable, Sendable {
        var url: URL
        var savedAt: Date
        /// Follows the file through a rename or a move on its disk.
        var bookmark: Data?
    }

    /// Where a recording is now.
    struct Found: Sendable {
        let url: URL
        let bookmark: Data?
        let stamp: Stamp
    }

    /// The same for as long as the file is where it was and unchanged.
    struct Stamp: Hashable, Sendable {
        let path: String
        let modified: Date
        let bytes: Int
    }

    /// Five is the feature. This is a five-line menu, not a library — no paging,
    /// no settings, nothing to grow into.
    private let limit = 5
    private let storeURL: URL

    private let disk = DispatchQueue(label: "recents", qos: .userInteractive)

    private(set) var entries: [Entry] = []
    var onRecord: () -> Void = {}
    /// Called off the main thread.
    var find: @Sendable (Entry) -> Found? = RecentRecordings.find

    init(storeURL: URL = RecentRecordings.defaultStoreURL) {
        self.storeURL = storeURL
        let stored = Self.load(from: storeURL)
        // Builds before DIG-3079 listed quick takes too. The file is rewritten
        // because the doctor and the CLI read it, not this list. Those builds kept
        // no bookmarks, so an entry with one is a recording, wherever it is now.
        entries = stored.filter { $0.bookmark != nil || !QuickRecordSettings.namesQuickTake($0.url) }
        if entries.count < stored.count { save() }
    }

    /// `~/Library/Application Support/Windowclip/recents.json`.
    ///
    /// The 2026-07-30 rename moved this out of `.../Stage Studio/`, and the old
    /// list is deliberately NOT migrated. It is five file paths for one installed
    /// user, and the rename exists precisely so the app can be met fresh — a
    /// first run that opens with someone else's recents is the wrong first run.
    /// The stale directory is harmless; delete it by hand if it bothers you.
    nonisolated static var defaultStoreURL: URL {
        AppSupport.directory.appendingPathComponent("recents.json")
    }

    /// Called when a recording has actually been written. Cancelled sessions
    /// never reach here — nothing was saved, so there is nothing to reveal.
    func record(_ url: URL, at date: Date = Date()) {
        let path = url.standardizedFileURL
        // Re-recording over the same path moves it back to the top rather than
        // filling the menu with five copies of one filename.
        entries.removeAll { $0.url.standardizedFileURL == path }
        entries.insert(Entry(url: path, savedAt: date), at: 0)
        if entries.count > limit { entries.removeSubrange(limit...) }
        save()
        onRecord()
    }

    // MARK: - Following the files

    /// Where a recording is now, or nil if it was deleted, which one in the Trash counts as.
    /// Asks the disk, and a drive can take seconds to answer.
    @Sendable nonisolated static func find(_ entry: Entry) -> Found? {
        var isStale = false
        let followed = entry.bookmark.flatMap {
            try? URL(resolvingBookmarkData: $0, options: [.withoutUI, .withoutMounting, .withoutImplicitStartAccessing], relativeTo: nil, bookmarkDataIsStale: &isStale)
        }
        let url = (followed ?? entry.url).standardizedFileURL
        // Not from `URL.resourceValues`, which remembers its answers.
        guard !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }),
              let facts = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        else { return nil }
        var bookmark = entry.bookmark
        if followed == nil || isStale {
            // An ordinary bookmark lets whoever reads this list open the recording.
            bookmark = (try? url.bookmarkData(options: .withoutImplicitSecurityScope)) ?? bookmark
        }
        let stamp = Stamp(path: url.path, modified: facts[.modificationDate] as? Date ?? .distantPast, bytes: facts[.size] as? Int ?? 0)
        return Found(url: url, bookmark: bookmark, stamp: stamp)
    }

    /// Finds every recording again, and hands over the newest that still exists as soon as
    /// the disk has said which it is.
    func follow(_ newest: @escaping @MainActor (Found?) -> Void) {
        let asked = entries, find = find
        guard !asked.isEmpty else { return newest(nil) }
        disk.async {
            var found: [(Entry, Found)] = []
            for entry in asked {
                guard let now = find(entry) else { continue }
                if found.isEmpty { DispatchQueue.main.async { newest(now) } }
                found.append((entry, now))
            }
            let all = found
            DispatchQueue.main.async {
                if all.isEmpty { newest(nil) }
                self.keep(all)
            }
        }
    }

    /// One that wasn't found keeps its place and its bookmark: it can come back out of the
    /// Trash, or its drive be plugged in again.
    private func keep(_ found: [(Entry, Found)]) {
        let before = entries
        for (entry, now) in found {
            guard let i = entries.firstIndex(of: entry) else { continue }
            if entry.url != now.url { note("recents: \(entry.url.lastPathComponent) is now \(now.url.path)") }
            entries[i].url = now.url
            entries[i].bookmark = now.bookmark
        }
        var paths = Set<String>()
        entries.removeAll { !paths.insert($0.url.path).inserted }
        if entries != before { save() }
    }

    /// Middle truncation, not tail: recordings are named `<slug>-<timestamp>.mp4`
    /// and the timestamp is the part that tells two takes apart. Cutting the tail
    /// would leave five menu items that all read the same.
    static func displayName(for url: URL, limit: Int = 34) -> String {
        let name = url.lastPathComponent
        guard name.count > limit, limit > 12 else { return name }
        let head = 10
        let tail = limit - head - 1
        return name.prefix(head) + "…" + name.suffix(tail)
    }

    // MARK: - Persistence

    private struct Stored: Codable {
        var path: String
        var savedAt: Double
        /// Builds that don't know it read the rest and leave it out when they write.
        var bookmark: Data?
    }

    private func save() {
        let stored = entries.map { Stored(path: $0.url.path, savedAt: $0.savedAt.timeIntervalSince1970, bookmark: $0.bookmark) }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(stored)
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: storeURL, options: .atomic)
        } catch {
            // History is a convenience; losing it must never take a recording
            // down with it. Say so and carry on.
            note("could not write recents: \(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let stored = try? JSONDecoder().decode([Stored].self, from: data) else {
            note("recents store is unreadable — starting empty")
            return []
        }
        return stored.map {
            Entry(url: URL(fileURLWithPath: $0.path), savedAt: Date(timeIntervalSince1970: $0.savedAt), bookmark: $0.bookmark)
        }
    }
}
