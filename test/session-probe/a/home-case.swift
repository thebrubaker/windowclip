import Foundation

// A quick take with no folder goes in a folder per day under ~/<app name>, and the
// day and the name read the same whatever the user's calendar. A folder the file
// names stays one flat folder. Runs under -AppleLocale th_TH@calendar=buddhist.
@MainActor func homeCases(_ s: SessionController, pill: PillController, scratch: String) {
    let home = QuickRecordSettings.defaultHome.path
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = .current
    func at(_ day: Int, _ h: Int, _ m: Int, _ sec: Int) -> Date {
        gregorian.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: sec))!
    }
    let plain = DateFormatter()
    plain.dateFormat = "yyyy"
    check("control: this probe runs on a Buddhist calendar, so a calendar-following name would say 2569",
          Locale.current.calendar.identifier == .buddhist && plain.string(from: at(5, 14, 30, 12)) == "2569",
          "\(Locale.current.identifier) → \(plain.string(from: at(5, 14, 30, 12)))")

    let byDay = QuickRecordSettings()
    let paths = [at(5, 14, 30, 12), at(5, 23, 59, 59), at(6, 0, 0, 0)].map { byDay.outputURL(now: $0).path }
    check("no folder: a Gregorian folder per day under the home, the date kept in the name",
          paths == ["\(home)/2026-12-05/recording-2026-12-05-143012.mp4",
                    "\(home)/2026-12-05/recording-2026-12-05-235959.mp4",
                    "\(home)/2026-12-06/recording-2026-12-06-000000.mp4"], paths.joined(separator: " | "))

    let flat = QuickRecordSettings(folder: URL(fileURLWithPath: "\(scratch)/flat", isDirectory: true), prefix: "feedback-")
    check("a folder from the file stays one flat folder",
          flat.outputURL(now: at(5, 14, 30, 12)).path == "\(scratch)/flat/feedback-2026-12-05-143012.mp4",
          flat.outputURL(now: at(5, 14, 30, 12)).path)

    let override = QuickRecordSettings.homeOverride
    QuickRecordSettings.homeOverride = nil
    let real = QuickRecordSettings.defaultHome.path
    QuickRecordSettings.homeOverride = override
    check("the home is ~/<app name>", real == NSHomeDirectory() + "/" + AppIdentity.current.name, real)
    check("state and doctor say where takes go", byDay.payload["takesGoTo"] as? String == "\(home)/<yyyy-MM-dd>"
            && byDay.payload["folder"] is NSNull && flat.payload["takesGoTo"] as? String == "\(scratch)/flat",
          "\(byDay.payload["takesGoTo"] ?? "-") | \(flat.payload["takesGoTo"] ?? "-")")

    let sink = QuickSink()
    s.effects = sink.effects
    s.quickSettings = { QuickRecordSettings(enabled: true) }
    s.quickToggle(); pump(0.3)
    let output = Recorder.prepares.last!.output
    s.quickToggle(); pump(1.5)
    let today = "\(home)/\(dayStamp(Date()))/"
    check("a quick take with no folder lands in today's folder, which the session made",
          output.hasPrefix(today + "recording-") && FileManager.default.fileExists(atPath: output) && sink.copies == [output],
          "\(output) copies=\(sink.copies)")
    pump(4.7)
}
