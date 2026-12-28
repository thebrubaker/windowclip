// What one display shows while pointing: everything dimmed except what a click
// would record, with a ring round it. Or every window spread out, the lit one bright.

import AppKit
import QuartzCore
import SwiftUI

struct PickerScene: Equatable {
    enum Subject: Equatable {
        case nothing
        case display(CGRect)
        /// A window as it stands, with whatever covers it left dimmed over it.
        case window(CGRect, covers: [CGRect])
    }

    struct Seat: Equatable {
        let window: CapturableWindow
        let frame: CGRect
        var isLit = false
        var picture: CGImage?
    }

    var subject: Subject = .nothing
    var spread: [Seat]?
    /// The menu bar icon, left clear of the dim: a click there puts choosing away.
    var icon: CGRect?

    var withoutPictures: PickerScene {
        PickerScene(subject: subject, spread: spread?.map { Seat(window: $0.window, frame: $0.frame, isLit: $0.isLit) }, icon: icon)
    }
}

extension Pointing {
    /// The bar's button lifts everything, the spread too, off the display it would record.
    func scene(photos: [CGWindowID: CGImage]) -> PickerScene {
        var window: CapturableWindow?
        switch lit {
        case let .display(display)?:
            return PickerScene(subject: desktop.screens.first { $0.display.id == display.id }.map { .display($0.frame) } ?? .nothing, icon: icon)
        case let .window(found)?:
            window = found
        case nil:
            break
        }
        if let spread {
            return PickerScene(spread: spread.seats.map {
                .init(window: $0.window, frame: $0.frame, isLit: $0.window.id == window?.id, picture: photos[$0.window.id])
            })
        }
        return PickerScene(subject: window.map { .window($0.bounds, covers: desktop.inFront(of: $0)) } ?? .nothing, icon: icon)
    }
}

@MainActor
final class PickerHighlight {
    let root = CALayer()
    private let dim = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let ringMask = CAShapeLayer()
    /// Opaque: the real windows are still there behind the spread ones.
    private let ground = CALayer()
    private let title = CATextLayer()
    private var seats: [CGWindowID: SeatLayer] = [:]
    private var shown = PickerScene()
    private let screen: Desktop.Screen

    static let ringWidth: CGFloat = 3
    static let titleWidth: CGFloat = 480

    init(screen: Desktop.Screen) {
        self.screen = screen
        root.frame = CGRect(origin: .zero, size: screen.frame.size)
        root.masksToBounds = true
        dim.fillColor = NSColor.black.withAlphaComponent(0.45).cgColor
        dim.fillRule = .evenOdd
        ring.fillColor = nil
        ring.strokeColor = NSColor(Theme.pickerAccent).cgColor
        ring.lineWidth = Self.ringWidth
        ringMask.fillRule = .evenOdd
        ground.frame = root.bounds
        ground.backgroundColor = NSColor(srgbRed: 24 / 255, green: 27 / 255, blue: 32 / 255, alpha: 1).cgColor
        title.font = Theme.labelNSFont
        title.fontSize = Theme.labelNSFont.pointSize
        title.foregroundColor = NSColor.white.cgColor
        title.alignmentMode = .center
        title.truncationMode = .end
        title.contentsScale = screen.scale
        for layer in [dim, ring, ground, title] { root.addSublayer(layer) }
    }

    func show(_ scene: PickerScene, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if animated, scene.withoutPictures != shown.withoutPictures {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.1
            root.add(fade, forKey: "fade")
        }
        shown = scene
        showSubject(scene.subject, icon: scene.icon)
        showSpread(scene.spread, animated: animated)
    }

    /// The lit window is on its way to the front of whatever covers it.
    func uncover() {
        guard case let .window(frame, covers) = shown.subject, !covers.isEmpty else { return }
        var scene = shown
        scene.subject = .window(frame, covers: [])
        show(scene, animated: true)
    }

    private func showSubject(_ subject: PickerScene.Subject, icon: CGRect?) {
        let all = CGPath(rect: root.bounds, transform: nil)
        var clear: CGPath = CGMutablePath()
        if let icon, screen.frame.contains(icon) { clear = rounded(local(icon).insetBy(dx: 0, dy: 3), 8) }
        ring.path = nil
        ring.mask = nil
        switch subject {
        case let .display(frame) where frame == screen.frame:
            clear = all
            ring.path = CGPath(rect: root.bounds.insetBy(dx: Self.ringWidth / 2, dy: Self.ringWidth / 2), transform: nil)
        case .nothing, .display:
            break
        case let .window(frame, covers):
            let over = covers.map { shape(of: $0) }
            clear = clear.union(over.reduce(shape(of: frame)) { $0.subtracting($1) })
            ring.path = shape(of: frame, outsetBy: Self.ringWidth / 2)
            if !over.isEmpty {
                ringMask.path = over.reduce(all) { $0.subtracting($1) }
                ring.mask = ringMask
            }
        }
        let dimmed = CGMutablePath()
        dimmed.addPath(all)
        dimmed.addPath(clear)
        dim.path = dimmed
    }

