import Foundation

// Remote voice through the real SessionController and Recorder: a quick take
// uses the stream only with a sender linked (and the extra check, when one is set, saying yes), and every
// other quick take's recorder gets exactly today's environment, byte for byte.

final class ProbeScreenSharing: ScreenSharingCheck {
    var live = false
    var asked = 0
    func isLive(from address: String) -> Bool { asked += 1; return live }
}

final class MuteCapture: VoiceCapture {
    func start(_ deliver: @escaping (Int64, [Int16]) -> Void, lost: @escaping (String) -> Void) {}
    func stop() {}
}

@MainActor func voiceCasesB(_ s: SessionController, scratch: String) {
    let dir = voiceEnvSetup(scratch)
    defer { voiceEnvTeardown() }
    _ = quickSetup(s, scratch: scratch, command: { nil })
    let fm = FileManager.default
    let inherited = "RECORDER_AUDIO_SOURCE=inherited:probe"

    s.voiceRoute = nil
    let plain = quickTakeEnv(s, dir: dir)
    exportEnv(plain, as: "quick-plain.env")
    check("no receiver: the quick take's recorder keeps the RECORDER_AUDIO_SOURCE the app inherited",
          envEntries(plain).contains(inherited), "\(envEntries(plain).filter { $0.hasPrefix("RECORDER_") })")
    check("no receiver: the take line says nothing about voice", !lastTakeLine().contains("voice="), lastTakeLine())

    let sockets = URL(fileURLWithPath: "\(scratch)/voice", isDirectory: true)
    try? fm.createDirectory(at: sockets, withIntermediateDirectories: true)
    let screenSharing = ProbeScreenSharing()
    let receiver = VoiceReceiver(config: .init(listen: "127.0.0.1", port: 0, allow: ["127.0.0.1"]),
                                 socketDirectory: sockets, screenSharing: screenSharing) { Log.write($0.hasPrefix("take ") ? "take" : "voice", $0) }
    try! receiver.start()
    s.voiceRoute = RemoteVoiceRoute(receiver: receiver)

    let noLink = quickTakeEnv(s, dir: dir)
    check("a receiver, no sender: the recorder's environment is today's, byte for byte", noLink != nil && noLink == plain,
          "\(envEntries(noLink).count) entries vs \(envEntries(plain).count)")
    check("and the take line says voice=local (no sender linked)", lastTakeLine().hasSuffix(" voice=local (no sender linked)"), lastTakeLine())

    screenSharing.live = true
    let noLinkSharing = quickTakeEnv(s, dir: dir)
    check("Screen Sharing live but no sender: today's environment, byte for byte", noLinkSharing != nil && noLinkSharing == plain,
          "\(envEntries(noLinkSharing).count) entries")

    screenSharing.live = false
    let link = tcpConnect("127.0.0.1", receiver.boundPort)
    VoiceSender(fd: link, name: "Probe Mic (fake m3)", epoch: { 0xE1 }, capture: MuteCapture()).start()
    let linkedBy = Date().addingTimeInterval(2)
    while !receiver.linked && Date() < linkedBy { pump(0.05) }
    check("a sender links to the receiver", receiver.linked, "port \(receiver.boundPort)")
    let unguarded = quickTakeEnv(s, dir: dir)
    check("a sender linked, no Screen Sharing: today's environment, byte for byte", unguarded != nil && unguarded == plain,
          "\(envEntries(unguarded).count) entries")
    check("and the take line gives the reason", lastTakeLine().hasSuffix(" voice=local (sender linked, no Screen Sharing from 127.0.0.1)"), lastTakeLine())

    screenSharing.live = true
    let streamed = quickTakeEnv(s, dir: dir)
    let source = envEntries(streamed).first { $0.hasPrefix("RECORDER_AUDIO_SOURCE=") } ?? "<none>"
    let expected = "RECORDER_AUDIO_SOURCE=stream:\(sockets.path)/voice-\(getpid())-"
    check("a sender linked and Screen Sharing live: the recorder gets the stream in place of the inherited value",
          source.hasPrefix(expected) && source.hasSuffix(".sock"), source)
    check("and nothing else in its environment differs from today's",
          envEntries(streamed).filter { !$0.hasPrefix("RECORDER_AUDIO_SOURCE=") } == envEntries(plain).filter { !$0.hasPrefix("RECORDER_AUDIO_SOURCE=") },
          "\(envEntries(streamed).count) entries")
    check("the take line says voice=remote", lastTakeLine().hasSuffix(" voice=remote (from: 127.0.0.1)"), lastTakeLine())
    let left = ((try? fm.contentsOfDirectory(atPath: sockets.path)) ?? [])
    check("a recorder that never connected leaves no take socket once its take ends", left.isEmpty, "\(left)")
    pump(4.0)

    let asked = screenSharing.asked
    let window = URL(fileURLWithPath: "\(scratch)/voice-window.mp4")
    let before = Set((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
    startWindowTake(s, CapturableWindow(id: 5583, app: "Onlook"), source: .agent(label: "Claude"), output: window) { _ in }
    pump(3.6); s.requestStop { _ in }; pump(1.0)
    let windowEnv = Set((try? fm.contentsOfDirectory(atPath: dir)) ?? []).subtracting(before).first.map { fm.contents(atPath: "\(dir)/\($0)") } ?? nil
    check("a window take, sender linked and Screen Sharing live: never asks, no stream, the inherited value kept",
          screenSharing.asked == asked && envEntries(windowEnv).contains(inherited) && !lastTakeLine().contains("voice="),
          "asked \(asked) → \(screenSharing.asked); \(lastTakeLine())")
    pump(4.0)

    receiver.stop()
    s.voiceRoute = nil
}
