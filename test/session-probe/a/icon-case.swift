import Foundation

/// A click on the menu bar icon is ⌥⌘R, with where the icon is.
@MainActor func iconCases(_ s: SessionController, _ w: CapturableWindow) {
    let place = CGRect(x: 1000, y: 0, width: 34, height: 25)
    let before = PickerController.shows
    s.toggle(icon: place)
    check("a click on the icon starts choosing, from where it is", s.phase == .picking && PickerController.icon == place && PickerController.shows == before + 1,
          "phase=\(s.phase) icon=\(String(describing: PickerController.icon))")
    s.toggle(icon: place)
    check("another ends it", s.phase == .idle, "phase=\(s.phase)")
    s.toggle()
    check("the shortcut opens it from no place", s.phase == .picking && PickerController.icon == nil, "icon=\(String(describing: PickerController.icon))")
    s.toggle()

    s.toggle(icon: place)
    pick(s, w)
    let wasCounting = s.phase == .countdown
    s.toggle(icon: place)
    let after = s.phase
    pump(3.4)
    check("a click during the countdown calls the take off", wasCounting && after == .idle && s.phase == .idle,
          "counting=\(wasCounting) after=\(after) later=\(s.phase)")
    s.toggle(icon: place)
    pick(s, w)
    pump(3.4)
    let wasRecording = s.phase == .recording
    s.toggle(icon: place)
    pump(0.5)
    check("one while recording stops it", wasRecording && s.phase == .saved, "recording=\(wasRecording) phase=\(s.phase)")
    s.toggle(icon: place)
    check("one on the Saved pill goes straight to choosing", s.phase == .picking && PickerController.icon == place, "phase=\(s.phase)")
    s.toggle()
}

/// Choosing a background republishes state.json, so a live doctor reports the take the next
/// press will make.
@MainActor func backgroundChangeCases(_ s: SessionController, scratch: String) {
    let url = URL(fileURLWithPath: "\(scratch)/state-bg.json")
    let before = Backgrounds.shared.current
    s.stateFile = StateFile(url: url, app: { ["identity": "probe"] })
    let chosen = Background(id: "Shore/2G-low-tide.png", url: URL(fileURLWithPath: "/bg/2G.png"))
    Backgrounds.shared.current = chosen
    s.backgroundsChanged()
    let body = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let next = (body?["session"] as? [String: Any])?["next"] as? [String: Any] ?? [:]
    check("a background chosen elsewhere is in the next take state.json reports", (next["background"] as? String) == chosen.id
          && (next["backgroundFrom"] as? String) == "saved", "\(next)")
    Backgrounds.shared.current = before
    s.stateFile = nil
}
