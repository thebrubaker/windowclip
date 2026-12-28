import Foundation

/// How builds before the bar read and wrote the list.
private struct OldEntry: Codable { var path: String; var savedAt: Double }

/// Renames, moves and deletes, as the list hears of them.
@MainActor func followCases() {
    let world = World("follow")
    let store = world.root.appendingPathComponent("support/recents.json")
    let folder = world.root.appendingPathComponent("made")
    func file(_ name: String) -> URL { folder.appendingPathComponent(name).standardizedFileURL }
    func make(_ name: String) -> URL { write(file(name).path, name); return file(name) }
    func move(_ from: URL, _ to: URL) {
        try! fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! fm.moveItem(at: from, to: to)
    }
    /// Follows, and returns the newest that still exists.
    func follow(_ list: RecentRecordings) -> URL? {
        var answer: RecentRecordings.Found??, last: RecentRecordings.Found?
        list.follow { answer = .some($0) }
        let end = Date().addingTimeInterval(5)
        while answer == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        if let answer { last = answer }
        return last?.url
    }
    func paths(_ list: RecentRecordings) -> [String] { list.entries.map { $0.url.lastPathComponent } }
    func asOldBuild() -> [OldEntry]? { try? JSONDecoder().decode([OldEntry].self, from: Data(contentsOf: store)) }
    func reopened() -> RecentRecordings { RecentRecordings(storeURL: store) }

    let one = make("one.mp4"), two = make("two.mp4")
    write(store.path, String(decoding: try! JSONEncoder().encode([OldEntry(path: two.path, savedAt: 2), OldEntry(path: one.path, savedAt: 1)]), as: UTF8.self))
    var list = reopened()
    check("a list from an older build opens", paths(list) == ["two.mp4", "one.mp4"] && list.entries[0].savedAt == Date(timeIntervalSince1970: 2), "\(paths(list))")
    check("its newest is found, and each is marked to be followed", follow(list) == two && list.entries.allSatisfy { $0.bookmark != nil })
    check("an older build still reads the list", asOldBuild()?.map(\.path) == [two.path, one.path] && asOldBuild()?.map(\.savedAt) == [2, 1], "\(asOldBuild()?.count ?? -1)")
    let facts = fileFacts(store.path)
    _ = follow(list)
    check("following when nothing moved writes nothing", fileFacts(store.path) == facts)

    move(two, file("a better name.mp4"))
    list = reopened()
    check("a rename is followed, after a relaunch too", follow(list) == file("a better name.mp4") && paths(list) == ["a better name.mp4", "one.mp4"], "\(paths(list))")
    check("an older build is given the new name", asOldBuild()?.first?.path == file("a better name.mp4").path)
    move(file("a better name.mp4"), file("deep/er/two.mp4"))
    check("so is a move", follow(list) == file("deep/er/two.mp4"))
    move(folder.appendingPathComponent("deep"), folder.appendingPathComponent("deeper"))
    check("and a folder renamed above it", follow(reopened()) == file("deeper/er/two.mp4"))
    list = reopened()
    _ = follow(list)

    let trashed = file(".Trash/two.mp4")
    move(file("deeper/er/two.mp4"), trashed)
    check("one in the Trash is not the newest", follow(list) == one)
    check("it keeps its place, by the name it had", paths(list) == ["two.mp4", "one.mp4"] && RecentRecordings.find(list.entries[0]) == nil && list.entries[0].url == file("deeper/er/two.mp4"))
    move(trashed, file("two.mp4"))
    list = reopened()
    check("put back anywhere, it is the newest again", follow(list) == file("two.mp4"))

    // Something else saved over it, as an editor does.
    write(file(".edited").path, "edited")
    check("the file is replaced", rename(file(".edited").path, file("two.mp4").path) == 0)
    check("one edited in place is found by its name", follow(list) == file("two.mp4") && list.entries.count == 2)
    move(file("two.mp4"), file("two again.mp4"))
    check("and followed from there", follow(list) == file("two again.mp4"))

    // An older build in between.
    let old = [OldEntry(path: file("two again.mp4").path, savedAt: 2), OldEntry(path: one.path, savedAt: 1)]
    write(store.path, String(decoding: try! JSONEncoder().encode(old), as: UTF8.self))
    list = reopened()
    _ = follow(list)
    move(one, file("one again.mp4"))
    _ = follow(list)
    check("a list an older build wrote is followed again", paths(list) == ["two again.mp4", "one again.mp4"], "\(paths(list))")

    // Two entries that come to be one file.
    try! fm.removeItem(at: file("one again.mp4"))
    move(file("two again.mp4"), file("one again.mp4"))
    check("one moved over another is listed once", follow(list) == file("one again.mp4") && paths(list) == ["one again.mp4"], "\(paths(list))")

    // A recording saved while the disk is thinking.
    let three = make("three.mp4")
    list.find = { entry in Thread.sleep(forTimeInterval: 0.2); return RecentRecordings.find(entry) }
    var heard = 0
    list.follow { _ in heard += 1 }
    list.record(three)
    while heard == 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    check("a recording saved meanwhile stays on top", paths(list) == ["three.mp4", "one again.mp4"] && asOldBuild()?.count == 2, "\(paths(list))")
    list.find = RecentRecordings.find

    // His own filing.
    let usual = QuickRecordSettings.homeOverride
    QuickRecordSettings.homeOverride = world.home
    defer { QuickRecordSettings.homeOverride = usual }
    let filed = world.home.appendingPathComponent("2027-01-01/recording-2027-01-01-120000.mp4").standardizedFileURL
    _ = follow(list)
    move(three, filed)
    _ = follow(list)
    check("one filed among the quick takes is still a recording", follow(reopened()) == filed)

    try! fm.removeItem(at: filed)
    try! fm.removeItem(at: file("one again.mp4"))
    list = reopened()
    check("with all of them gone there is no newest, and the list stays", follow(list) == nil && list.entries.count == 2)
    check("an empty list answers at once", { var answered = false; RecentRecordings(storeURL: store.appendingPathExtension("none")).follow { answered = $0 == nil }; return answered }())
}
