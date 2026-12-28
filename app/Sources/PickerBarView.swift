// The bar's look. PickerBar says where each part is, and the panel under it takes the clicks.

import SwiftUI

/// What the bar shows. A picture is nil until it is ready.
struct BarContents: Equatable {
    struct Recording: Equatable {
        let url: URL
        var length: String?
        /// Its first frame, for the bar and for the larger picture.
        var small: CGImage?
        var large: CGImage?
    }

    struct Background: Equatable {
        let id: String
        let url: URL
        var small: CGImage?
        var large: CGImage?
    }

    var recording: Recording?
    var backgrounds: [Background] = []
    /// The background in use, by id.
    var selected: String?

    var holdings: BarHoldings { BarHoldings(hasRecording: recording != nil, backgrounds: backgrounds.count) }
    var selectedIndex: Int? { backgrounds.firstIndex { $0.id == selected } }
}

struct PickerBarView: View, Equatable {
    let bar: PickerBar
    var contents = BarContents()
    var pointedAt: PickerBar.Part?

    /// Room for the shadow to draw in.
    static let shadowMargin: CGFloat = 60

    private static let fade: CGFloat = 22
    /// How far a ring reaches past its picture, so the strip doesn't cut it.
    private static let ringReach: CGFloat = 4

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let recording = contents.recording, let place = bar.recording {
                picture(recording.small, corner: 7)
                    .overlay(alignment: .bottomTrailing) { length(recording.length) }
                    .overlay(ring(corner: 7, isPointedAt: pointedAt == .recording))
                    .placed(at: local(place))
            }
            if let strip = bar.strip {
                let shown = strip.insetBy(dx: -Self.ringReach, dy: -Self.ringReach)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(contents.backgrounds.enumerated()), id: \.element.id) { i, background in
                        picture(background.small, corner: 5)
                            .overlay(ring(corner: 5, isPointedAt: pointedAt == .background(i), isSelected: background.id == contents.selected))
                            .placed(at: bar.tile(i).offsetBy(dx: -shown.minX, dy: -shown.minY))
                    }
                }
                .frame(width: shown.width, height: shown.height, alignment: .topLeading)
                .mask(fadedEnds(of: shown.width))
                .placed(at: local(shown))
            }
            ForEach(bar.splits, id: \.minX) { Theme.divider.placed(at: local($0)) }
            DisplayGlyph()
                .stroke(pointedAt == .screen ? Color.white : Color.white.opacity(0.77), style: DisplayGlyph.line)
                .frame(width: DisplayGlyph.size, height: DisplayGlyph.size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(shape(7).fill(pointedAt == .screen ? Theme.pickerSelectedFill : .clear))
                .placed(at: local(bar.button))
        }
        .frame(width: bar.frame.width, height: bar.frame.height, alignment: .topLeading)
        .background(Theme.pickerBar, in: shape(Theme.pickerCorner))
        .overlay(shape(Theme.pickerCorner).strokeBorder(Theme.pillRing, lineWidth: 1))
        .overlay(shape(Theme.pickerCorner + 0.5).strokeBorder(.black.opacity(0.6), lineWidth: 0.5).padding(-0.5))
        .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
        .padding(Self.shadowMargin)
    }

    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -bar.frame.minX, dy: -bar.frame.minY) }

    private func shape(_ corner: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    private func picture(_ image: CGImage?, corner: CGFloat) -> some View {
        ZStack {
            Theme.kbdFill
            if let image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipShape(shape(corner))
    }

    /// Round the outside of a picture. The background in use has a gap inside its own.
    @ViewBuilder
    private func ring(corner: CGFloat, isPointedAt: Bool, isSelected: Bool = false) -> some View {
        if isSelected {
            shape(corner + 3).strokeBorder(Theme.pickerAccent, lineWidth: 2).padding(-3)
        } else if isPointedAt {
            shape(corner + 2).strokeBorder(.white, lineWidth: 2).padding(-2)
        } else {
            shape(corner + 1).strokeBorder(Theme.pillRing, lineWidth: 1).padding(-1)
        }
    }

    @ViewBuilder
    private func length(_ text: String?) -> some View {
        if let text {
            Text(text)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(height: 15)
                .background(.black.opacity(0.65), in: shape(4))
                .padding(4)
        }
    }

    /// The strip fades out at an end that has more past it.
    private func fadedEnds(of width: CGFloat) -> LinearGradient {
        func stops(_ hidden: CGFloat) -> [(Color, CGFloat)] {
            let faded = min(hidden, Self.fade)
            return [(faded > 0 ? .clear : .black, 0), (faded > 0 ? .clear : .black, Self.ringReach), (.black, Self.ringReach + faded)]
        }
        let left = stops(bar.scrolled), right = stops(bar.maxScroll - bar.scrolled)
        return LinearGradient(
            stops: left.map { .init(color: $0.0, location: $0.1 / width) } + right.reversed().map { .init(color: $0.0, location: 1 - $0.1 / width) },
            startPoint: .leading, endPoint: .trailing
        )
    }
}

private extension View {
    func placed(at r: CGRect) -> some View {
        frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
    }
}

/// A display, drawn on a 256-unit grid.
struct DisplayGlyph: Shape {
    static let size: CGFloat = 28
    static let line = StrokeStyle(lineWidth: 12 * size / 256, lineCap: .round, lineJoin: .round)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: 32, y: 48, width: 192, height: 144), cornerSize: CGSize(width: 16, height: 16))
        path.move(to: CGPoint(x: 96, y: 224))
        path.addLine(to: CGPoint(x: 160, y: 224))
        return path.applying(CGAffineTransform(scaleX: rect.width / 256, y: rect.height / 256))
    }
}
