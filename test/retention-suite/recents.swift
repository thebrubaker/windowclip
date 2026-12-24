import Foundation

func note(_ message: String) {}

/// The list builds before DIG-3079 left behind, with quick takes among the recordings.
@MainActor func recentsCases() {
    let world = World("recents")
    let usual = QuickRecordSettings.homeOverride
    QuickRecordSettings.homeOverride = world.home
    defer { QuickRecordSettings.homeOverride = usual }

    let gone = world.take("feedback-2027-01-01-105117", savedHoursAgo: 100, ledger: false).video
    try! fm.removeItem(atPath: gone)
    let there = world.take("feedback-2027-01-01-110412", savedHoursAgo: 1).video
    let quick = [gone, there,
                 "\(world.home.path)/2027-01-01/recording-2027-01-01-120000.mp4",
                 "\(world.home.path)/2027-01-01/2027-01-01-120000-2.mp4"]
    let kept = ["\(world.desktop.path)/recording-2027-01-01-090000.mp4",
                "\(world.home.path)/2027-01-01/demo.mp4",
                "\(world.home.path)/recording-2027-01-01-120000.mp4",
                "\(world.home.path)/2027-01-01/recording-2026-12-31-120000.mp4",
                "\(world.desktop.path)/2027-01-01/recording-2027-01-01-120000.mp4"]
    write(kept[0], "a recording")

    let store = world.root.appendingPathComponent("support/recents.json")
    func seed(_ paths: [String]) {
        write(store.path, String(decoding: try! JSONSerialization.data(withJSONObject: paths.map { ["path": $0, "savedAt": 1] }), as: UTF8.self))
    }
    func onDisk() -> [String] {
        ((try? JSONSerialization.jsonObject(with: Data(contentsOf: store))) as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
    }
    func names(_ paths: [String]) -> String { "\(paths.map { ($0 as NSString).lastPathComponent })" }

    for path in quick {
        seed([path, kept[0]])
        let list = RecentRecordings(storeURL: store).entries.map(\.url.path)
        check("\(path.dropFirst(world.home.path.count + 1)) leaves the list\(path == gone ? ", its video long gone" : "")", list == [kept[0]], names(list))
    }
    seed([quick[0], kept[0], quick[1], kept[1], quick[2]])
    let list = RecentRecordings(storeURL: store)
    check("the file on disk is rewritten to match, in order", onDisk() == [kept[0], kept[1]], names(onDisk()))
    check("no video is deleted", exists(there) && exists(kept[0]), "quick take \(exists(there)), recording \(exists(kept[0]))")
    list.record(URL(fileURLWithPath: kept[2]))
    check("the next recording goes on top", onDisk() == [kept[2], kept[0], kept[1]], names(onDisk()))

    seed(kept)
    let untouched = fileFacts(store.path)
    let all = RecentRecordings(storeURL: store).entries.map(\.url.path)
    check("recordings that only look alike stay, there or missing", all == kept, names(all))
    check("a list with no quick takes is not rewritten", fileFacts(store.path) == untouched)
    write(store.path, "not json")
    _ = RecentRecordings(storeURL: store)
    check("a file that can't be read is left as it is", (try? String(contentsOf: store, encoding: .utf8)) == "not json")
}
