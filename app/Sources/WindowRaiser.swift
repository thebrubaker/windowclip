// Brings a window someone picked to the front, with the keyboard, since it is the one
// they go on to use. Chrome also stops drawing a window once it is covered, so a covered
// one would record as a still picture.

import AppKit
import ApplicationServices

@MainActor
struct WindowRaiser {
    /// Front to back.
    var windows: () -> [CapturableWindow] = { WindowEnumerator.list() }
    var frontApp: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    /// Asks for that exact window. Nil when macOS took the request, else why it couldn't.
    var raise: (CapturableWindow) async -> String? = byAccessibility
    var activate: (pid_t, NSApplication.ActivationOptions) -> Void = {
        NSRunningApplication(processIdentifier: $0)?.activate(options: $1)
    }
    /// Seconds given to each way of doing it.
    var patience: TimeInterval = 0.5

    /// Whether it is in front in the end.
    func bringForward(_ window: CapturableWindow) async -> Bool {
        if isInFront(window) { return true }
        let began = ProcessInfo.processInfo.systemUptime
        let name = "\(window.app) window \(window.id)"
        func arrived() -> Bool {
            note("\(name) in front after \(Int((ProcessInfo.processInfo.systemUptime - began) * 1000)) ms")
            return true
        }

        var trouble = await raise(window)
        if trouble == nil {
            if await settles({ isInFront(window, butForItsOwn: true) }) { return arrived() }
            trouble = "it didn't come forward"
        }

        // The app can still be brought forward, but it chooses which of its windows leads.
        let leads = windows().first { $0.pid == window.pid }?.id == window.id
        activate(window.pid, leads ? [] : .activateAllWindows)
        if await settles({ isInFront(window) }) { return arrived() }
        let rest = frontApp() == window.pid ? "its app came forward, with another window first" : "nor its app"
        note("couldn't bring \(name) to the front: \(trouble ?? ""); \(rest)")
        return false
    }

    /// `butForItsOwn` lets the app keep its own sheets and panels over the window.
    private func isInFront(_ window: CapturableWindow, butForItsOwn: Bool = false) -> Bool {
        let order = windows()
        guard frontApp() == window.pid, let place = order.firstIndex(where: { $0.id == window.id }) else { return false }
        return place == 0 || butForItsOwn && order[..<place].allSatisfy { $0.pid == window.pid }
    }

    private func settles(_ done: () -> Bool) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + patience
        while !done() {
            guard ProcessInfo.processInfo.systemUptime < end else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// Uses the Accessibility permission if the app has it, and never asks for it. Off the
    /// main thread, because an app that has hung takes its time to answer.
    private nonisolated static func byAccessibility(_ window: CapturableWindow) async -> String? {
        guard AXIsProcessTrusted() else { return "no Accessibility permission" }
        // Private, and the only link from a window's number to its Accessibility element.
        typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else {
            return "this macOS has no _AXUIElementGetWindow"
        }
        let getWindow = unsafeBitCast(found, to: GetWindow.self)
        let (pid, id) = (window.pid, window.id)

        return await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            var list: CFTypeRef?
            let asked = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
            guard asked == .success else { return "the app didn't answer (\(asked.rawValue))" }
            let element = (list as? [AXUIElement] ?? []).first {
                var number: CGWindowID = 0
                return getWindow($0, &number) == .success && number == id
            }
            guard let element else { return "the app doesn't list it" }
            AXUIElementSetMessagingTimeout(element, 0.5)
            let raised = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
            guard raised == .success else { return "the app wouldn't raise it (\(raised.rawValue))" }
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            let led = AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            return led == .success ? nil : "the app wouldn't come forward (\(led.rawValue))"
        }.value
    }
}
