import AppKit
import ObjectiveC
import ScreenCaptureKit

// The shipping PickerController, PickerView and ThumbnailProvider, with every
// ScreenCaptureKit call they make answered here: no screen is read and macOS is
// asked for nothing. Each opening's pictures are one flat colour, so what the
// panel draws says which opening a picture was taken in.

struct CapturableWindow: Identifiable, Equatable {
    let id: CGWindowID
    let app: String
    let title: String
    let pid: pid_t
    let bounds: CGRect
    var subtitle: String { title }
    var icon: NSImage? { nil }
}

enum WindowEnumerator {
    static func list() -> [CapturableWindow] {
        FakeScreen.windowIDs.map {
            CapturableWindow(id: $0, app: "App \($0)", title: "", pid: 1, bounds: CGRect(x: 0, y: 0, width: 800, height: 500))
        }
    }
}

enum Colour: Int, CaseIterable { case red, green, blue }

/// Pictures handed to the app and not yet freed, counted by the release of their pixels.
final class LivePictures: @unchecked Sendable {
    private let lock = NSLock()
    private var counts = [0, 0, 0]
    var total: Int { lock.withLock { counts.reduce(0, +) } }
    func of(_ colour: Colour) -> Int { lock.withLock { counts[colour.rawValue] } }
    func add(_ n: Int, _ colour: Int) { lock.withLock { counts[colour] += n } }
}
let livePictures = LivePictures()

func picture(_ colour: Colour) -> CGImage {
    let w = 40, h = 25, bytes = w * h * 4
    let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes)
    for i in 0..<(w * h) {
        for channel in 0..<3 { pixels[i * 4 + channel] = channel == colour.rawValue ? 255 : 0 }
        pixels[i * 4 + 3] = 255
    }
    livePictures.add(1, colour.rawValue)
    let info = UnsafeMutableRawPointer(bitPattern: colour.rawValue + 1)
    let provider = CGDataProvider(dataInfo: info, data: pixels, size: bytes) { info, data, _ in
        data.deallocate()
        livePictures.add(-1, Int(bitPattern: info) - 1)
    }!
    return CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    )!
}

typealias CaptureReply = @convention(block) (CGImage?, NSError?) -> Void
typealias ContentReply = @convention(block) (AnyObject?, NSError?) -> Void

enum FakeScreen {
    nonisolated(unsafe) static var windowIDs: [CGWindowID] = [101, 102, 103]
    nonisolated(unsafe) static var colour = Colour.red
    nonisolated(unsafe) static var refused = false
    nonisolated(unsafe) static var failing: Set<CGWindowID> = []
    static let screen: UInt32 = 0
    /// The window, or `screen`, whose capture waits in `held` instead of answering.
    nonisolated(unsafe) static var holding: UInt32?
    nonisolated(unsafe) static var held: [() -> Void] = []
    nonisolated(unsafe) static var captures = 0

    nonisolated(unsafe) static var idKey: UInt8 = 0
    static func make(_ type: AnyClass, _ id: UInt32) -> AnyObject {
        let object = class_createInstance(type, 0) as AnyObject
        objc_setAssociatedObject(object, &idKey, NSNumber(value: id), .OBJC_ASSOCIATION_RETAIN)
        return object
    }
    static func id(_ object: AnyObject) -> UInt32 {
        (objc_getAssociatedObject(object, &idKey) as? NSNumber)?.uint32Value ?? 0
    }

    static func answer(_ filter: AnyObject, _ reply: @escaping CaptureReply) {
        captures += 1
        let id = id(filter), colour = colour
        let send = {
            if failing.contains(id) { reply(nil, NSError(domain: "fake", code: 1)) }
            else { reply(picture(colour), nil) }
        }
        if holding == id { held.append(send) } else { DispatchQueue.main.async(execute: send) }
    }

    static func deliverHeld() {
        let ready = held
        held = []
        holding = nil
        ready.forEach { $0() }
    }

