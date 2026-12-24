// Pointing: which window or display is lit while choosing what to record.
//
// Every frame here is in CGWindowList's space: points, top-left origin, with the
// main display at zero. Windows run front to back.

import AppKit

struct Desktop: Equatable {
    struct Screen: Equatable {
        let display: CapturableDisplay
        let frame: CGRect
        /// Without the menu bar and the Dock.
        let visible: CGRect
        let scale: CGFloat
    }

    var windows: [CapturableWindow]
    var screens: [Screen]

    func screen(at p: CGPoint) -> Screen? {
        screens.first { $0.frame.contains(p) } ?? screens.first
    }

    /// The display most of a window is on.
    func screen(of window: CapturableWindow) -> Screen? {
        screens.max { $0.frame.intersection(window.bounds).area < $1.frame.intersection(window.bounds).area }
    }

    func inFront(of window: CapturableWindow) -> [CGRect] {
        guard let i = windows.firstIndex(where: { $0.id == window.id }) else { return [] }
        return windows[..<i].map(\.bounds).filter { $0.intersects(window.bounds) }
    }

    /// Less than a quarter of it shows.
    func isHidden(_ window: CapturableWindow) -> Bool {
        var showing = screens.map { $0.frame.intersection(window.bounds) }.filter { !$0.isEmpty }
        for cover in inFront(of: window) { showing = showing.flatMap { $0.subtracting(cover) } }
        return showing.reduce(0) { $0 + $1.area } < window.bounds.area / 4
    }

    /// The same displays in the same places, so panels laid over one still cover the other.
    func hasSameScreens(as other: Desktop) -> Bool {
        screens.map(\.display.id) == other.screens.map(\.display.id) && screens.map(\.frame) == other.screens.map(\.frame)
    }

    static func current() -> Desktop {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let screens = NSScreen.screens.compactMap { screen -> Screen? in
            guard let id = screen.displayID, let display = DisplayEnumerator.display(id: id) else { return nil }
            let visible = screen.visibleFrame
            return Screen(display: display, frame: CGDisplayBounds(id),
                          visible: CGRect(x: visible.minX, y: top - visible.maxY, width: visible.width, height: visible.height),
                          scale: screen.backingScaleFactor)
        }
        return Desktop(windows: WindowEnumerator.list(), screens: screens)
    }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }

    /// What is left of it round a hole: up to four pieces that don't overlap.
    func subtracting(_ hole: CGRect) -> [CGRect] {
        let cut = intersection(hole)
        guard !cut.isEmpty else { return [self] }
        return [
            CGRect(x: minX, y: minY, width: width, height: cut.minY - minY),
            CGRect(x: minX, y: cut.maxY, width: width, height: maxY - cut.maxY),
            CGRect(x: minX, y: cut.minY, width: cut.minX - minX, height: cut.height),
            CGRect(x: cut.maxX, y: cut.minY, width: maxX - cut.maxX, height: cut.height),
        ].filter { !$0.isEmpty }
    }
}

/// The bar at the bottom of the display the pointer is on. Its buttons hang from its
/// right end, so whatever joins them on the left doesn't move them.
struct PickerBar: Equatable {
    enum Part { case windows, screen }

    let parts: [Part]
    let frame: CGRect

    static let height: CGFloat = 84
    static let button: CGFloat = 44
    static let gap: CGFloat = 4
    static let padding: CGFloat = 10

    init(_ parts: [Part], on screen: Desktop.Screen) {
        self.parts = parts
        let n = CGFloat(parts.count)
        let width = 2 * Self.padding + n * Self.button + (n - 1) * Self.gap
        let bottom = screen.visible.maxY - screen.visible.height * Theme.pillBottomFraction
        frame = CGRect(x: (screen.visible.midX - width / 2).rounded(), y: (bottom - Self.height).rounded(), width: width, height: Self.height)
    }

    func frame(of part: Part) -> CGRect? {
        parts.firstIndex(of: part).map { i in
            CGRect(x: frame.maxX - Self.padding - Self.button - CGFloat(parts.count - 1 - i) * (Self.button + Self.gap),
                   y: frame.midY - Self.button / 2, width: Self.button, height: Self.button)
        }
    }

    func part(at p: CGPoint) -> Part? { parts.first { frame(of: $0)?.contains(p) == true } }
}

/// Every window side by side, each on its own display, none over another.
struct Spread: Equatable {
    struct Seat: Equatable {
        let window: CapturableWindow
        let frame: CGRect
        let row: Int
    }

    private(set) var seats: [Seat]

    static let gap = CGSize(width: 30, height: 32)
    static let margin = CGSize(width: 60, height: 32)

    init(of desktop: Desktop) {
        var firstRow = 0
        seats = desktop.screens.flatMap { screen -> [Seat] in
            let area = CGRect(x: screen.visible.minX, y: screen.visible.minY,
                              width: screen.visible.width, height: PickerBar([.screen], on: screen).frame.minY - screen.visible.minY)
                .insetBy(dx: Self.margin.width, dy: Self.margin.height)
            let rows = Self.rows(of: desktop.windows.filter { desktop.screen(of: $0) == screen }, in: area)
            defer { firstRow += rows.count }
            return rows.enumerated().flatMap { i, row in row.map { Seat(window: $0.0, frame: $0.1, row: firstRow + i) } }
        }
    }

    func seat(at p: CGPoint) -> Seat? { seats.first { $0.frame.contains(p) } }

    mutating func keep(_ open: [CapturableWindow]) { seats.removeAll { seat in !open.contains { $0.id == seat.window.id } } }

