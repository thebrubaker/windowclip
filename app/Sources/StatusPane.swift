// The settings pane that says what macOS allows, and leads to the log.

import SwiftUI

struct StatusPane: View {
    @ObservedObject var model: SetupModel
    let onAction: (PermissionKind, PermissionStatus) -> Void
    let onAccessibility: () -> Void
    let onLog: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(PermissionKind.allCases, id: \.self) { kind in
                    let status = model.status(of: kind)
                    if kind != PermissionKind.allCases.first { rule }
                    PermissionRowView(title: kind.title, symbol: kind.symbol, status: status,
                                      actionTitle: kind.actionTitle(for: status)) { onAction(kind, status) }
                }
                if let status = model.accessibility {
                    rule
                    PermissionRowView(title: "Accessibility", symbol: "accessibility", status: status,
                                      actionTitle: status == .denied ? "Accessibility Settings" : "Allow…", onAction: onAccessibility)
                }
            }
            .modifier(PermissionCard())
            .padding(Theme.settingsHPadding)
            SettingsFooter { Button("Reveal Log", action: onLog) }
        }
        .frame(width: Theme.settingsWidth)
    }

    private var rule: some View { Rectangle().fill(Theme.panelRule).frame(height: 1) }
}