    static func install() {
        func replaceClassMethod(_ type: AnyClass, _ name: String, _ block: Any) {
            guard let method = class_getClassMethod(type, NSSelectorFromString(name)) else {
                print("  FAIL  no +\(name) to replace; stopping before the screen could be read")
                exit(1)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        // Whatever the app calls that isn't answered below must not reach macOS.
        for type in [SCScreenshotManager.self, SCShareableContent.self] as [AnyClass] {
            var n: UInt32 = 0
            guard let methods = class_copyMethodList(object_getClass(type), &n) else { continue }
            for i in 0..<Int(n) {
                let name = NSStringFromSelector(method_getName(methods[i]))
                guard name.hasPrefix("capture") || name.hasPrefix("get") else { continue }
                let stop: @convention(block) (AnyObject) -> Void = { _ in
                    print("  FAIL  the picker called +\(name), which this suite doesn't answer")
                    exit(1)
                }
                method_setImplementation(methods[i], imp_implementationWithBlock(stop))
            }
            free(methods)
        }
        let content: @convention(block) (AnyObject, Bool, Bool, @escaping ContentReply) -> Void = { _, _, _, reply in
            DispatchQueue.main.async {
                refused ? reply(nil, NSError(domain: "fake", code: 2)) : reply(make(SCShareableContent.self, 0), nil)
            }
        }
        replaceClassMethod(SCShareableContent.self, "getShareableContentExcludingDesktopWindows:onScreenWindowsOnly:completionHandler:", content)
        let capture: @convention(block) (AnyObject, AnyObject, AnyObject, @escaping CaptureReply) -> Void = { _, filter, _, reply in
            answer(filter, reply)
        }
        replaceClassMethod(SCScreenshotManager.self, "captureImageWithFilter:configuration:completionHandler:", capture)

        let windows: @convention(block) (AnyObject) -> NSArray = { _ in
            windowIDs.map { make(SCWindow.self, $0) } as NSArray
        }
        let displays: @convention(block) (AnyObject) -> NSArray = { _ in
            DisplayEnumerator.list().map { make(SCDisplay.self, $0.id) } as NSArray
        }
        let none: @convention(block) (AnyObject) -> NSArray = { _ in [] }
        let ident: @convention(block) (AnyObject) -> UInt32 = { id($0) }
        let frame: @convention(block) (AnyObject) -> CGRect = { _ in CGRect(x: 0, y: 0, width: 800, height: 500) }
        let width: @convention(block) (AnyObject) -> Int = { _ in 800 }
        let height: @convention(block) (AnyObject) -> Int = { _ in 500 }
        replace(SCShareableContent.self, NSSelectorFromString("windows"), windows)
        replace(SCShareableContent.self, NSSelectorFromString("displays"), displays)
        replace(SCShareableContent.self, NSSelectorFromString("applications"), none)
        replace(SCWindow.self, NSSelectorFromString("windowID"), ident)
        replace(SCWindow.self, NSSelectorFromString("frame"), frame)
        replace(SCDisplay.self, NSSelectorFromString("displayID"), ident)
        replace(SCDisplay.self, NSSelectorFromString("width"), width)
        replace(SCDisplay.self, NSSelectorFromString("height"), height)

        let ofWindow: @convention(block) (Unmanaged<AnyObject>, AnyObject) -> Unmanaged<AnyObject> = { filter, window in
            objc_setAssociatedObject(filter.takeUnretainedValue(), &idKey, NSNumber(value: id(window)), .OBJC_ASSOCIATION_RETAIN)
            return filter
        }
        let ofDisplay: @convention(block) (Unmanaged<AnyObject>, AnyObject, NSArray, NSArray) -> Unmanaged<AnyObject> = { filter, _, _, _ in filter }
        replace(SCContentFilter.self, NSSelectorFromString("initWithDesktopIndependentWindow:"), ofWindow)
        replace(SCContentFilter.self, NSSelectorFromString("initWithDisplay:excludingApplications:exceptingWindows:"), ofDisplay)
    }
}

@MainActor func pump(_ seconds: Double = 0.25) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
}

/// How much of the picker's panel is `colour`, in cells' worth of picture; -1 with no panel.
/// The screen's colour space shifts the values, so a pixel counts by its strongest channel.
@MainActor func drawn(_ colour: Colour) -> Int {
    guard let view = NSApp.windows.lazy.compactMap({ $0 as? PickerPanel }).last?.contentView else { return -1 }
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let data = rep.bitmapData else { return -1 }
    let others = (0..<3).filter { $0 != colour.rawValue }
    var hits = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            let p = data + y * rep.bytesPerRow + x * rep.bitsPerPixel / 8
            let strongest = Int(p[colour.rawValue])
            if others.allSatisfy({ strongest - Int(p[$0]) > 100 }) { hits += 1 }
        }
    }
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    let cell = Theme.pickerThumbWidth * Theme.pickerThumbWidth / Theme.pickerThumbAspect * scale * scale
    return Int((CGFloat(hits) / cell).rounded())
}