    /// The number of rows that makes the windows largest, none larger than it really is.
    private static func rows(of windows: [CapturableWindow], in area: CGRect) -> [[(CapturableWindow, CGRect)]] {
        guard !windows.isEmpty, area.width > 0, area.height > 0 else { return [] }
        let layouts = (1...windows.count).map { count -> (rows: [ArraySlice<CapturableWindow>], height: CGFloat) in
            var rest = windows[...]
            let rows = (0..<count).map { i -> ArraySlice<CapturableWindow> in
                let n = (rest.count + count - i - 1) / (count - i)
                defer { rest = rest.dropFirst(n) }
                return rest.prefix(n)
            }
            let fitting = rows.map { row in
                (area.width - CGFloat(row.count - 1) * gap.width) / row.reduce(0) { $0 + $1.bounds.width / $1.bounds.height }
            }
            return (rows, min((area.height - CGFloat(count - 1) * gap.height) / CGFloat(count), fitting.min()!))
        }
        let best = layouts.max { $0.height < $1.height }!
        guard best.height > 0 else { return [] }

        let heights = best.rows.map { row in row.map { min($0.bounds.height, best.height) }.max()! }
        var y = area.midY - (heights.reduce(0, +) + CGFloat(heights.count - 1) * gap.height) / 2
        return zip(best.rows, heights).map { row, rowHeight in
            let sizes = row.map { window -> CGSize in
                let k = min(1, best.height / window.bounds.height)
                return CGSize(width: window.bounds.width * k, height: window.bounds.height * k)
            }
            var x = area.midX - (sizes.reduce(0) { $0 + $1.width } + CGFloat(sizes.count - 1) * gap.width) / 2
            defer { y += rowHeight + gap.height }
            return zip(row, sizes).map { window, size in
                defer { x += size.width + gap.width }
                return (window, CGRect(x: x, y: y + (rowHeight - size.height) / 2, width: size.width, height: size.height))
            }
        }
    }
}

struct Pointing {
    enum Arrow { case left, right, up, down }

    private(set) var desktop: Desktop
    private(set) var pointer: CGPoint
    /// Windows are left alone and only displays light up, for Record Entire Screen….
    private(set) var screensOnly: Bool
    private(set) var spread: Spread?
    private(set) var hidesWindows = false
    /// The seat the arrows chose, until the pointer moves away from where it was.
    private var chosen: (id: CGWindowID, from: CGPoint)?

    /// How far a hand drifts while its other one is on the keys, in points.
    static let slack: CGFloat = 12

    init(desktop: Desktop, pointer: CGPoint, screensOnly: Bool = false) {
        self.desktop = desktop
        self.pointer = pointer
        self.screensOnly = screensOnly
        hidesWindows = desktop.windows.contains(where: desktop.isHidden)
    }

    /// The windows button is there only for windows that can't be seen to point at.
    var bar: PickerBar? {
        desktop.screen(at: pointer).map { PickerBar((hidesWindows || spread != nil ? [.windows] : []) + [.screen], on: $0) }
    }

    var part: PickerBar.Part? { chosen == nil ? bar?.part(at: pointer) : nil }

    /// What a click would record. The bar covers what is under it, and the ground between
    /// spread windows is nothing. Bare desktop and the menu bar are the whole display.
    var lit: CaptureTarget? {
        if let chosen { return window(chosen.id).map(CaptureTarget.window) }
        guard let screen = desktop.screen(at: pointer), let bar else { return nil }
        if bar.frame.contains(pointer) { return part == .screen ? .display(screen.display) : nil }
        if let spread { return spread.seat(at: pointer).flatMap { window($0.window.id) }.map(CaptureTarget.window) }
        let inMenuBar = pointer.y < screen.visible.minY
        if !screensOnly, !inMenuBar, let window = desktop.windows.first(where: { $0.bounds.contains(pointer) }) {
            return .window(window)
        }
        return .display(screen.display)
    }

    private func window(_ id: CGWindowID) -> CapturableWindow? { desktop.windows.first { $0.id == id } }

    mutating func onlyScreens() {
        screensOnly = true
        spread = nil
        chosen = nil
    }

    mutating func toggleSpread() {
        spread = spread == nil ? Spread(of: desktop) : nil
        screensOnly = false
        chosen = nil
    }

    /// Arrows move the light from seat to seat; up and down go to the nearest one in that row.
    mutating func go(_ arrow: Arrow) {
        guard let seats = spread?.seats, !seats.isEmpty else { return }
        var now: Int?
        if case let .window(window)? = lit { now = seats.firstIndex { $0.window.id == window.id } }
        var next = 0
        if let now {
            switch arrow {
            case .left: next = max(now - 1, 0)
            case .right: next = min(now + 1, seats.count - 1)
            case .up, .down:
                let row = seats[now].row + (arrow == .up ? -1 : 1)
                next = seats.indices.filter { seats[$0].row == row }
                    .min { abs(seats[$0].frame.midX - seats[now].frame.midX) < abs(seats[$1].frame.midX - seats[now].frame.midX) } ?? now
            }
        }
        chosen = (seats[next].window.id, pointer)
    }

    mutating func move(to p: CGPoint) {
        pointer = p
        if let chosen, hypot(p.x - chosen.from.x, p.y - chosen.from.y) > Self.slack { self.chosen = nil }
    }

    /// Pressing the button is pointing, wherever the arrows had got to.
    mutating func press(at p: CGPoint) {
        pointer = p
        chosen = nil
    }

    /// Windows open, close, move and change order while someone points. Spread windows
    /// keep their places; one that closes leaves its place empty.
    mutating func see(_ now: Desktop) {
        guard now != desktop else { return }
        desktop = now
        hidesWindows = now.windows.contains(where: now.isHidden)
        spread?.keep(now.windows)
        if let chosen, window(chosen.id) == nil { self.chosen = nil }
    }
}
