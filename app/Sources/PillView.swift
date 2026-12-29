// PillView — the bottom-center capsule that is the ONLY chrome during a session.
// One surface, three states (countdown → recording → saved), translated from
// mockups/hotkey-ui/components/pill.tsx.

import AppKit
import SwiftUI

enum PillState: Equatable {
    /// Pre-roll. Names the target app so a wrong pick is catchable. Esc cancels.
    case countdown(remaining: Int, appName: String)
    /// Capturing. Red dot + elapsed + Stop.
    case recording(elapsed: TimeInterval)
    /// Confirmation flash, then fades. Carries the full URL, not just a name:
    /// the filename is clickable and reveals the file in Finder.
    case saved(url: URL, duration: TimeInterval)
    /// A quick record warming up: the half second before capture is live.
    case starting
    /// A saved quick record while its after-stop step runs (`done` false), then
    /// what it left on the clipboard (`done` true).
    case finishing(url: URL, duration: TimeInterval, status: String, done: Bool)
    /// A quick take refused because none of the listed mics is connected. `wanted`
    /// is the list's labels in order. Nothing records, so there is no red dot.
    case noMic(wanted: [String])

    var isLiveTake: Bool {
        switch self {
        case .starting, .countdown, .recording: true
        case .saved, .finishing, .noMic: false
        }
    }
}

/// A saved take's first frame, which is made while its pill comes up.
enum SavedPicture {
    case coming
    case here(CGImage)
    /// The file gave none.
    case none
}

func formatClock(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", total / 60, total % 60)
}

struct PillView: View {
    /// The after-stop result when the command failed and only the path was copied.
    static let pathOnlyStatus = "Copied path only"

    let state: PillState
    /// Who started this session. An agent-initiated recording must be obviously
    /// not-user-initiated at a glance — that visibility is the precondition for
    /// ever letting an agent start one.
    var source: SessionSource = .human
    var showsEscapeHint = true
    /// Debug instrument: draws the row's true vertical midline over the pill so
    /// optical centering can be *measured* in a screenshot instead of eyeballed.
    var showMidline: Bool = false
    /// Debug: hold animations at their resting phase so screenshots are deterministic.
    var freezeAnimation: Bool = false
    /// Debug: force the filename's hover treatment on, so the affordance can be
    /// screenshotted without a real pointer parked on the pill.
    var forceHover: Bool = false
    /// Quick takes only: the recorder's mic, shown beside the clock while recording.
    var mic: PillMic? = nil
    var escapeArmed = false
    /// Plain takes only, once saved: the file, to pick up.
    var picture = SavedPicture.none
    var isPointedAt = false
    var isCarried = false
    var onStop: () -> Void = {}
    /// Reveal the finished file in Finder, selected and ready to drag.
    var onReveal: (URL) -> Void = { _ in }
    /// Pointer entered/left the pill body. The session uses this to hold the
    /// auto-fade open while the user is reaching for the filename.
    var onHoverChanged: (Bool) -> Void = { _ in }
    /// Where a click shows the file in Finder, from the view's top left.
    var onRevealPlaces: ([CGRect]) -> Void = { _ in }