@MainActor func pickerCases() {
    FakeScreen.install()
    let screens = DisplayEnumerator.list().count
    let all = screens + FakeScreen.windowIDs.count
    let picker = PickerController()

    func open(_ colour: Colour) {
        FakeScreen.colour = colour
        picker.show()
    }

    open(.red)
    check("a new opening starts with stand-ins", drawn(.red) == 0)
    pump()
    check("every screen and window gets its picture", drawn(.red) == all, "\(drawn(.red)) of \(all) drawn")
    picker.close(cancelled: true)
    pump()
    check("closing lets go of every picture", livePictures.total == 0, "\(livePictures.total) still held")

    FakeScreen.failing = [102]
    open(.green)
    check("the next opening shows none of the last one's pictures", drawn(.red) == 0, "\(drawn(.red)) old drawn")
    pump()
    check("then only pictures it took itself", drawn(.red) == 0 && drawn(.green) == all - 1,
          "\(drawn(.red)) old and \(drawn(.green)) new drawn, want 0 and \(all - 1)")
    picker.close(cancelled: false)
    FakeScreen.failing = []
    pump()

    FakeScreen.refused = true
    open(.blue)
    pump()
    let old = drawn(.red) + drawn(.green)
    check("macOS refusing the screen leaves stand-ins", old == 0 && drawn(.blue) == 0, "\(old) old drawn")
    picker.close(cancelled: true)
    FakeScreen.refused = false
    pump()

    var asked = FakeScreen.captures
    open(.blue)
    picker.close(cancelled: true)
    pump()
    check("closing at once takes no picture", FakeScreen.captures == asked, "\(FakeScreen.captures - asked) taken")

    for (name, target) in [("screen", FakeScreen.screen), ("window", 102)] {
        FakeScreen.holding = target
        open(.blue)
        pump()
        picker.close(cancelled: true)
        asked = FakeScreen.captures
        check("a \(name) capture is under way as the picker closes", FakeScreen.held.count == 1, "\(FakeScreen.held.count)")
        FakeScreen.deliverHeld()
        pump()
        check("the late \(name) picture is let go", livePictures.of(.blue) == 0, "\(livePictures.of(.blue)) held")
        check("no more are taken after the \(name) one", FakeScreen.captures == asked, "\(FakeScreen.captures - asked) more")

        FakeScreen.holding = target
        open(.blue)
        pump()
        picker.close(cancelled: true)
        let late = FakeScreen.held
        FakeScreen.held = []
        open(.green)
        pump()
        late.forEach { $0() }
        pump()
        check("a late \(name) picture stays out of the next opening", drawn(.blue) == 0, "\(drawn(.blue)) late drawn")
        FakeScreen.deliverHeld()
        pump()
        check("which still fills with its own after a late \(name) one", drawn(.green) == all && drawn(.blue) == 0,
              "\(drawn(.green)) own and \(drawn(.blue)) late drawn, want \(all) and 0")
        picker.close(cancelled: true)
        pump()
    }
    check("nothing is held at the end", livePictures.total == 0, "\(livePictures.total) still held")
    check("nothing was shown", NSApp.windows.allSatisfy { !$0.isVisible })
}
