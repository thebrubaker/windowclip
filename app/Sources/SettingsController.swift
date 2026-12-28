// The settings window: AppKit's tabs in a toolbar, as a SwiftUI Settings scene
// builds, without the SwiftUI app lifecycle `main.swift` doesn't use.

import AppKit
import SwiftUI

@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    enum Pane: String, CaseIterable {
        case backgrounds, status

        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .backgrounds: "photo.on.rectangle"
            case .status: "waveform.path.ecg"
            }
        }
    }

    let backgrounds: BackgroundsModel
    private let permissions: SetupModel
    var onPermission: (PermissionKind, PermissionStatus) -> Void = { _, _ in }
    var onAccessibility: () -> Void = {}
    var onLog: () -> Void = {}
    var onClose: () -> Void = {}
    /// The setup window is up, and hiding the app would take it along.
    var leavesAnotherOpen: () -> Bool = { false }

    private(set) lazy var window = makeWindow()
    private let tabs = SettingsTabs()
    private var isPlaced = false

    init(store: Backgrounds, permissions: SetupModel) {
        backgrounds = BackgroundsModel(store: store)
        self.permissions = permissions
    }

    var isVisible: Bool { window.isVisible }

    /// `x,y,w,h` in top-left screen coordinates, for `screencapture -R`.
    var captureRegion: String? {
        guard let primary = NSScreen.screens.first else { return nil }
        let f = window.frame
        return "\(Int(f.minX)),\(Int(primary.frame.maxY - f.maxY)),\(Int(f.width)),\(Int(f.height))"
    }

    func show() {
        prepare()
        if !isPlaced { window.center() }
        isPlaced = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Everything but putting it on screen.
    func prepare(_ pane: Pane? = nil) {
        backgrounds.reload()
        _ = window
        if let pane { tabs.selectedTabViewItemIndex = Pane.allCases.firstIndex(of: pane)! }
        fit()
    }

    private func makeWindow() -> NSWindow {
        for pane in Pane.allCases {
            let item = NSTabViewItem(viewController: controller(for: pane))
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.settingsBackground
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.delegate = self
        tabs.onResize = { [weak self] in self?.fit() }
        return window
    }

    private func controller(for pane: Pane) -> NSViewController {
        let controller: NSViewController
        switch pane {
        case .backgrounds:
            controller = host(BackgroundsPane(model: backgrounds, window: { [weak self] in self?.window }))
        case .status:
            controller = host(StatusPane(model: permissions,
                                         onAction: { [weak self] in self?.onPermission($0, $1) },
                                         onAccessibility: { [weak self] in self?.onAccessibility() },
                                         onLog: { [weak self] in self?.onLog() }))
        }
        controller.title = pane.title
        return controller
    }

    private func host(_ view: some View) -> NSViewController {
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        return hosting
    }

    /// To the pane's own height, with the top edge staying put.
    private func fit() {
        guard let view = tabs.tabViewItems[safe: tabs.selectedTabViewItemIndex]?.viewController?.view else { return }
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        guard size.width > 0, size.height > 0, size != window.contentLayoutRect.size else { return }
        let top = CGPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(size)
        window.setFrameTopLeftPoint(top)
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
        guard !leavesAnotherOpen() else { return }
        window.orderOut(nil)
        PillPanel.hideAppKeepingLiveTake(leavingItHidden: false)
    }

    /// An app with no menu bar still finds its shortcuts in its main menu. Quit isn't
    /// there: a ⌘Q pressed out of habit would end the recorder.
    static func mainMenu(settings: Selector, target: AnyObject) -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) -> NSMenu {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        add(AppIdentity.current.name, [("Settings…", settings, ",")]).items[0].target = target
        _ = add("File", [("Close", #selector(NSWindow.performClose(_:)), "w")])
        _ = add("Edit", [
            ("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        return main
    }
}

private final class SettingsTabs: NSTabViewController {
    var onResize: () -> Void = {}

    init() {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        onResize()
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        onResize()
    }
}
