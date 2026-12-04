// EventForwarder — a quick take's clicks and scrolls, for the recorder's events sidecar.
//
// A global monitor for mouse buttons and the scroll wheel. AppKit asks for
// Accessibility only to monitor key events, and no key event is monitored here.
// It never sees events sent to this app, so a click on the pill stays out.
// Each event becomes one line on the recorder's stdin; the recorder owns the
// clock (the take's first frame) and the mapping to video pixels.

import AppKit

@MainActor
final class EventForwarder {
    static let mask: NSEvent.EventTypeMask = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp, .scrollWheel,
    ]

    private let output: FileHandle
    private var monitor: Any?

    init(writingTo output: FileHandle) {
        self.output = output
        // The recorder can exit first; a write after that must fail, not raise SIGPIPE.
        _ = fcntl(output.fileDescriptor, F_SETNOSIGPIPE, 1)
        monitor = NSEvent.addGlobalMonitorForEvents(matching: Self.mask) { [weak self] event in
            guard let line = Self.line(for: event) else { return }
            MainActor.assumeIsolated { self?.send(line) }
        }
    }

    /// `down <ts> <x> <y> <button> <clicks>`, `up <ts> <x> <y> <button>` or
    /// `scroll <ts> <x> <y>`: `ts` is the event's own time in host-clock seconds,
    /// x and y are global points from the top-left of the main display.
    nonisolated static func line(type: NSEvent.EventType, timestamp: TimeInterval, location: CGPoint,
                                 clickCount: Int) -> String? {
        let at = String(format: "%.6f %.2f %.2f", timestamp, location.x, location.y)
        switch type {
        case .leftMouseDown: return "down \(at) left \(clickCount)"
        case .rightMouseDown: return "down \(at) right \(clickCount)"
        case .otherMouseDown: return "down \(at) other \(clickCount)"
        case .leftMouseUp: return "up \(at) left"
        case .rightMouseUp: return "up \(at) right"
        case .otherMouseUp: return "up \(at) other"
        case .scrollWheel: return "scroll \(at)"
        default: return nil
        }
    }

    nonisolated static func line(for event: NSEvent) -> String? {
        let location = event.cgEvent?.location ?? CGPoint(
            x: event.locationInWindow.x,
            y: (NSScreen.screens.first?.frame.height ?? 0) - event.locationInWindow.y
        )
        let clicks = event.type == .scrollWheel ? 0 : event.clickCount
        return line(type: event.type, timestamp: event.timestamp, location: location, clickCount: clicks)
    }

    private func send(_ line: String) {
        guard monitor != nil else { return }
        let data = Data((line + "\n").utf8)
        data.withUnsafeBytes { _ = write(output.fileDescriptor, $0.baseAddress, $0.count) }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        try? output.close()
    }
}