    /// "Claude · " in the agent accent, or nothing at all for a human session.
    private var attribution: Text {
        guard let label = source.label else { return Text("") }
        return Text(label).foregroundColor(Theme.agentAccent)
            + Text(" · ").foregroundColor(Theme.textMuted)
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.pillSpacing) {
            switch state {
            case let .countdown(remaining, appName):
                CountdownBadge(count: remaining)
                // One concatenated Text, so the attribution and the sentence
                // share a baseline and get ink-centred once.
                (
                    attribution
                        + Text("Recording \(appName)…").foregroundColor(Theme.textSecondary)
                )
                .font(Theme.labelFont)
                .opticallyCentered(Theme.labelNSFont)
                if showsEscapeHint {
                    HintRow(leading: nil, key: "esc", trailing: "cancel")
                }

            case let .recording(elapsed):
                RecordingDot(freeze: freezeAnimation)
                (
                    attribution
                        + Text(formatClock(elapsed))
                        .font(Theme.elapsedFont)
                        .foregroundColor(Theme.textPrimary)
                )
                .font(Theme.labelFont)
                .monospacedDigit()
                .opticallyCentered(Theme.labelNSFont)
                Rectangle()
                    .fill(Theme.divider)
                    .frame(width: 1, height: 14)
                    .pillRowItem()
                if let mic {
                    if mic.showsLabel { MicLabel(mic: mic) }
                    MicSegment(mic: mic, freeze: freezeAnimation, escapeArmed: escapeArmed)
                    Rectangle()
                        .fill(Theme.divider)
                        .frame(width: 1, height: 14)
                        .pillRowItem()
                }
                StopButton(action: onStop)
                if escapeArmed, mic == nil {
                    HintRow(leading: nil, key: "esc", trailing: "again to cancel")
                } else if showsEscapeHint, !escapeArmed {
                    HintRow(leading: "or", key: "esc", trailing: nil)
                }

            case let .saved(url, duration):
                SavedPictureView(picture: picture, isPointedAt: isPointedAt || forceHover, isCarried: isCarried)
                SavedLabel(
                    url: url,
                    duration: duration,
                    forceHover: forceHover,
                    onReveal: onReveal
                )

            case .starting:
                RecordingDot(freeze: true)
                Text("Starting…")
                    .font(Theme.labelFont)
                    .foregroundColor(Theme.textSecondary)
                    .opticallyCentered(Theme.labelNSFont)
                if let mic, mic.showsLabel {
                    Rectangle()
                        .fill(Theme.divider)
                        .frame(width: 1, height: 14)
                        .pillRowItem()
                    MicLabel(mic: mic)
                }

            case let .noMic(wanted):
                Text("No mic")
                    .font(Theme.labelFont)
                    .foregroundColor(Theme.recordRed.opacity(0.85))
                    .opticallyCentered(Theme.labelNSFont)
                if let hint = MicList.connectHint(wanted) {
                    Text(hint)
                        .font(Theme.labelFont)
                        .foregroundColor(Theme.textSecondary.opacity(0.75))
                        .lineLimit(1)
                        .fixedSize()
                        .opticallyCentered(Theme.labelNSFont)
                }

            case let .finishing(url, duration, status, done):
                let failed = done && status == Self.pathOnlyStatus
                if failed {
                    FailedMark()
                } else if done {
                    SavedCheck()
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .environment(\.colorScheme, .dark)
                        .pillRowItem()
                }
                SavedLabel(
                    url: url,
                    duration: duration,
                    forceHover: forceHover,
                    escapeArmed: escapeArmed,
                    onReveal: onReveal
                )
                Rectangle()
                    .fill(Theme.divider)
                    .frame(width: 1, height: 14)
                    .pillRowItem()
                Text(status)
                    .font(Theme.labelFont)
                    .foregroundColor(failed ? Theme.warnAmber.opacity(0.85) : Theme.textSecondary)
                    .opticallyCentered(Theme.labelNSFont)
            }
        }
        .padding(.horizontal, Theme.pillHPadding)
        .frame(height: Theme.pillHeight)
        .background(Capsule().fill(Theme.pillFill))
        .overlay(
            Capsule().strokeBorder(
                source.isAgent ? Theme.agentRing : Theme.pillRing,
                lineWidth: source.isAgent ? 1.5 : 1
            )
        )
        .overlay(alignment: .center) {
            if showMidline {
                Rectangle().fill(Color.green.opacity(0.9)).frame(height: 1)
            }
        }
        // Hover is tracked on the capsule, not the shadow margin — the margin is
        // click-through, so treating it as "on the pill" would hold the fade open
        // from a pointer that isn't really there.
        .onHover { onHoverChanged($0) }
        .onPreferenceChange(RevealPlaces.self) { onRevealPlaces($0) }
        .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        .padding(Theme.pillShadowMargin)
        .fixedSize()
    }
}