    private func showSpread(_ spread: [PickerScene.Seat]?, animated: Bool) {
        let here = (spread ?? []).filter { $0.frame.intersects(screen.frame) }
        ground.isHidden = spread == nil
        for (id, layer) in seats where !here.contains(where: { $0.window.id == id }) {
            layer.root.removeFromSuperlayer()
            seats[id] = nil
        }
        for seat in here {
            let layer = seats[seat.window.id] ?? {
                let made = SeatLayer(seat, at: local(seat.frame), corner: corner(of: seat.window.bounds), scale: screen.scale)
                root.insertSublayer(made.root, below: title)
                seats[seat.window.id] = made
                return made
            }()
            layer.show(seat, animated: animated)
        }
        let lit = here.first(where: \.isLit)
        title.isHidden = lit == nil
        if let lit {
            let place = local(lit.frame)
            title.string = lit.window.title.isEmpty ? lit.window.app : lit.window.title
            let height = ceil(Theme.labelNSFont.boundingRectForFont.height)
            title.frame = CGRect(x: place.midX - Self.titleWidth / 2, y: place.minY - 7 - height, width: Self.titleWidth, height: height)
        }
    }

    /// Top-left points on the desktop to this layer's bottom-left ones.
    private func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - screen.frame.minX, y: screen.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    /// macOS doesn't say how round another app's window is; these are its usual corners.
    private func corner(of frame: CGRect) -> CGFloat {
        if frame.contains(screen.frame) { return 0 }
        if #available(macOS 26, *) { return 16 }
        return 10
    }

    private func shape(of frame: CGRect, outsetBy d: CGFloat = 0) -> CGPath {
        rounded(local(frame), corner(of: frame), outsetBy: d)
    }
}

private func rounded(_ rect: CGRect, _ corner: CGFloat, outsetBy d: CGFloat = 0) -> CGPath {
    let r = rect.insetBy(dx: -d, dy: -d)
    guard corner > 0 else { return CGPath(rect: r, transform: nil) }
    let c = min(corner + d, r.width / 2, r.height / 2)
    return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
}

/// One spread window: a card with its app's icon until its picture comes.
@MainActor
private final class SeatLayer {
    let root = CALayer()
    private let card = CAShapeLayer()
    private let icon = CALayer()
    private let picture = CALayer()
    private let veil = CAShapeLayer()
    /// A dark window has no edge of its own on the dark ground.
    private let edge = CAShapeLayer()
    private let ring = CAShapeLayer()

    init(_ seat: PickerScene.Seat, at place: CGRect, corner: CGFloat, scale: CGFloat) {
        root.frame = place
        let round = corner * place.height / max(seat.window.bounds.height, 1)
        let shape = rounded(root.bounds, round)
        root.shadowPath = shape
        root.shadowOpacity = 0.45
        root.shadowRadius = 25
        root.shadowOffset = CGSize(width: 0, height: -18)
        card.path = shape
        card.fillColor = NSColor(white: 0.28, alpha: 1).cgColor
        let size = min(64, place.height * 0.4, place.width * 0.4)
        icon.frame = CGRect(x: (place.width - size) / 2, y: (place.height - size) / 2, width: size, height: size)
        icon.contentsGravity = .resizeAspect
        icon.contentsScale = scale
        icon.contents = seat.window.icon?.layerContents(forContentsScale: scale)
        picture.frame = root.bounds
        picture.contentsGravity = .resize
        veil.path = shape
        veil.fillColor = NSColor.black.withAlphaComponent(0.45).cgColor
        edge.path = rounded(root.bounds, round, outsetBy: -0.5)
        edge.fillColor = nil
        edge.strokeColor = NSColor.white.withAlphaComponent(0.14).cgColor
        edge.lineWidth = 1
        ring.path = rounded(root.bounds, round, outsetBy: PickerHighlight.ringWidth / 2)
        ring.fillColor = nil
        ring.strokeColor = NSColor(Theme.pickerAccent).cgColor
        ring.lineWidth = PickerHighlight.ringWidth
        for layer in [card, icon, picture, veil, edge, ring] { root.addSublayer(layer) }
    }

    func show(_ seat: PickerScene.Seat, animated: Bool) {
        veil.isHidden = seat.isLit
        edge.isHidden = seat.isLit
        ring.isHidden = !seat.isLit
        let hadPicture = picture.contents != nil
        picture.contents = seat.picture
        card.isHidden = seat.picture != nil
        icon.isHidden = seat.picture != nil
        if animated, !hadPicture, seat.picture != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.15
            root.add(fade, forKey: "fade")
        }
    }
}
