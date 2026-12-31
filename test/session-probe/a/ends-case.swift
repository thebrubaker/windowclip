import Foundation

// `quickEndsTake` must say what `quickToggle` then does: Caps Lock pressed twice with no screen on
// goes through only when it ends a take.
@MainActor func endsCases(_ s: SessionController, _ w: CapturableWindow, scratch: String) {
    _ = quickSetup(s, scratch: scratch, command: { nil })
    func press(_ name: String, ends: Bool) {
        let phase = s.describe(s.phase), said = s.quickEndsTake, takes = Recorder.prepares.count
        s.quickToggle()
        let started = Recorder.prepares.count > takes
        check("quick keys \(name): \(ends ? "end the take" : "start one"), as quickEndsTake says", said == ends && started == !ends,
              "phase=\(phase) said=\(said) started=\(started)")
    }
    press("with nothing on", ends: false)
    pump(0.5); press("while recording", ends: true)
    pump(1.5); press("while a take is shown as saved", ends: false)
    pump(0.5); s.quickToggle(); pump(4.7)
    s.toggle(); press("while choosing", ends: false)
    pump(0.5); s.quickToggle(); pump(4.7)
    let takes = Recorder.prepares.count
    s.toggle(); pick(s, w); pump(0.5)
    let said = s.quickEndsTake, counting = s.describe(s.phase)
    s.quickToggle(); pump(0.5)
    check("quick keys in the countdown: end the take, as quickEndsTake says", said && s.phase == .idle,
          "phase=\(counting) then \(s.describe(s.phase)), \(Recorder.prepares.count - takes) prepared")
    pump(1)
}