// MARK: - Parts

private struct CountdownBadge: View {
    let count: Int
    private static let size: CGFloat = 20
    private static let digitSize: CGFloat = 11

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                .frame(width: Self.size, height: Self.size)
            Text("\(count)")
                .font(.system(size: Self.digitSize, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .opticallyCentered(
                    NSFont.systemFont(ofSize: Self.digitSize, weight: .semibold),
                    rowHeight: Self.size
                )
        }
        .pillRowItem()
    }
}

/// The mic's label from the user's list (or its device name), cut at the tail to
/// a fixed slot so the capsule keeps its width when the name arrives. Empty when
/// there is no mic.
struct MicLabel: View {
    let mic: PillMic
    static let width: CGFloat = 34

    var body: some View {
        Text(text)
            .font(Theme.hintFont)
            .foregroundColor(Theme.textSecondary.opacity(0.75))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: Self.width, alignment: .leading)
            .opticallyCentered(Theme.hintNSFont)
            .help(mic.deviceName ?? mic.shownLabel)
    }

    private var text: String {
        if case .none = mic.status { return "" }
        return mic.shownLabel
    }
}

private struct RecordingDot: View {
    let freeze: Bool
    @State private var pulsing = false
    private static let size: CGFloat = 10

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.recordRed)
                .opacity(pulsing ? 0 : 0.55)
                .scaleEffect(pulsing ? 2.2 : 1)
            Circle().fill(Theme.recordRed)
        }
        .frame(width: Self.size, height: Self.size)
        .pillRowItem()
        .onAppear {
            guard !freeze else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        }
    }
}

private struct StopButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white.opacity(hovering ? 1 : 0.85))
                    .frame(width: 9, height: 9)
                    .pillRowItem()
                Text("Stop")
                    .font(Theme.labelFont)
                    .foregroundStyle(Color.white.opacity(hovering ? 1 : 0.85))
                    .opticallyCentered(Theme.labelNSFont)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .pillRowItem()
    }
}

/// "Saved <filename> · 0:42", where the filename is a live target that reveals
/// the recording in Finder — selected, ready to drag somewhere.
///
/// The three runs share one baseline (an `.firstTextBaseline` HStack) rather than
/// being centered independently: they're one sentence, and independent centering
/// would stagger them because SF Pro and SF Mono have different cap heights. The
/// whole group is then ink-centered once, from the label font.
private struct SavedLabel: View {
    let url: URL
    let duration: TimeInterval
    let forceHover: Bool
    var escapeArmed = false
    let onReveal: (URL) -> Void

    private static let nameSlot: CGFloat = 170
    private static let hintWords = "cancel"

    @State private var hovering = false

    private var isHot: Bool { hovering || forceHover }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Saved ")
                .font(Theme.labelFont)
                .foregroundStyle(Color.white.opacity(0.85))

            FadedName(
                name: url.lastPathComponent,
                slot: Self.nameSlot,
                cover: escapeArmed ? EscapeHint.width(Self.hintWords) : 0,
                isHot: isHot
            )
            .overlay(alignment: .trailing) {
                if escapeArmed { EscapeHint(words: Self.hintWords) }
            }
                // A tight text frame is a mean click target; pad it out without
                // disturbing the shared baseline.
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
                .revealsFile()
                .onHover { hovering in
                    self.hovering = hovering
                    if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
                .onTapGesture { onReveal(url) }
                .help("Reveal in Finder")

            Text(" · \(formatClock(duration))")
                .font(Theme.labelFont)
                .foregroundStyle(Color.white.opacity(0.40))
        }
        .alignmentGuide(VerticalAlignment.center) { d in
            d[.firstTextBaseline] - Theme.labelNSFont.capHeight / 2
        }
        .frame(height: Theme.pillHeight)
        .onDisappear {
            // The pill can vanish out from under a hovering pointer (fade, Esc,
            // a new session). Without this the pointing-hand cursor leaks.
            if hovering {
                NSCursor.pop()
                hovering = false
            }
        }
    }
}

