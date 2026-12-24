import AppKit

/// Only a person's pick may move a window: never a take an agent or the CLI starts,
/// a display, or giving up on choosing.
@MainActor func frontCases(_ s: SessionController, _ w: CapturableWindow, scratch: String) {
    var moved: [CGWindowID] = []
    s.bringForward = { moved.append($0.id) }
    defer { s.bringForward = { _ in } }
    let out = URL(fileURLWithPath: "\(scratch)/front.mp4")

    startWindowTake(s, w, source: .agent(label: "Claude"), output: out) { _ in }
    check("an agent's take moves no window", s.phase == .countdown && moved.isEmpty, "phase=\(s.phase) moved=\(moved)")
    s.requestCancel(); pump(0.2)
    startWindowTake(s, w, source: .human, output: out) { _ in }
    check("nor does one started from the command line for a person", s.phase == .countdown && moved.isEmpty, "phase=\(s.phase) moved=\(moved)")
    s.requestCancel(); pump(0.2)

    s.toggle(); s.toggle()
    check("nor does giving up on choosing", s.phase == .idle && moved.isEmpty, "phase=\(s.phase) moved=\(moved)")
    s.toggle()
    picker(of: s).onPick(.display(CapturableDisplay(id: 1, name: "Probe Display", isMain: true, sizeInPoints: CGSize(width: 2560, height: 1440))))
    check("nor does picking a display", s.phase == .countdown && moved.isEmpty, "phase=\(s.phase) moved=\(moved)")
    s.requestCancel(); pump(0.2)

    s.toggle()
    pick(s, w)
    check("picking a window asks for that window, once, and the countdown starts", s.phase == .countdown && moved == [w.id], "phase=\(s.phase) moved=\(moved)")
    s.requestCancel(); pump(0.2)
}
