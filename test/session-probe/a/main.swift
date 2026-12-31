import AppKit
import Foundation

// Probe A: does anything an agent request asked for reach the next hotkey take?
// Outputs point at files that exist: the session treats a missing file as a failed take.
@MainActor func probeA() {
    let scratch = CommandLine.arguments[1]
    configureLogging(scratch)
    isolateHome(scratch)
    let agentOut = URL(fileURLWithPath: "\(scratch)/agent.mp4")
    FileManager.default.createFile(atPath: agentOut.path, contents: Data("agent".utf8))
    Recorder.defaultPath = "\(scratch)/recording-DEFAULT.mp4"
    FileManager.default.createFile(atPath: Recorder.defaultPath, contents: Data("default".utf8))
    let pill = PillController()
    let s = SessionController(pill: pill)
    let w = CapturableWindow(id: 5583, app: "Onlook")
    // SESSION_PROBE_CASES=linger: how long a saved pill stays, alone.
    if ProcessInfo.processInfo.environment["SESSION_PROBE_CASES"] == "linger" { return lingerCases(w, scratch: scratch) }
    // SESSION_PROBE_CASES=ends: when the quick-take keys end a take rather than start one, alone.
    if ProcessInfo.processInfo.environment["SESSION_PROBE_CASES"] == "ends" { return endsCases(s, w, scratch: scratch) }
    let agentBG = Background(id: "Harbour/2D-boats-at-rest.png", url: URL(fileURLWithPath: "/bg/2D.png"))

    startWindowTake(s, w, source: .agent(label: "Claude"), output: agentOut, background: agentBG) { _ in }
    pump(3.4); s.requestStop { _ in }; pump(4.7)
    let status = s.statusPayload()
    check("status after an agent take", (status["source"] as? String) == "human",
          "source=\(status["source"] ?? "-") background=\(status["background"] ?? "-")")

    hotkeyTake(s, w)
    let take = Recorder.prepares.last!
    check("hotkey take output", take.output == Recorder.defaultPath, take.output)
    check("hotkey take background", take.background == "/bg/1B.png", take.background)
    check("hotkey take pill source", pill.shownSources.last == "human", pill.shownSources.last ?? "-")

    hotkeyTake(s, w)
    check("second hotkey take output", Recorder.prepares.last!.output == Recorder.defaultPath, Recorder.prepares.last!.output)
    screenTakeThenHotkeyTake(s, pill, w, scratch: scratch)
    gateCases(s)
    frontCases(s, w, scratch: scratch)
    devCommandCases(s, w)
    stateFileCases(s, w, scratch: scratch)
    iconCases(s, w)
    backgroundChangeCases(s, scratch: scratch)
    quickCases(s, pill, w, scratch: scratch)
    endsCases(s, w, scratch: scratch)
    homeCases(s, pill: pill, scratch: scratch)
    pasteCases(s, pill, w, scratch: scratch)
    exitCases(s, pill, w, scratch: scratch)
    lingerCases(w, scratch: scratch)
    accessCases(s, w, scratch: scratch)
    for (i, p) in Recorder.prepares.enumerated() { print("      prepare[\(i)] output=\(p.output) bg=\(p.background)") }
    dumpLog()
}

MainActor.assumeIsolated { probeA() }
print(Probe.failures == 0 ? "probe A: all pass" : "probe A: \(Probe.failures) failing")
exit(Probe.failures == 0 ? 0 : 1)
