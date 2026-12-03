import Foundation

// ⌘⇧; takes drive the pill's meter from the real Recorder.swift's mic and level
// lines; every take starts from a fresh meter, and ordinary takes get none.
@MainActor func micCasesB(_ s: SessionController, pill: PillController, scratch: String) {
    _ = quickSetup(s, scratch: scratch, command: { nil })
    setenv("STANDIN_ARM_DELAY", "0.6", 1)
    setenv("STANDIN_MIC", "mic open Probe Mic|level -40.0|bogus line|mic silent", 1)
    defer { unsetenv("STANDIN_ARM_DELAY"); unsetenv("STANDIN_MIC") }

    s.quickToggle(); pump(1.2)
    let first = pill.mic
    let expected = (-40.0 - PillMic.floorDBFS) / (PillMic.ceilingDBFS - PillMic.floorDBFS)
    check("quick take's pill shows the mic the recorder opened, its level and silence",
          first?.deviceName == "Probe Mic" && first?.status == .silent && abs((first?.levels.last ?? -1) - expected) < 0.001,
          "name=\(first?.deviceName ?? "nil") status=\(String(describing: first?.status)) last=\(first?.levels.last ?? -1)")
    s.quickToggle(); pump(2.0); pump(4.7)

    let plain = URL(fileURLWithPath: "\(scratch)/after-mic.mp4")
    startWindowTake(s, CapturableWindow(id: 5583, app: "Onlook"), source: .human, output: plain) { _ in }
    pump(3.6)
    check("an ordinary take after a quick take shows no meter, though its recorder prints mic lines",
          pill.mic == nil, "pill.mic=\(pill.mic.map { "\($0.deviceName ?? "nil") \($0.status)" } ?? "nil")")
    s.requestStop { _ in }; pump(1.0); pump(4.0)

    setenv("STANDIN_MIC", "mic none probe has no mic", 1)
    s.quickToggle(); pump(1.2)
    let second = pill.mic
    check("the next quick take starts a fresh meter: no name or levels carried over",
          second != nil && second !== first && second?.status == .none(reason: "probe has no mic")
            && second?.deviceName == nil && second?.levels.allSatisfy({ $0 == 0 }) == true,
          "status=\(String(describing: second?.status)) name=\(second?.deviceName ?? "nil") fresh=\(second !== first)")
    s.quickToggle(); pump(2.0); pump(4.7)
    escCasesB(s, pill: pill, scratch: scratch)
}
