import AppKit

// Trees whose session records a window or a whole display (DIG-804).
struct CapturableWindow: Equatable { let id: CGWindowID; let app: String }

@MainActor final class PickerController {
    var onPick: (CaptureTarget) -> Void = { _ in }
    var onCancel: () -> Void = {}
    /// The last pick's, kept until the next time choosing starts.
    var exit: PickerExit?
    static var shows = 0
    static var icon: CGRect?
    func show() { Self.shows += 1 }
    func show(selectingScreens: Bool) { Self.shows += 1 }
    func show(icon: CGRect?) { Self.shows += 1; Self.icon = icon }
    func selectScreens() {}
    func close(cancelled: Bool) {}
}

@MainActor func pick(_ s: SessionController, _ w: CapturableWindow) { picked(s, .window(w)) }
@MainActor func picked(_ s: SessionController, _ target: CaptureTarget) {
    picker(of: s).exit = PickerExit()
    picker(of: s).onPick(target)
}

@MainActor func startWindowTake(
    _ s: SessionController, _ w: CapturableWindow, source: SessionSource, output: URL?,
    background: Background? = nil, completion: @escaping (SessionResult) -> Void
) {
    s.start(target: .window(w), source: source, output: output, background: background, completion: completion)
}