/// A filename cut to a fixed slot, its right edge fading into the pill, so a
/// long name can't stretch the capsule and something can sit on that edge.
private struct FadedName: View {
    let name: String
    let slot: CGFloat
    /// Width kept clear at the right edge for something drawn over it.
    let cover: CGFloat
    let isHot: Bool

    private static let edge: CGFloat = 28

    var body: some View {
        let full = (name as NSString).size(withAttributes: [.font: Theme.elapsedNSFont]).width.rounded(.up)
        let width = min(full, slot)
        let fade = min(width, cover > 0 ? cover + Self.edge : (full > slot ? Self.edge : 0))
        Text(name)
            .font(Theme.elapsedFont)
            .foregroundStyle(Color.white.opacity(isHot ? 0.95 : 0.5))
            .underline(isHot)
            .lineLimit(1)
            .fixedSize()
            .frame(width: width, alignment: .leading)
            .clipped()
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: (width - fade) / width),
                        .init(color: .clear, location: (width - (cover > 0 ? cover : 0)) / width),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
    }
}

/// The recording itself, where a quick take has its check. Only one thing ever comes here:
/// its first frame, or the check when there is none.
private struct SavedPictureView: View {
    let picture: SavedPicture
    let isPointedAt: Bool
    let isCarried: Bool

    private static let size = CGSize(width: 42, height: 26)
    private static let corner: CGFloat = 6
    /// A picture this tall sits closer to the capsule's round end than a check does.
    private static let outset: CGFloat = 6

    var body: some View {
        ZStack {
            switch picture {
            case .coming: Color.clear
            case let .here(image): frame(image).transition(.opacity)
            case .none: SavedCheck().transition(.opacity)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.easeOut(duration: 0.2), value: hasCome)
        .pillRowItem()
        .revealsFile()
        .padding(.leading, -Self.outset)
    }

    private var hasCome: Bool { if case .coming = picture { false } else { true } }

    private func frame(_ image: CGImage) -> some View {
        ZStack {
            Theme.kbdFill
            Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                .opacity(isCarried ? 0 : 1)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(shape(Self.corner))
        .overlay {
            // The ring the picker's bar has.
            if isPointedAt, !isCarried {
                shape(Self.corner + 1.5).strokeBorder(.white, lineWidth: 1.5).padding(-1.5)
            } else {
                shape(Self.corner + 1).strokeBorder(Color.white.opacity(0.16), lineWidth: 1).padding(-1)
            }
        }
    }

    private func shape(_ corner: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }
}

private struct RevealPlaces: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private extension View {
    /// A click here shows the file in Finder.
    func revealsFile() -> some View {
        background(GeometryReader { Color.clear.preference(key: RevealPlaces.self, value: [$0.frame(in: .global)]) })
    }
}

private struct FailedMark: View {
    var body: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(Theme.textMuted)
            .frame(width: 17, height: 17)
            .pillRowItem()
    }
}

private struct SavedCheck: View {
    private static let size: CGFloat = 17

    var body: some View {
        ZStack {
            Circle().fill(Theme.savedGreen)
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.black)
        }
        .frame(width: Self.size, height: Self.size)
        .pillRowItem()
    }
}

/// `esc` chip with optional words on either side — "esc cancel" / "or esc".
private struct HintRow: View {
    let leading: String?
    let key: String
    let trailing: String?

    var body: some View {
        HStack(spacing: 5) {
            if let leading {
                Text(leading)
                    .font(Theme.hintFont)
                    .foregroundStyle(Theme.textMuted)
                    .opticallyCentered(Theme.hintNSFont)
            }
            KbdKey(text: key)
            if let trailing {
                Text(trailing)
                    .font(Theme.hintFont)
                    .foregroundStyle(Theme.textMuted)
                    .opticallyCentered(Theme.hintNSFont)
            }
        }
        .pillRowItem()
    }
}
