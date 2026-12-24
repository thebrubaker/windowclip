// Pictures of windows as they are now, whatever is in front of them.

import CoreGraphics
import ScreenCaptureKit

@MainActor
enum WindowCamera {
    /// Asks for every picture at once and hands each over as it comes, so a slow window
    /// holds up only its own. Nothing is handed over once the task is cancelled.
    static func photograph(_ sizes: [(id: CGWindowID, pixels: CGSize)], each: @escaping @MainActor (CGWindowID, CGImage?) -> Void) async {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            if !Task.isCancelled { note("no pictures of windows: \(error.localizedDescription)") }
            return
        }
        await withTaskGroup(of: Void.self) { group in
            for (id, pixels) in sizes {
                guard let window = content.windows.first(where: { $0.windowID == id }) else { continue }
                group.addTask { @MainActor in
                    if Task.isCancelled { return }
                    let image = await picture(of: window, pixels: pixels)
                    if !Task.isCancelled { each(id, image) }
                }
            }
        }
    }

    private static func picture(of window: SCWindow, pixels: CGSize) async -> CGImage? {
        let config = SCStreamConfiguration()
        config.width = max(Int(pixels.width.rounded()), 1)
        config.height = max(Int(pixels.height.rounded()), 1)
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config
            )
        } catch {
            if !Task.isCancelled { note("no picture of window \(window.windowID): \(error.localizedDescription)") }
            return nil
        }
    }
}
