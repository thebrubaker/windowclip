import AppKit

// Trees that chose from a grid of thumbnails, before pointing.

struct CapturableWindow: Identifiable, Equatable {
    let id: CGWindowID
    let app: String
    let title: String
    let pid: pid_t
    let bounds: CGRect
    var subtitle: String { title }
    var icon: NSImage? { nil }
}

enum WindowEnumerator {
    static func list() -> [CapturableWindow] { [] }
}

func pointingCases() {}
@MainActor func frontCases() {}
@MainActor func pickerCases() { print("  SKIP  choosing: this tree picks from a grid") }
@MainActor func stallCase() {}
@MainActor func stallChild() -> Never { finish() }
@MainActor func barCases() {}
@MainActor func exitCases() {}
@MainActor func placeCases() {}
