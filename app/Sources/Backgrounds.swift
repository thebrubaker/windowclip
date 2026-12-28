// Backgrounds — the user's saved backgrounds and which one recordings use (DIG-2643).
//
// A folder, not a library: images under `Backgrounds/`, one level of subfolders
// as groups (a brand, a project), so adding one is a Finder drag as much as a
// menu item. The choice lives in `background.json` beside the recents, for the
// same reason they do: the file is what a test reads back.
//
// The CLI's --headless path reads this same folder and file (src/cli.ts), so
// the listing rules below have a twin there.

import AppKit
import Combine
import ImageIO

struct Background: Equatable {
    /// Path relative to the folder ("Shore/1B-morning-tide.png"); "default" for the bundled one.
    let id: String
    let name: String
    let group: String?
    let url: URL

    static let defaultID = "default"
    var isDefault: Bool { id == Self.defaultID }

    /// What people read. Requests and the CLI go by `name` and `id`.
    var displayName: String { Self.displayName(for: name) }

    /// "2C-low-tide" reads "Low tide".
    static func displayName(for name: String) -> String {
        let words = name.replacingOccurrences(of: #"^\d+[A-Z]-"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

@MainActor
final class Backgrounds {
    static let shared = Backgrounds()

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp"]

    let folder: URL
    /// Sent after another background is chosen, or some are added.
    let changes = PassthroughSubject<Void, Never>()
    /// Sent as each background's pictures are made.
    let made = PassthroughSubject<(url: URL, pictures: BackgroundPictures), Never>()
    private let selectionURL: URL
    private let cache = PictureCache()

    init(root: URL = AppSupport.directory) {
        folder = root.appendingPathComponent("Backgrounds", isDirectory: true)
        selectionURL = root.appendingPathComponent("background.json")
        cache.onPictures = { [made] in made.send((url: $0, pictures: $1)) }
    }

    var bundledDefault: Background? {
        Recorder.defaultBackgroundURL.map {
            Background(id: Background.defaultID, name: "Big Sur", group: nil, url: $0)
        }
    }

    /// Loose files first, then each group; names in Finder order within each.
    func saved() -> [Background] {
        let fm = FileManager.default
        var loose: [Background] = []
        var grouped: [String: [Background]] = [:]
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
        let top = (try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: options
        )) ?? []
        for entry in top {
            if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let group = entry.lastPathComponent
                let files = (try? fm.contentsOfDirectory(
                    at: entry, includingPropertiesForKeys: nil, options: options
                )) ?? []
                grouped[group] = files.compactMap { background(at: $0, group: group) }
            } else if let item = background(at: entry, group: nil) {
                loose.append(item)
            }
        }
        let byName: (Background, Background) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        var result = loose.sorted(by: byName)
        for group in grouped.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            result += grouped[group]!.sorted(by: byName)
        }
        return result
    }

    private func background(at url: URL, group: String?) -> Background? {
        guard Self.imageExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        let file = url.lastPathComponent
        return Background(
            id: group.map { "\($0)/\(file)" } ?? file,
            name: url.deletingPathExtension().lastPathComponent,
            group: group,
            url: url
        )
    }

    /// The saved choice, or the bundled default when nothing is chosen or the
    /// chosen file has gone.
    var current: Background? {
        if let id = selectedID, let chosen = saved().first(where: { $0.id == id }) {
            return chosen
        }
        return bundledDefault
    }

    func select(_ background: Background) {
        let body = background.isDefault ? [String: String]() : ["selected": background.id]
        do {
            try FileManager.default.createDirectory(
                at: selectionURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: selectionURL, options: .atomic)
            note("background → \(background.id)")
        } catch {
            note("could not save the background choice: \(error.localizedDescription)")
        }
        changes.send()
    }

    private var selectedID: String? {
        guard let data = try? Data(contentsOf: selectionURL),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return body["selected"] as? String
    }

    /// A per-recording request: "default", a saved id or name, or a path to an image.
    func resolve(_ request: String) -> Background? {
        if request == Background.defaultID { return bundledDefault }
        let all = saved()
        if let byID = all.first(where: { $0.id == request }) { return byID }
        if let byName = all.first(where: {
            $0.name.caseInsensitiveCompare(request) == .orderedSame
                || $0.url.lastPathComponent.caseInsensitiveCompare(request) == .orderedSame
        }) { return byName }
        let path = URL(fileURLWithPath: (request as NSString).expandingTildeInPath)
        guard path.path.hasPrefix("/"),
              Self.imageExtensions.contains(path.pathExtension.lowercased()),
              FileManager.default.fileExists(atPath: path.path)
        else { return nil }
        return Background(id: path.path, name: path.deletingPathExtension().lastPathComponent, group: nil, url: path)
    }

