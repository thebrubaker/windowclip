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

/// The level history, or in its place a warning word or the double-Esc hint.
/// The slot has a fixed width, so the capsule keeps one width for the whole
/// take whatever the mic does. The device's name is in the tooltip.
struct MicSegment: View {
    let mic: PillMic
    let freeze: Bool
    var escapeArmed = false

    private static let barWidth: CGFloat = 3
    private static let barGap: CGFloat = 2
    private static let dot: CGFloat = 3
    private static let tallest: CGFloat = 18
    private static var meterWidth: CGFloat {
        CGFloat(PillMic.barCount) * barWidth + CGFloat(PillMic.barCount - 1) * barGap
    }

    var body: some View {
        Group {
            if escapeArmed {
                EscapeHint(words: "cancel")
            } else {
                indicator
            }
        }
        .frame(width: Self.meterWidth, alignment: .leading)
        .help(helpText)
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
            .fixedSize()
            .opticallyCentered(NSFont.systemFont(ofSize: 12, weight: .semibold))
    }
}

/// The `esc` chip and its word, sized to sit inside a slot the pill already has.
struct EscapeHint: View {
    let words: String

    static func width(_ words: String) -> CGFloat {
        let chip = ("esc" as NSString).size(withAttributes: [.font: Theme.kbdNSFont]).width + 8
        let text = (words as NSString).size(withAttributes: [.font: Theme.hintNSFont]).width
        return (chip + 5 + text).rounded(.up)
    }

    var body: some View {
        HStack(spacing: 5) {
            KbdKey(text: "esc")
            Text(words)
                .font(Theme.hintFont)
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
                .fixedSize()
                .opticallyCentered(Theme.hintNSFont)
        }
        .pillRowItem()
    }
}
