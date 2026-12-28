// The settings pane where backgrounds are seen and chosen.

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class BackgroundsModel: ObservableObject {
    /// A folder's backgrounds. The bundled one and loose files come first, with no name.
    struct Group: Identifiable, Equatable {
        let name: String?
        var items: [Background]
        var id: String { name ?? "" }
    }

    let store: Backgrounds
    @Published private(set) var groups: [Group] = []
    @Published private(set) var selected: String?
    private var following: Set<AnyCancellable> = []

    init(store: Backgrounds) {
        self.store = store
        store.changes.sink { [weak self] in self?.reload() }.store(in: &following)
        store.made.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &following)
    }

    /// Reads the folder and the choice again. Nothing is redrawn when they are the same.
    func reload() {
        var found = [Group(name: nil, items: [])]
        for item in store.all {
            if let i = found.firstIndex(where: { $0.name == item.group }) {
                found[i].items.append(item)
            } else {
                found.append(Group(name: item.group, items: [item]))
            }
        }
        found.removeAll(where: \.items.isEmpty)
        if found != groups { groups = found }
        let current = store.current?.id
        if current != selected { selected = current }
    }

    func add(over window: NSWindow?) {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        let folders = store.groups
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        if !folders.isEmpty {
            popup.addItem(withTitle: "None")
            popup.menu?.addItem(.separator())
            for folder in folders { popup.menu?.addItem(withTitle: folder, action: nil, keyEquivalent: "") }
            if let i = store.current?.group.flatMap(folders.firstIndex) { popup.selectItem(at: i + 2) }
            let row = NSStackView(views: [NSTextField(labelWithString: "Group:"), popup])
            row.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
            row.setFrameSize(row.fittingSize)
            panel.accessoryView = row
            panel.isAccessoryViewDisclosed = true
        }
        // A sheet, because a panel that runs its own loop would hold up a recording's keys.
        panel.beginSheetModal(for: window) { [store] answer in
            guard answer == .OK else { return }
            store.add(panel.urls, into: folders[safe: popup.indexOfSelectedItem - 2])
        }
    }

    func showInFinder() {
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(store.folder)
    }
}

struct BackgroundsPane: View {
    @ObservedObject var model: BackgroundsModel
    let window: () -> NSWindow?
    @State private var height: CGFloat = 0

    private let columns = Array(
        repeating: GridItem(.fixed(Theme.settingsThumbSize.width + 2 * Theme.settingsCellPadding), spacing: Theme.settingsGridGap),
        count: Theme.settingsColumns
    )

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                groups.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            }
            .frame(height: min(max(height, 1), Theme.settingsMaxGridHeight))
            SettingsFooter {
                Button { model.add(over: window()) } label: { Label("Add…", systemImage: "plus") }
                Button("Show in Finder") { model.showInFinder() }
            }
        }
        .frame(width: Theme.settingsWidth)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: Theme.settingsSectionGap) {
            ForEach(model.groups) { group in
                VStack(alignment: .leading, spacing: Theme.settingsLabelGap) {
                    if let name = group.name {
                        Text(name)
                            .font(Theme.settingsHeading)
                            .tracking(Theme.settingsHeadingTracking)
                            .textCase(.uppercase)
                            .foregroundStyle(Theme.textFaint)
                            .padding(.horizontal, Theme.settingsCellPadding)
                            .accessibilityAddTraits(.isHeader)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.settingsGridGap) {
                        ForEach(group.items, id: \.id) { item in
                            BackgroundTile(item: item, picture: model.store.pictures(for: item)?.large,
                                           isSelected: item.id == model.selected) { model.store.select(item) }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.settingsHPadding)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(width: Theme.settingsWidth, alignment: .leading)
    }
}

/// The row of buttons along the bottom of a pane.
struct SettingsFooter<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.panelRule).frame(height: 1)
            HStack(spacing: 8) {
                buttons
                Spacer()
            }
            .padding(.horizontal, Theme.settingsHPadding)
            .padding(.vertical, 10)
        }
    }
}

private struct BackgroundTile: View {
    let item: Background
    let picture: CGImage?
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        let cell = RoundedRectangle(cornerRadius: Theme.settingsCellCorner, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: Theme.settingsLabelGap) {
                thumb
                Text(item.displayName)
                    .font(Theme.settingsCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .padding(Theme.settingsCellPadding)
            .background(cell.fill(isSelected ? Theme.pickerSelectedFill : .clear))
            .overlay(cell.strokeBorder(isSelected ? Theme.pickerAccent : .clear, lineWidth: 2))
            .contentShape(cell)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var thumb: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.settingsThumbCorner, style: .continuous)
        return ZStack {
            Color.black.opacity(0.35)
            if let picture {
                Image(decorative: picture, scale: 2).resizable().interpolation(.high)
            }
        }
        .frame(width: Theme.settingsThumbSize.width, height: Theme.settingsThumbSize.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }
}
