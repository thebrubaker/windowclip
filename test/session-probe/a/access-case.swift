import Foundation

/// Accessibility is asked for once ever, in macOS's words, after a take whose picked window
/// stayed behind others: never before it is saved, and never by a copy that doesn't paste.
@MainActor func accessCases(_ s: SessionController, _ w: CapturableWindow, scratch: String) {
    let sink = quickSetup(s, scratch: scratch) { nil }
    defer { Recorder.measuring = 0 }
    /// A picked take, saved. What had been asked while it recorded, and then in all.
    func take(leftBehind: Bool = true, of target: CaptureTarget? = nil, then: () -> Void = {}) -> (during: Int, after: Int) {
        let before = sink.order.count
        s.toggle()
        picked(s, target ?? .window(w))
        if leftBehind { s.stayedBehind(w) }
        pump(3.3)
        let during = sink.order.count - before
        s.toggle()
        pump(0.3)
        then()
        pump(0.5)
        return (during, sink.order[before...].filter { $0 == "ask" }.count)
    }

    (sink.access, sink.asked) = (false, false)
    var got = take(leftBehind: false)
    check("a take whose window came forward asks for nothing", got == (0, 0) && !sink.asked, "\(got)")
    s.toggle()
    pick(s, w)
    s.stayedBehind(w)
    s.requestCancel()
    pump(0.2)
    check("nor does one called off in the countdown", !sink.asked, "asked=\(sink.asked)")
    got = take(of: .display(CapturableDisplay(id: 1, name: "Probe Display", isMain: true, sizeInPoints: CGSize(width: 2560, height: 1440))))
    check("nor one of a screen, picked while a window was still on its way", got == (0, 0) && !sink.asked, "\(got)")
    Recorder.measuring = 0.6
    got = take { s.toggle(); pick(s, w) }
    Recorder.measuring = 0
    check("nor over the next take, and that doesn't count as asking", got == (0, 0) && !sink.asked, "\(got)")
    pump(4.7)
    check("which goes on recording, however late the last one was measured", s.phase == .recording, "phase=\(s.phase)")
    s.toggle()
    pump(0.5)

    got = take()
    check("one whose window stayed behind asks macOS once it is saved", got == (0, 1) && sink.asked, "\(got)")
    check("and the log says why", logLines().contains { $0.contains("its window stayed behind others") && $0.contains("asking macOS, this once") }, logLines().last { $0.contains("stayed behind") } ?? "no line")
    got = take()
    check("and never again", got == (0, 0), "\(got)")

    (sink.access, sink.asked) = (true, false)
    got = take()
    check("with the permission there is nothing to ask", got == (0, 0) && !sink.asked, "\(got)")

    var asks = 0
    s.effects = .live(pastes: false)
    s.effects.askToPaste = { asks += 1 }
    got = take()
    check("a copy that never pastes (the dev identity) never asks", asks == 0 && !s.effects.canPaste(), "\(asks)")
    s.effects = sink.effects
}
