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

}

/// What there is to offer on the bar. A part with nothing to offer isn't there.
struct BarHoldings: Equatable {
    var hasRecording = false
    /// One background is no choice.
    var backgrounds = 0
}

/// The bar at the bottom of the display the pointer is on: the last recording, the
/// backgrounds, and a button that records that whole display.
struct PickerBar: Equatable {
    enum Part: Equatable {
        case recording
        case background(Int)
        case screen
    }

    let frame: CGRect
    private(set) var recording: CGRect?
    /// Where the backgrounds show. When there are more than fit they scroll sideways under it.
    private(set) var strip: CGRect?
    private(set) var splits: [CGRect] = []
    let button: CGRect
    let scrolled: CGFloat
    let maxScroll: CGFloat
    private let backgrounds: Int

    static let padding: CGFloat = 10
    static let gap: CGFloat = 12
    static let buttonSize: CGFloat = 44
    static let recordingSize = CGSize(width: 99, height: 62)
    static let tileSize = CGSize(width: 44, height: 28)
    static let tileGap: CGFloat = 6
    static let columnsShown = 4
    /// The gap between the bar and the larger picture over it.
    static let largerGap: CGFloat = 10

    private static let step = CGSize(width: tileSize.width + tileGap, height: tileSize.height + tileGap)

    init(on screen: Desktop.Screen, holding: BarHoldings = BarHoldings(), scrolled: CGFloat = 0) {
        backgrounds = holding.backgrounds > 1 ? holding.backgrounds : 0
        let columns = (backgrounds + 1) / 2
        maxScroll = CGFloat(max(columns - Self.columnsShown, 0)) * Self.step.width
        self.scrolled = min(max(scrolled, 0), maxScroll)

        let stripWidth = CGFloat(min(columns, Self.columnsShown)) * Self.step.width - Self.tileGap
        let holdsPictures = holding.hasRecording || backgrounds > 0
        let inner = holdsPictures ? Self.recordingSize.height : Self.buttonSize
        let widths = [holding.hasRecording ? Self.recordingSize.width : nil, backgrounds > 0 ? stripWidth : nil, Self.buttonSize].compactMap { $0 }
        let split = Self.gap + 1 + Self.gap
        let size = CGSize(width: widths.reduce(0, +) + CGFloat(widths.count - 1) * split + 2 * Self.padding, height: inner + 2 * Self.padding)
        frame = CGRect(origin: CGPoint(x: (screen.visible.midX - size.width / 2).rounded(), y: (Self.bottom(on: screen) - size.height).rounded()), size: size)

        var x = frame.minX + Self.padding
        let top = frame.minY + Self.padding
        if holding.hasRecording {
            recording = CGRect(origin: CGPoint(x: x, y: top), size: Self.recordingSize)
            x += Self.recordingSize.width + split
        }
        if backgrounds > 0 {
            strip = CGRect(x: x, y: top, width: stripWidth, height: inner)
            x += stripWidth + split
        }
        button = CGRect(x: x, y: top, width: Self.buttonSize, height: inner)
        splits = [recording, strip].compactMap { $0 }.map {
            CGRect(x: $0.maxX + Self.gap, y: frame.midY - 22, width: 1, height: 44)
        }
    }

    private static func bottom(on screen: Desktop.Screen) -> CGFloat {
        screen.visible.maxY - screen.visible.height * Theme.pillBottomFraction
    }

    /// The top of the bar at its tallest, whatever it holds now.
    static func top(on screen: Desktop.Screen) -> CGFloat {
        bottom(on: screen) - recordingSize.height - 2 * padding
    }

    /// Backgrounds that fit read along each row. More run down each column, so scrolling
    /// brings them in order.
    func tile(_ i: Int) -> CGRect {
        guard let strip else { return .null }
        let place = maxScroll > 0 ? (column: i / 2, row: i % 2) : (column: i % ((backgrounds + 1) / 2), row: i / ((backgrounds + 1) / 2))
        return CGRect(origin: CGPoint(x: strip.minX - scrolled + CGFloat(place.column) * Self.step.width,
                                      y: strip.minY + CGFloat(place.row) * Self.step.height), size: Self.tileSize)
    }

    func part(at p: CGPoint) -> Part? {
        if button.contains(p) { return .screen }
        if recording?.contains(p) == true { return .recording }
        // The gaps between backgrounds belong to the nearest, so sweeping along them never lets go.
        let half = Self.tileGap / 2
        guard let strip, strip.insetBy(dx: -half, dy: -half).contains(p) else { return nil }
        return (0..<backgrounds).first { tile($0).insetBy(dx: -half, dy: -half).contains(p) }.map(Part.background)
    }