    // MARK: - Adding

    /// The subfolders, in the order `saved()` lists them, empty ones too.
    var groups: [String] {
        let top = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return top.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Copies each image into the folder, or one of its groups, byte for byte. Anything
    /// that doesn't decode as an image is skipped, so the recorder can never be handed a
    /// file it would silently replace with its fallback gradient.
    func importFiles(_ urls: [URL], into group: String? = nil) -> [Background] {
        let fm = FileManager.default
        let folder = group.map { folder.appendingPathComponent($0, isDirectory: true) } ?? folder
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var added: [Background] = []
        for source in urls {
            guard Self.imageExtensions.contains(source.pathExtension.lowercased()),
                  let image = CGImageSourceCreateWithURL(source as CFURL, nil),
                  CGImageSourceGetCount(image) > 0
            else {
                note("not an image, skipped: \(source.path)")
                continue
            }
            let destination = uniqueDestination(for: source, in: folder)
            do {
                try fm.copyItem(at: source, to: destination)
                if let item = background(at: destination, group: group) { added.append(item) }
            } catch {
                note("could not add \(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !added.isEmpty { changes.send() }
        return added
    }

    /// One on its own is what someone came to use, so it is chosen.
    func add(_ urls: [URL], into group: String?) {
        let added = importFiles(urls, into: group)
        if added.count == 1 { select(added[0]) }
    }

    private func uniqueDestination(for source: URL, in folder: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = folder.appendingPathComponent(source.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    // MARK: - Pictures

    /// The bundled one first, then the saved ones.
    var all: [Background] { [bundledDefault].compactMap { $0 } + saved() }

    /// Nil until they are made, on another thread: a 17 MB PNG takes ~200 ms. `made` says when.
    func pictures(for background: Background) -> BackgroundPictures? {
        cache.pictures(for: background.url)
    }

    func payload() -> [String: Any] {
        let current = self.current
        let items = all.map { item -> [String: Any] in
            var entry: [String: Any] = [
                "id": item.id, "name": item.name, "path": item.url.path,
                "current": item.id == current?.id,
            ]
            if let group = item.group { entry["group"] = group }
            return entry
        }
        return ["ok": true, "current": current?.id ?? NSNull(), "folder": folder.path, "items": items]
    }
}

/// A background at the sizes the app draws it, each at 2x and cropped from the middle, as
/// the recorder crops it.
struct BackgroundPictures {
    /// For the bar.
    let small: CGImage
    /// For the picture over the bar, and the settings window.
    let large: CGImage

    static let smallSize = PickerBar.tileSize
    static let largeSize = CGSize(width: PickerLarger.box.width, height: PickerLarger.box.width * 9 / 16)

    /// One decode makes both.
    init?(of url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: Int(Self.largeSize.width * 4),
              ] as CFDictionary),
              let large = decoded.filling(Self.largeSize),
              let small = decoded.filling(Self.smallSize)
        else { return nil }
        self.large = large
        self.small = small
    }
}

extension CGImage {
    /// Scaled to cover a size in points, at 2x, and cropped to it from the middle.
    func filling(_ size: CGSize) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: (size.width * 2).rounded(), height: (size.height * 2).rounded())
        guard let context = CGContext(
            data: nil, width: Int(bounds.width), height: Int(bounds.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        let k = max(bounds.width / CGFloat(width), bounds.height / CGFloat(height))
        let w = CGFloat(width) * k, h = CGFloat(height) * k
        context.draw(self, in: CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h))
        return context.makeImage()
    }
}

@MainActor
final class PictureCache {
    private struct Key: Hashable {
        let path: String
        let modified: Date?
        let bytes: Int?
    }

    var onPictures: (URL, BackgroundPictures) -> Void = { _, _ in }
    private var made: [Key: BackgroundPictures] = [:]
    private var inFlight: Set<Key> = []
    private let queue = DispatchQueue(label: "backgrounds.pictures", qos: .utility)

    func pictures(for url: URL) -> BackgroundPictures? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = Key(path: url.path, modified: values?.contentModificationDate, bytes: values?.fileSize)
        if let ready = made[key] { return ready }
        if !inFlight.contains(key) {
            inFlight.insert(key)
            queue.async {
                let pictures = BackgroundPictures(of: url)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.inFlight.remove(key)
                        guard let pictures else { return }
                        self.made[key] = pictures
                        self.onPictures(url, pictures)
                    }
                }
            }
        }
        return nil
    }
}
