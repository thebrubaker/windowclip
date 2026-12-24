import AppKit

/// With no Screen Recording permission there is nothing to choose from, so choosing
/// never starts: a session left picking with nothing on screen would eat the next press.
@MainActor func gateCases(_ s: SessionController) {
    let before = PickerController.shows
    var asked = 0
    s.canRecordScreen = { asked += 1; return false }
    s.toggle()
    check("no permission: the hotkey starts no choosing", s.phase == .idle && PickerController.shows == before && asked == 1,
          "phase=\(s.phase) shows=\(PickerController.shows - before) asked=\(asked)")
    s.pickScreen()
    check("no permission: nor does Record Entire Screen", s.phase == .idle && PickerController.shows == before && asked == 2,
          "phase=\(s.phase) shows=\(PickerController.shows - before) asked=\(asked)")
    s.canRecordScreen = { true }
    s.toggle()
    check("with it, the hotkey starts choosing", s.phase == .picking && PickerController.shows == before + 1,
          "phase=\(s.phase) shows=\(PickerController.shows - before)")
    s.toggle()
    check("and a second press ends it", s.phase == .idle, "phase=\(s.phase)")
}
