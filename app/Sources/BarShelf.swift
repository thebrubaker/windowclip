// BarShelf: what the picker's bar has to show, read fresh each time it opens.
//
// Nothing here holds the main thread up. A recording can be on a drive that takes
// seconds to answer, so whether it is still there is asked on another thread, and
// every picture is made on one too. Pictures are kept until their file changes.

import AVFoundation
import Combine

@MainActor
final class BarShelf {
    static let shared = BarShelf(backgrounds: .shared, recents: .shared)

    private(set) var contents = BarContents()
    /// True until the disk has said which recording is the last one still there.
    private(set) var isLooking = false

    var reveal: (URL) -> Void = { revealInFinder($0) }
    /// The last recording's small picture, or nil when it gives none.
    var onPicture: (CGImage?, URL) -> Void = { _, _ in }

    private let backgrounds: Backgrounds
    private let recents: RecentRecordings
    private var following: Set<AnyCancellable> = []
    private var looks = 0
    /// The last recording with its pictures, and the file they were made from.
    private var pictured: (stamp: RecentRecordings.Stamp, recording: BarContents.Recording)?
    private var picturing: RecentRecordings.Stamp?

    init(backgrounds: Backgrounds, recents: RecentRecordings) {
        self.backgrounds = backgrounds
        self.recents = recents
        backgrounds.made.sink { [weak self] in self?.fill($0.url, with: $0.pictures) }.store(in: &following)
        backgrounds.changes.sink { [weak self] in self?.contents.selected = self?.backgrounds.current?.id }.store(in: &following)
        recents.onRecord = { [weak self] in self?.refresh() }
    }

    func refresh() {
        let items = backgrounds.all.map { item in
            let pictures = backgrounds.pictures(for: item)
            return BarContents.Background(id: item.id, url: item.url, small: pictures?.small, large: pictures?.large)
        }
        contents = BarContents(backgrounds: items, selected: backgrounds.current?.id)
        findRecording()
    }

    /// The same choice the settings window makes and the CLI reads.
    func choose(_ id: String) {
        guard let chosen = backgrounds.resolve(id) else { return }
        backgrounds.select(chosen)
    }

    private func fill(_ url: URL, with pictures: BackgroundPictures) {
        guard let i = contents.backgrounds.firstIndex(where: { $0.url == url }) else { return }
        contents.backgrounds[i].small = pictures.small
        contents.backgrounds[i].large = pictures.large
    }

    private func findRecording() {
        looks += 1
        let look = looks
        isLooking = true
        recents.follow { [weak self] found in
            guard let self, look == looks else { return }
            isLooking = false
            if let found { show(found.url, found.stamp) }
        }
    }

    private func show(_ url: URL, _ stamp: RecentRecordings.Stamp) {
        if let pictured, pictured.stamp == stamp {
            contents.recording = pictured.recording
            return onPicture(pictured.recording.small, url)
        }
        contents.recording = BarContents.Recording(url: url)
        guard picturing != stamp else { return }
        picturing = stamp
        Task {
            let recording = await Self.picture(url)
            if picturing == stamp { picturing = nil }
            pictured = (stamp, recording)
            guard contents.recording?.url == url else { return }
            contents.recording = recording
            onPicture(recording.small, url)
        }
    }

    /// The file may be no video, or one that won't open. It is still his last recording,
    /// so it stays, without a picture.
    nonisolated static func picture(_ url: URL) async -> BarContents.Recording {
        var recording = BarContents.Recording(url: url)
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            recording.length = formatClock(duration.seconds)
            let camera = AVAssetImageGenerator(asset: asset)
            camera.appliesPreferredTrackTransform = true
            camera.maximumSize = CGSize(width: PickerLarger.box.width * 2, height: PickerLarger.box.height * 2)
            let first = try await camera.image(at: .zero).image
            recording.large = first
            recording.small = first.filling(PickerBar.recordingSize)
        } catch {
            note("no picture of the last recording: \(error.localizedDescription)")
        }
        return recording
    }
}
