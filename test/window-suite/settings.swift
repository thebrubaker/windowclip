import AppKit
import SwiftUI

// The settings window: what closing it does to the rest of the app, and how its backgrounds
// follow a choice made anywhere. The window is made and never shown.

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

@MainActor func settingsCases() {
    let root = scratch.appendingPathComponent("settings"), folder = root.appendingPathComponent("Backgrounds")
    func paint(_ i: Int, _ path: String) {
        let file = folder.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        Shelf.paint(Shelf.colours[i % 3], at: file)
    }
    for (i, path) in ["Shore/1H-low-tide.png", "Shore/10-b.png", "Shore/2-a.png", "City/roof tops.png", "loose.png"].enumerated() { paint(i, path) }
    try! FileManager.default.createDirectory(at: folder.appendingPathComponent("Empty"), withIntermediateDirectories: true)
    let fallback = scratch.appendingPathComponent("settings-default.png")
    Shelf.paint(.gray, at: fallback)
    Recorder.defaultBackgroundURL = fallback
    defer { Recorder.defaultBackgroundURL = nil }

    let store = Backgrounds(root: root)
    let settings = SettingsController(store: store, permissions: SetupModel())
    let model = settings.backgrounds
    settings.prepare()

    // What it shows.
    func shown() -> [String] { model.groups.map { "\($0.name ?? "-"): \($0.items.map(\.displayName).joined(separator: ", "))" } }
    check("backgrounds are grouped as the folders are, the default and loose ones first",
          shown() == ["-: Big Sur, Loose", "City: Roof tops", "Shore: Low tide, 2 a, 10 b"], "\(shown())")
    check("with nothing chosen, the default is", model.selected == "default", model.selected ?? "nil")
    let names = ["2C-low-tide": "Low tide", "Big Sur": "Big Sur", "my-photo": "My photo", "12AB-x": "12AB x", "": ""]
    check("names read as names", names.allSatisfy { Background.displayName(for: $0.key) == $0.value })
    check("it has its two panes", settings.window.toolbar?.items.map(\.label) == ["Backgrounds", "Status"], "\(settings.window.toolbar?.items.map(\.label) ?? [])")

    // One choice, everywhere.
    let shelf = BarShelf(backgrounds: store, recents: RecentRecordings(storeURL: root.appendingPathComponent("recents.json")))
    shelf.refresh()
    _ = until { !shelf.isLooking }
    store.select(store.resolve("Shore/2-a.png")!)
    let elsewhere = Backgrounds(root: root)
    check("a choice here is the bar's and the command line's", shelf.contents.selected == "Shore/2-a.png" && elsewhere.current?.id == "Shore/2-a.png"
              && model.selected == "Shore/2-a.png", "\(shelf.contents.selected ?? "nil") \(elsewhere.current?.id ?? "nil")")
    shelf.choose("City/roof tops.png")
    check("one in the bar is this window's", model.selected == "City/roof tops.png", model.selected ?? "nil")
    elsewhere.select(elsewhere.resolve("loose.png")!)
    model.reload()
    check("one by another process is seen at the next look", model.selected == "loose.png", model.selected ?? "nil")
    paint(0, "City/new.png")
    model.reload()
    check("so is one put there in Finder", shown()[1] == "City: New, Roof tops", "\(shown())")
    var redraws = 0
    let watching = model.objectWillChange.sink { redraws += 1 }
    model.reload()
    check("a look that finds nothing new redraws nothing", redraws == 0, "\(redraws)")
    watching.cancel()
    check("the bar and the window are both handed the pictures as they are made", until {
        shelf.contents.backgrounds.allSatisfy { $0.small != nil } && store.all.allSatisfy { store.pictures(for: $0) != nil }
    })
    let large = store.pictures(for: store.all[0])!.large, tile = Theme.settingsThumbSize
    check("which are sharp enough for a tile at 2x", CGFloat(large.width) >= tile.width * 2 && CGFloat(large.height) >= tile.height * 2, "\(large.width)x\(large.height), tile \(tile)")

    // Add….
    let source = scratch.appendingPathComponent("added.png"), bad = scratch.appendingPathComponent("words.png")
    Shelf.paint(.red, at: source)
    try! Data("not a picture".utf8).write(to: bad)
    check("a folder with nothing in it can be added to", store.groups == ["City", "Empty", "Shore"], "\(store.groups)")
    store.add([source, bad], into: "Empty")
    check("one picture added is chosen, and what isn't a picture is left out", model.selected == "Empty/added.png" && shown().contains("Empty: Added")
              && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Empty/words.png").path), "\(model.selected ?? "nil") \(shown())")
    store.add([source, source], into: nil)
    check("several leave the choice alone, and none writes over another", model.selected == "Empty/added.png" && shown()[0] == "-: Big Sur, Added, Added 2, Loose", "\(shown()[0])")
    check("the picture itself is only copied", FileManager.default.fileExists(atPath: source.path))

    closingSettings(settings)

    let main = SettingsController.mainMenu(settings: #selector(NSApplication.terminate(_:)), target: NSApp)
    let keys = main.items.flatMap { $0.submenu!.items }.map { "\($0.title) \($0.keyEquivalent)" }
    check("its keys are ⌘, and ⌘W and the editing ones, and never ⌘Q", keys.prefix(2) == ["Settings… ,", "Close w"] && !keys.contains { $0.hasSuffix(" q") }, "\(keys)")
}

@MainActor func closingSettings(_ settings: SettingsController) {
    func closing() -> [String] {
        settings.show()
        calls = []
        // AppKit tells its delegate this itself, but only of a window that was on screen.
        settings.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: settings.window))
        return calls
    }
    // The app must never be left hidden: a take started then would have no pill.
    let pill = PillController()
    for (name, state, isLive) in pillStates {
        pill.show(state)
        let got = closing()
        // Pills from other cases are ordered out too, so only the order is compared.
        let last = got.drop { $0 == "pill out" }.map { $0 }, wasPutAway = got.first == "pill out"
        check("settings closes with the pill \(name): \(isLive ? "it stays" : "it goes, and doesn't come back")",
              last == [isLive ? "hide(pill stays)" : "hide(pill goes)", "unhide"] && wasPutAway == !isLive, "\(got)")
    }
    pill.close()
    settings.leavesAnotherOpen = { true }
    check("with setup open too, closing settings hides nothing", closing().isEmpty, "\(calls)")
    settings.leavesAnotherOpen = { false }
    let setup = SetupController()
    setup.leavesAnotherOpen = { true }
    setup.show()
    calls = []
    setup.close()
    check("nor does closing setup with settings open", calls.isEmpty, "\(calls)")

    weak var window = settings.window
    var closed = 0
    settings.onClose = { closed += 1 }
    autoreleasepool { settings.window.close() }
    pump(0.05)
    check("its red button closes it, and it is there to open again", closed == 1 && window != nil && !settings.window.isReleasedWhenClosed, "\(closed)")
    check("nothing was shown", NSApp.windows.allSatisfy { !$0.isVisible })
}
