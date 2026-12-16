import Foundation

// The mic list through the real SessionController and Recorder: a listed mic is
// handed to the recorder by its unique ID, a quick take with none of the list
// connected records nothing, a window take records without a mic, and another
// Mac's voice skips the list. The probe is the dev identity, which records no
// mic, so every recorder here gets RECORDER_NO_AUDIO=1 whatever the list says.

@MainActor final class ProbeRemoteVoice: QuickVoiceRoute {
    var ended: [Int] = []
    func beginQuickTake(_ take: Int) -> QuickVoice { .remote(source: "stream:/tmp/wc-probe-voice.sock", from: "probe") }
    func endQuickTake(_ take: Int) { ended.append(take) }
}

@MainActor func micListCasesB(_ s: SessionController, pill: PillController, scratch: String) {
    let dir = voiceEnvSetup(scratch)
    setenv("RECORDER_MIC", "inherited-uid", 1)
    defer { voiceEnvTeardown(); unsetenv("RECORDER_MIC"); s.micChoice = { .systemDefault }; s.voiceRoute = nil }
    let sink = quickSetup(s, scratch: scratch, command: { nil })
    s.voiceRoute = nil
    let fm = FileManager.default
    func envFiles() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: dir)) ?? []) }
    func newEnv(since before: Set<String>) -> [String]? {
        let made = envFiles().subtracting(before)
        guard made.count == 1, let name = made.first else { return nil }
        return envEntries(fm.contents(atPath: "\(dir)/\(name)"))
    }
    let mv7: MicChoice = .device(uid: "probe-uid-mv7", name: "Shure MV7", label: "MV7")
    let nothing: MicChoice = .none(reason: "MV7 and Lav not connected", wanted: ["MV7", "Lav"])

    s.micChoice = { mv7 }
    var before = envFiles()
    s.quickToggle(); pump(0.8)
    let label = pill.mic?.label
    let recording = s.phase == .recording
    s.quickToggle(); pump(1.2)
    let listed = newEnv(since: before)
    check("a listed mic: the quick take records, its recorder gets the mic's ID in place of the inherited one",
          recording && listed?.filter { $0.hasPrefix("RECORDER_MIC=") } == ["RECORDER_MIC=probe-uid-mv7"],
          "recording=\(recording) \(listed?.filter { $0.hasPrefix("RECORDER_MIC") } ?? ["<no recorder>"])")
    check("and the pill shows its label from the start", label == "MV7", "label=\(label ?? "nil")")
    check("and the take line names it", lastTakeLine().contains(" mic=MV7 (Shure MV7)"), lastTakeLine())

    s.micChoice = { nothing }
    before = envFiles()
    let sounds = sink.sounds.count
    let quickFolder = "\(scratch)/quick"
    let takesBefore = Set((try? fm.subpathsOfDirectory(atPath: quickFolder)) ?? [])
    s.quickToggle(); pump(0.8)
    check("none of the list connected: the quick take starts no recorder", envFiles() == before,
          "\(envFiles().subtracting(before))")
    check("and the session is idle again, with Esc let go", s.phase == .idle && !HotkeyManager.shared.held.contains(.escape),
          "phase=\(s.describe(s.phase)) escHeld=\(HotkeyManager.shared.held.contains(.escape))")
    check("and it beeps once and shows the No mic pill", sink.sounds.count == sounds + 1 && pill.states.last == "noMic",
          "sounds=\(sink.sounds.suffix(2)) states=\(pill.states.suffix(3))")
    Log.flush()
    let log = (try? String(contentsOf: Log.fileURL, encoding: .utf8)) ?? ""
    check("and the log says why", log.contains("quick take refused, no mic (MV7 and Lav not connected)"), "no refusal line")
    let takesAfter = Set((try? fm.subpathsOfDirectory(atPath: quickFolder)) ?? [])
    check("and nothing new lands in the quick folder", takesAfter == takesBefore, "\(takesAfter.subtracting(takesBefore))")

    s.micChoice = { mv7 }
    s.quickToggle(); pump(0.8)
    check("the next quick take, with the MV7 back, records", s.phase == .recording, "phase=\(s.describe(s.phase))")
    s.quickToggle(); pump(1.2)

    var asked = 0
    s.micChoice = { asked += 1; return nothing }
    s.voiceRoute = ProbeRemoteVoice()
    before = envFiles()
    s.quickToggle(); pump(0.8)
    let streamed = s.phase == .recording
    s.quickToggle(); pump(1.2)
    let voiceEnv = newEnv(since: before)
    check("another Mac's voice skips the list: not refused, and the list is never read", streamed && asked == 0,
          "recording=\(streamed) asked=\(asked)")
    check("and its recorder gets the stream and no mic ID",
          voiceEnv?.contains("RECORDER_AUDIO_SOURCE=stream:/tmp/wc-probe-voice.sock") == true
            && voiceEnv?.contains { $0.hasPrefix("RECORDER_MIC=") } == false,
          "\(voiceEnv?.filter { $0.hasPrefix("RECORDER_") } ?? ["<no recorder>"])")
    s.voiceRoute = nil
    pump(4.0)

    s.micChoice = { nothing }
    before = envFiles()
    let window = URL(fileURLWithPath: "\(scratch)/miclist-window.mp4")
    startWindowTake(s, CapturableWindow(id: 5583, app: "Onlook"), source: .human, output: window) { _ in }
    pump(3.6)
    let warning = pill.mic
    check("a window take with none of the list connected still records, with No mic and no label slot",
          s.phase == .recording && warning?.status == .none(reason: "MV7 and Lav not connected") && warning?.showsLabel == false,
          "phase=\(s.describe(s.phase)) mic=\(warning.map { "\($0.status) label=\($0.showsLabel)" } ?? "nil")")
    s.requestStop { _ in }; pump(1.0)
    let windowEnv = newEnv(since: before)
    check("and its recorder gets no mic ID and RECORDER_NO_AUDIO",
          windowEnv?.contains("RECORDER_NO_AUDIO=1") == true && windowEnv?.contains { $0.hasPrefix("RECORDER_MIC=") } == false,
          "\(windowEnv?.filter { $0.hasPrefix("RECORDER_") } ?? ["<no recorder>"])")
    check("and the take is saved", fm.fileExists(atPath: window.path), window.path)
    pump(4.0)

    s.micChoice = { mv7 }
    before = envFiles()
    startWindowTake(s, CapturableWindow(id: 5583, app: "Onlook"), source: .agent(label: "Claude"), output: URL(fileURLWithPath: "\(scratch)/miclist-agent.mp4")) { _ in }
    pump(3.6)
    let agentMeter = pill.mic
    s.requestStop { _ in }; pump(1.0)
    check("an agent's window take uses the listed mic too, with no meter as before",
          newEnv(since: before)?.filter { $0.hasPrefix("RECORDER_MIC=") } == ["RECORDER_MIC=probe-uid-mv7"] && agentMeter == nil,
          "meter=\(agentMeter == nil ? "none" : "shown")")
    pump(4.0)
}