    /// Where a larger picture of a part goes: over it, and between the ends of the bar.
    func larger(_ size: CGSize, over part: Part) -> CGRect {
        let middle: CGFloat
        switch part {
        case .recording: middle = recording?.midX ?? frame.midX
        case let .background(i): middle = tile(i).midX
        case .screen: middle = button.midX
        }
        let x = size.width > frame.width ? frame.midX - size.width / 2
            : min(max(middle - size.width / 2, frame.minX), frame.maxX - size.width)
        return CGRect(x: x, y: frame.minY - Self.largerGap - size.height, width: size.width, height: size.height)
    }

    /// The scroll that puts a background in the middle, as far as there is any.
    static func scroll(toShow i: Int) -> CGFloat {
        CGFloat(i / 2) * step.width + tileSize.width / 2 - (CGFloat(columnsShown) * step.width - tileGap) / 2
    }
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
                              width: screen.visible.width, height: PickerBar.top(on: screen) - screen.visible.minY)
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
    /// The menu bar icon, when a click on it began this. A second one ends it.
    let icon: CGRect?
    /// Still up in the menu bar after that click, where nothing lights.
    private var isLeavingIcon: Bool
    private(set) var spread: Spread?
    /// Nil until it is known what the bar holds. There is no bar until then.
    private(set) var holdings: BarHoldings?
    private var scrolled: CGFloat = 0
    /// The seat the arrows chose, until the pointer moves away from where it was.
    private var chosen: (id: CGWindowID, from: CGPoint)?

    /// How far a hand drifts while its other one is on the keys, in points.
    static let slack: CGFloat = 12

    init(desktop: Desktop, pointer: CGPoint, icon: CGRect? = nil, holdings: BarHoldings? = BarHoldings()) {
        self.desktop = desktop
        self.pointer = pointer
        self.icon = icon
        isLeavingIcon = icon != nil
        self.holdings = holdings
    }

    var bar: PickerBar? {
        guard let holdings, let screen = desktop.screen(at: pointer) else { return nil }
        return PickerBar(on: screen, holding: holdings, scrolled: scrolled)
    }

    var isOnBar: Bool { bar?.frame.contains(pointer) == true }

    /// The part of the bar the pointer is on.
    var part: PickerBar.Part? { chosen == nil ? bar?.part(at: pointer) : nil }

    var isOnButton: Bool { part == .screen }

    var isOnIcon: Bool { icon?.contains(pointer) == true }

    /// The front window on the display the bar is on.
    var front: CapturableWindow? {
        let here = desktop.screen(at: pointer)
        return desktop.windows.first { desktop.screen(of: $0) == here }
    }

    /// What a click would record. The bar covers what is under it, and the ground between
    /// spread windows is nothing. Bare desktop and the menu bar are the whole display.
    var lit: CaptureTarget? {
        if let chosen { return window(chosen.id).map(CaptureTarget.window) }
        guard let screen = desktop.screen(at: pointer), !isOnIcon, !isLeavingIcon else { return nil }
        if isOnBar { return isOnButton ? .display(screen.display) : nil }
        if let spread { return spread.seat(at: pointer).flatMap { window($0.window.id) }.map(CaptureTarget.window) }
        let inMenuBar = pointer.y < screen.visible.minY
        if !inMenuBar, let window = desktop.windows.first(where: { $0.bounds.contains(pointer) }) {
            return .window(window)
        }
        return .display(screen.display)
    }

    private func window(_ id: CGWindowID) -> CapturableWindow? { desktop.windows.first { $0.id == id } }

    /// The bar holds this now. The first time, the background in use is scrolled into view.
    mutating func hold(_ now: BarHoldings, showing background: Int?) {
        if holdings == nil, let background { scrolled = PickerBar.scroll(toShow: background) }
        holdings = now
        scrolled = bar?.scrolled ?? 0
    }

    mutating func scroll(by distance: CGFloat) {
        guard isOnBar, let bar else { return }
        scrolled = min(max(bar.scrolled + distance, 0), bar.maxScroll)
    }

    mutating func toggleSpread() {
        spread = spread == nil ? Spread(of: desktop) : nil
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
        // The icon's own foot counts too: a menu bar that hides itself takes no room from the display.
        if let icon, let screen = desktop.screen(at: p), p.y >= max(screen.visible.minY, screen.frame.contains(icon) ? icon.maxY : 0) {
            isLeavingIcon = false
        }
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
        spread?.keep(now.windows)
        if let chosen, window(chosen.id) == nil { self.chosen = nil }
    }
}
