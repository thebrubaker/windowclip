import AppKit
import SwiftUI

extension PillMic.Status {
    var warningTint: Color? {
        switch self {
        case .silent: return Theme.warnAmber
        case .none, .lost: return Theme.recordRed
        case .waiting, .live: return nil
        }
    }
}

/// Mic icon, then the level history (or a warning word in its place), then the
/// device name. Every part has a fixed width, so the capsule keeps one width for
/// the whole take whatever the mic does.
struct MicSegment: View {
    let mic: PillMic
    let freeze: Bool

    private static let barWidth: CGFloat = 3
    private static let barGap: CGFloat = 2
    private static let dot: CGFloat = 3
    private static let tallest: CGFloat = 18
    private static let iconWidth: CGFloat = 14
    private static let captionWidth: CGFloat = 132
    private static var meterWidth: CGFloat {
        CGFloat(PillMic.barCount) * barWidth + CGFloat(PillMic.barCount - 1) * barGap
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: Self.iconWidth)
                .pillRowItem()
            indicator
                .frame(width: Self.meterWidth, alignment: .leading)
            Text(caption)
                .font(Theme.hintFont)
                .foregroundStyle(Theme.textFaint)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.captionWidth, alignment: .leading)
                .opticallyCentered(Theme.hintNSFont)
        }
        .help(helpText)
    }

    private var icon: String {
        switch mic.status {
        case .none, .lost: return "mic.slash.fill"
        default: return "mic.fill"
        }
    }

    private var caption: String {
        switch mic.status {
        case .none: return "recording without sound"
        default: return mic.deviceName ?? ""
        }
    }

    private var helpText: String {
        switch mic.status {
        case let .none(reason), let .lost(reason): return reason
        default: return mic.deviceName ?? ""
        }
    }

    @ViewBuilder private var indicator: some View {
        switch mic.status {
        case .waiting, .live:
            HStack(alignment: .center, spacing: Self.barGap) {
                ForEach(Array(mic.levels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(Color.white.opacity(mic.status == .live ? 0.4 + 0.5 * level : 0.2))
                        .frame(width: Self.barWidth, height: Self.dot + (Self.tallest - Self.dot) * level)
                }
            }
            .animation(freeze ? nil : .linear(duration: 0.08), value: mic.levels)
            .pillRowItem()
        case .silent:
            warning("No sound")
        case .none:
            warning("No mic")
        case .lost:
            warning("Mic lost")
        }
    }

    private func warning(_ word: String) -> some View {
        Text(word)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle((mic.status.warningTint ?? Theme.textPrimary).opacity(0.85))
            .lineLimit(1)
            .opticallyCentered(NSFont.systemFont(ofSize: 12, weight: .semibold))
    }
}
