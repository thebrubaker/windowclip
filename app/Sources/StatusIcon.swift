// The menu bar icon. A click does what ⌥⌘R does, and a right click or a control-click
// opens a short menu.

import AppKit

@MainActor
final class StatusIcon: NSObject {
    /// Clicked, with the icon's place in CGWindowList's space when a pointer did it.
    var onClick: (CGRect?) -> Void = { _ in }
    var onSettings: () -> Void = {}
    /// Nil when there is nothing to allow.
    var allowAccessibility: () -> (() -> Void)? = { nil }
    /// Nil on a Mac that isn't set up to send its voice to another.
    var voice: () -> (isOn: Bool, toggle: () -> Void)? = { nil }

    private var item: NSStatusItem?
    private var isLit = false

    func install(_ identity: AppIdentity = .current) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button { dress(button, identity) }
        self.item = item
    }

    func dress(_ button: NSStatusBarButton, _ identity: AppIdentity) {
        button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: identity.name)
        if !identity.statusTitle.isEmpty {
            button.title = identity.statusTitle
            button.imagePosition = .imageLeading
        }
        button.target = self
        button.action = #selector(pressed(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        // VoiceOver's press is the click. It has no right button, so the menu is an action beside it.
        let menu = NSAccessibilityCustomAction(name: "Menu") { [weak self] in
            MainActor.assumeIsolated { self?.openMenu() }
            return true
        }
        button.setAccessibilityCustomActions([menu])
        button.cell?.setAccessibilityCustomActions([menu])
    }

    /// Lit while choosing, as macOS lights an icon whose menu is open.
    func light(_ isOn: Bool) {
        guard isOn != isLit else { return }
        isLit = isOn
        // Later, because the button puts its own light out as a click ends.
        DispatchQueue.main.async { [weak self] in self?.item?.button?.highlight(isOn) }
    }

    // MARK: - Pressing it

    enum Press: Equatable { case click, menu }

    /// A press from the keyboard or VoiceOver has no mouse event, and is a click.
    static func press(_ event: NSEvent?) -> Press {
        switch event?.type {
        case .rightMouseDown?, .rightMouseUp?: return .menu
        case .leftMouseDown?, .leftMouseUp?: return event!.modifierFlags.contains(.control) ? .menu : .click
        default: return .click
        }
    }

    @objc func pressed(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        guard Self.press(event) == .click else { return openMenu() }
        let isMouse = event?.type == .leftMouseUp || event?.type == .leftMouseDown
        onClick(isMouse ? Self.place(button.window?.frame ?? .zero, clickedAt: NSEvent.mouseLocation, on: NSScreen.screens.map(\.frame)) : nil)
    }

    /// With several displays every menu bar has the icon, and AppKit knows of one. The pointer
    /// says which was clicked. Takes AppKit's coordinates and gives CGWindowList's.
    static func place(_ frame: CGRect, clickedAt p: CGPoint, on screens: [CGRect]) -> CGRect? {
        guard let main = screens.first, let screen = screens.first(where: { NSMouseInRect(p, $0, false) }) else { return nil }
        var place = frame
        if !NSMouseInRect(p, frame, false) {
            let size = CGSize(width: max(frame.width, 24), height: max(frame.height, 24, screen.maxY - p.y + 1))
            place = CGRect(x: p.x - size.width / 2, y: screen.maxY - size.height, width: size.width, height: size.height)
        }
        return CGRect(x: place.minX, y: main.maxY - place.maxY, width: place.width, height: place.height)
    }

    // MARK: - The menu

    /// Made each time it opens, so it never shows what was true before. Given to the item
    /// only while it is open: an item that keeps a menu opens it on any click.
    func openMenu() {
        guard let item else { return }
        item.menu = menu()
        item.button?.performClick(nil)
        item.menu = nil
    }

    func menu(_ identity: AppIdentity = .current) -> NSMenu {
        let menu = NSMenu()
        if let voice = voice() {
            let send = row(VoiceCopy.sendToggle, #selector(toggleVoice))
            send.state = voice.isOn ? .on : .off
            menu.addItem(send)
            menu.addItem(.separator())
        }
        menu.addItem(row("Settings…", #selector(openSettings), key: ","))
        if allowAccessibility() != nil { menu.addItem(row("Allow Accessibility…", #selector(allow))) }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(identity.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return menu
    }

    private func row(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openSettings() { onSettings() }
    @objc private func allow() { allowAccessibility()?() }
    @objc private func toggleVoice() { voice()?.toggle() }
}
