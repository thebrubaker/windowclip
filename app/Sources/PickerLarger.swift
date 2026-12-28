// The larger picture over the bar: the last recording playing without its sound, or the
// front window on the background pointed at, set as the recorder would set it.

import AppKit
import AVFoundation
import QuartzCore

@MainActor
final class PickerLarger {
    enum Subject: Equatable {
        case recording(URL, still: CGImage?)
        case take(background: CGImage?, window: Shot?)
    }

    /// A window about to be recorded. One that couldn't be photographed is a card with its app's icon.
    struct Shot: Equatable {
        let window: CapturableWindow
        var picture: CGImage?
    }

    let root = CALayer()
    private let clip = CALayer()
    private let still = CALayer()
    private let window = CALayer()
    private let card = CALayer()
    private let icon = CALayer()
    private let edge = CAShapeLayer()
    private var player: SilentPlayer?
    private var shown: Subject?

    nonisolated static let box = CGSize(width: 240, height: 150)
    private static let corner: CGFloat = 12
    /// The recorder's picture of a window: its size, the part of each side it leaves clear,
    /// and its shadow, as cmd/recorder has them.
    nonisolated static let take = CGSize(width: 1920, height: 1080)
    nonisolated static let clearance: CGFloat = 0.08

    init() {
        root.isHidden = true
        root.shadowOpacity = 0.6
        root.shadowRadius = 25
        root.shadowOffset = CGSize(width: 0, height: -18)
        clip.cornerRadius = Self.corner
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        clip.backgroundColor = NSColor(white: 0.11, alpha: 1).cgColor
        still.contentsGravity = .resizeAspectFill
        window.contentsGravity = .resize
        window.shadowOpacity = 0.7
        card.backgroundColor = NSColor(white: 0.28, alpha: 1).cgColor
        card.cornerRadius = 5
        icon.contentsGravity = .resizeAspect
        edge.fillColor = nil
        edge.strokeColor = NSColor.white.withAlphaComponent(0.15).cgColor
        edge.lineWidth = 1
        for layer in [clip, edge] { root.addSublayer(layer) }
        for layer in [still, window] { clip.addSublayer(layer) }
        window.addSublayer(card)
        card.addSublayer(icon)
    }

    /// A recording keeps its own shape, and a window is recorded in 16:9.
    static func size(of subject: Subject) -> CGSize {
        var shape = take
        if case let .recording(_, still?) = subject { shape = CGSize(width: still.width, height: still.height) }
        let k = min(box.width / shape.width, box.height / shape.height)
        return CGSize(width: (shape.width * k).rounded(), height: (shape.height * k).rounded())
    }

    /// Where the recorder puts a window in its picture.
    static func place(_ window: CGSize, in canvas: CGSize) -> CGRect {
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: canvas.width * clearance, dy: canvas.height * clearance)
        let k = min(room.width / max(window.width, 1), room.height / max(window.height, 1))
        let size = CGSize(width: window.width * k, height: window.height * k)
        return CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// `frame` is in the coordinates of the layer it is on.
    func show(_ subject: Subject?, at frame: CGRect = .zero, on parent: CALayer? = nil, scale: CGFloat = 2, animated: Bool = true) {
        guard subject != shown || (subject != nil && (root.frame != frame || root.superlayer !== parent)) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let parent, root.superlayer !== parent { parent.addSublayer(root) }
        if animated {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.1
            root.add(fade, forKey: "fade")
        }
        shown = subject
        root.isHidden = subject == nil
        if let subject { draw(subject, frame, scale) } else { clear() }
        play(subject)
    }

    private func draw(_ subject: Subject, _ frame: CGRect, _ scale: CGFloat) {
        root.frame = frame
        root.shadowPath = CGPath(roundedRect: root.bounds, cornerWidth: Self.corner, cornerHeight: Self.corner, transform: nil)
        edge.path = CGPath(roundedRect: root.bounds.insetBy(dx: -0.5, dy: -0.5), cornerWidth: Self.corner + 0.5, cornerHeight: Self.corner + 0.5, transform: nil)
        for layer in [clip, still] { layer.frame = root.bounds }
        var shot: Shot?
        switch subject {
        case let .recording(_, image):
            still.contents = image
        case let .take(background, window):
            still.contents = background
            shot = window
        }
        window.isHidden = shot == nil
        window.contents = shot?.picture
        card.isHidden = shot?.picture != nil
        icon.contents = shot?.picture == nil ? shot?.window.icon?.layerContents(forContentsScale: scale) : nil
        guard let shot else { return }
        window.frame = Self.place(shot.window.bounds.size, in: frame.size)
        let k = frame.width / Self.take.width
        window.shadowRadius = 55 * k
        window.shadowOffset = CGSize(width: 0, height: -35 * k)
        card.frame = window.bounds
        icon.contentsScale = scale
        icon.frame = CGRect(x: window.bounds.midX - 16, y: window.bounds.midY - 16, width: 32, height: 32)
    }

    private func clear() {
        still.contents = nil
        window.contents = nil
        icon.contents = nil
    }

    private func play(_ subject: Subject?) {
        var url: URL?
        if case let .recording(recording, _)? = subject { url = recording }
        if player?.url != url {
            player?.stop()
            player = nil
        }
        guard let url else { return }
        if player == nil {
            let made = SilentPlayer(url)
            clip.addSublayer(made.layer)
            player = made
        }
        player?.layer.frame = clip.bounds
    }
}

extension Pointing {
    /// What shows over the bar for the part under the pointer, and where on the desktop.
    @MainActor
    func larger(_ contents: BarContents, front: PickerLarger.Shot?) -> (subject: PickerLarger.Subject, frame: CGRect)? {
        guard let bar, let part else { return nil }
        let subject: PickerLarger.Subject
        switch part {
        case .recording:
            guard let recording = contents.recording else { return nil }
            subject = .recording(recording.url, still: recording.large)
        case let .background(i):
            let background = contents.backgrounds[i]
            subject = .take(background: background.large ?? background.small, window: front)
        case .screen:
            return nil
        }
        return (subject, bar.larger(PickerLarger.size(of: subject), over: part))
    }
}

/// Plays a recording's pictures round and round. Its sound is left out of what is played,
/// not turned down, so there is nothing to hear and no sound device is opened.
@MainActor
final class SilentPlayer {
    let url: URL
    /// Clear until its first frame is ready.
    let layer = AVPlayerLayer()
    private var opening: Task<Void, Never>?
    private var ended: NSObjectProtocol?

    init(_ url: URL) {
        self.url = url
        layer.videoGravity = .resizeAspectFill
        opening = Task { [weak self] in
            do {
                let pictures = try await Self.withoutSound(url)
                if let self, !Task.isCancelled { start(pictures) }
            } catch {
                if !Task.isCancelled { note("can't play the last recording: \(error.localizedDescription)") }
            }
        }
    }

    func stop() {
        opening?.cancel()
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        layer.player?.pause()
        layer.player = nil
        layer.removeFromSuperlayer()
    }

    nonisolated static func withoutSound(_ url: URL) async throws -> AVAsset {
        let asset = AVURLAsset(url: url)
        let pictures = AVMutableComposition()
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              let copy = pictures.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CocoaError(.fileReadCorruptFile) }
        let (range, turn) = try await track.load(.timeRange, .preferredTransform)
        try copy.insertTimeRange(range, of: track, at: .zero)
        copy.preferredTransform = turn
        return pictures
    }

    private func start(_ pictures: AVAsset) {
        let item = AVPlayerItem(asset: pictures)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
            player?.seek(to: .zero)
        }
        layer.player = player
        player.play()
    }
}
