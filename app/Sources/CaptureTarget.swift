import AppKit
import CoreGraphics

struct CapturableDisplay: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let name: String
    let isMain: Bool
    let sizeInPoints: CGSize
}

enum DisplayEnumerator {
    static func list() -> [CapturableDisplay] {
        let mainID = CGMainDisplayID()
        let displays = NSScreen.screens.compactMap { screen -> CapturableDisplay? in
            guard let id = screen.displayID else { return nil }
            return CapturableDisplay(id: id, name: screen.localizedName, isMain: id == mainID, sizeInPoints: screen.frame.size)
        }
        return displays.filter(\.isMain) + displays.filter { !$0.isMain }
    }

    static func display(id: CGDirectDisplayID) -> CapturableDisplay? {
        list().first { $0.id == id }
    }

    /// The display the pointer is on; the main display if it's on none.
    static func underPointer() -> CapturableDisplay? {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(location, $0.frame, false) }
        let id = screen?.displayID ?? CGMainDisplayID()
        return display(id: id) ?? list().first
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

enum CaptureTarget: Equatable {
    case window(CapturableWindow)
    case display(CapturableDisplay)

    var recorderArgument: String {
        switch self {
        case let .window(window): return String(window.id)
        case let .display(display): return "display:\(display.id)"
        }
    }

    var label: String {
        switch self {
        case let .window(window): return window.app
        case let .display(display): return display.name
        }
    }

    var isDisplay: Bool {
        if case .display = self { return true }
        return false
    }
}
