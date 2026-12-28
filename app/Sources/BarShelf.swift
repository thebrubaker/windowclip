// BarShelf: what the picker's bar has to show, read fresh each time it opens.
//
// Nothing here holds the main thread up. A recording can be on a drive that takes
// seconds to answer, so whether it is still there is asked on another thread, and
// every picture is made on one too. Pictures are kept until their file changes.

import AVFoundation

@MainActor
final class BarShelf {
    static let shared = BarShelf(backgrounds: .shared, recents: .shared)

    private(set) var contents = BarContents()
    /// True until the disk has said which recording is the last one still there.
    private(set) var isLooking = false

    var reveal: (URL) -> Void = { revealInFinder($0) }
    /// A file's date and size, or nil if it is gone. Called off the main thread.
    var stamp: @Sendable (URL) -> Stamp? = { Stamp(of: $0) }

    struct Stamp: Hashable, Sendable {
        let path: String
        let modified: Date
        let bytes: Int

        /// Not from `URL.resourceValues`, which remembers its answers.
        init?(of url: URL) {
            guard let found = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path) else { return nil }
            path = url.path
            modified = found[.modificationDate] as? Date ?? .distantPast
            bytes = found[.size] as? Int ?? 0
        }
    }

    private let backgrounds: Backgrounds
    private let recents: RecentRecordings
    private let disk = DispatchQueue(label: "bar.recording", qos: .userInteractive)
    private var looks = 0
    /// The last recording with its pictures, and the file they were made from.
    private var pictured: (stamp: Stamp, recording: BarContents.Recording)?
    private var picturing: Stamp?

    init(backgrounds: Backgrounds, recents: RecentRecordings) {
        self.backgrounds = backgrounds
        self.recents = recents
        backgrounds.onPictures = { [weak self] in self?.fill($0, with: $1) }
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

    /// The same choice the menu makes and the CLI reads.
    func choose(_ id: String) {
        guard let chosen = backgrounds.resolve(id) else { return }
        backgrounds.select(chosen)
        contents.selected = backgrounds.current?.id
    }

    private func fill(_ url: URL, with pictures: BackgroundPictures) {
        guard let i = contents.backgrounds.firstIndex(where: { $0.url == url }) else { return }
        contents.backgrounds[i].small = pictures.small
        contents.backgrounds[i].large = pictures.large
    }

    private func findRecording() {
        looks += 1
        let look = looks, stamp = stamp
        let urls = recents.entries.map(\.url)
        isLooking = !urls.isEmpty
        guard isLooking else { return }
        disk.async {
            var found: (url: URL, stamp: Stamp)?
            for url in urls {
                guard let stamp = stamp(url) else { continue }
                found = (url, stamp)
                break
            }
            let last = found
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard look == self.looks else { return }
                    self.isLooking = false
                    if let last { self.show(last.url, last.stamp) }
                }
            }
        }
    }

    private func show(_ url: URL, _ stamp: Stamp) {
        if let pictured, pictured.stamp == stamp {
            contents.recording = pictured.recording
            return
        }
        contents.recording = BarContents.Recording(url: url)
        guard picturing != stamp else { return }
        picturing = stamp
        Task {
            let recording = await Self.picture(url)
            if picturing == stamp { picturing = nil }
            pictured = (stamp, recording)
            if contents.recording?.url == url { contents.recording = recording }
        }
    }

    /// The file may be no video, or one that won't open. It is still his last recording,
    /// so it stays, without a picture.
    private nonisolated static func picture(_ url: URL) async -> BarContents.Recording {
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
