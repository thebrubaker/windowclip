import Foundation

// Recent Recordings holds what was recorded to keep (DIG-3079): a quick take is
// sent as it is saved and its video goes days later, so it never enters the list,
// whichever way it ends.
@MainActor func recentsCasesB(scratch: String) {
    let fm = FileManager.default
    let window = CapturableWindow(id: 5583, app: "Onlook")
    let recents = { RecentRecordings.shared.saved }
    let quickTakes = {
        Set(((try? fm.contentsOfDirectory(atPath: "\(scratch)/quick")) ?? []).filter { $0.hasSuffix(".mp4") && !$0.hasPrefix(".") })
    }

    let s = SessionController(pill: PillController())
    var before = recents()
    let kept = "\(scratch)/recents-kept.mp4"
    startWindowTake(s, window, source: .human, output: URL(fileURLWithPath: kept)) { _ in }
    pump(3.6); s.requestStop { _ in }; pump(1.0)
    check("an ordinary recording enters the recents", recents() == before + [kept], "+\(recents().dropFirst(before.count))")

    before = recents()
    for (name, command) in [("sent by its command", standInCommand(scratch)), ("with no command", nil), ("whose command failed", "false")] as [(String, String?)] {
        let sink = quickSetup(s, scratch: scratch, command: { command })
        let files = quickTakes()
        s.quickToggle(); pump(1.2); s.quickToggle(); pump(2.0)
        check("a quick take \(name) is saved and copied, and stays out",
              quickTakes().subtracting(files).count == 1 && sink.copies.count == 1 && recents() == before,
              "new=\(quickTakes().subtracting(files).count) copies=\(sink.copies.count) recents+\(recents().count - before.count)")
        pump(4.7)
    }

    // Each quit gets its own session: nothing runs after shutdown().
    let quitting = SessionController(pill: PillController())
    _ = quickSetup(quitting, scratch: scratch, command: { nil })
    let files = quickTakes()
    quitting.quickToggle(); pump(1.2); quitting.shutdown()
    check("a quick take saved by quitting stays out", quickTakes().subtracting(files).count == 1 && recents() == before,
          "new=\(quickTakes().subtracting(files).count) recents+\(recents().count - before.count)")

    let quittingOrdinary = SessionController(pill: PillController())
    let quit = "\(scratch)/recents-quit.mp4"
    startWindowTake(quittingOrdinary, window, source: .human, output: URL(fileURLWithPath: quit)) { _ in }
    pump(3.6); quittingOrdinary.shutdown()
    check("an ordinary one saved by quitting enters", recents() == before + [quit], "+\(recents().dropFirst(before.count))")
}
