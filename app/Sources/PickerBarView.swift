// The bar's look. PickerBar says where its parts are, and the panel under it takes the clicks.

import SwiftUI

struct PickerBarView: View, Equatable {
    let bar: PickerBar
    var pointedAt: PickerBar.Part?
    var isSpread = false

    /// Room for the shadow to draw in.
    static let shadowMargin: CGFloat = 60

    var body: some View {
        HStack(spacing: PickerBar.gap) {
            ForEach(bar.parts, id: \.self) { part in
                let isOn = part == pointedAt || (part == .windows && isSpread)
                PickerGlyph(part: part)
                    .stroke(isOn ? Color.white : Color.white.opacity(0.77), style: PickerGlyph.line)
                    .frame(width: PickerGlyph.size, height: PickerGlyph.size)
                    .frame(width: PickerBar.button, height: PickerBar.button)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOn ? Theme.pickerSelectedFill : .clear))
            }
        }
        .padding(.horizontal, PickerBar.padding)
        .frame(width: bar.frame.width, height: bar.frame.height, alignment: .trailing)
        .background(Theme.pickerBar, in: RoundedRectangle(cornerRadius: Theme.pickerCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.pickerCorner, style: .continuous)
                .strokeBorder(Theme.pillRing, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
        .padding(Self.shadowMargin)
    }
}

/// One window in front of another, and a display, drawn on a 256-unit grid.
struct PickerGlyph: Shape {
    let part: PickerBar.Part

    static let size: CGFloat = 28
    static let line = StrokeStyle(lineWidth: 12 * size / 256, lineCap: .round, lineJoin: .round)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch part {
        case .windows:
            path.addRoundedRect(in: CGRect(x: 32, y: 80, width: 160, height: 128), cornerSize: CGSize(width: 8, height: 8))
            path.move(to: CGPoint(x: 32, y: 120))
            path.addLine(to: CGPoint(x: 192, y: 120))
            path.move(to: CGPoint(x: 64, y: 80))
            path.addArc(tangent1End: CGPoint(x: 64, y: 48), tangent2End: CGPoint(x: 224, y: 48), radius: 8)
            path.addArc(tangent1End: CGPoint(x: 224, y: 48), tangent2End: CGPoint(x: 224, y: 176), radius: 8)
            path.addArc(tangent1End: CGPoint(x: 224, y: 176), tangent2End: CGPoint(x: 192, y: 176), radius: 8)
            path.addLine(to: CGPoint(x: 192, y: 176))
        case .screen:
            path.addRoundedRect(in: CGRect(x: 32, y: 48, width: 192, height: 144), cornerSize: CGSize(width: 16, height: 16))
            path.move(to: CGPoint(x: 96, y: 224))
            path.addLine(to: CGPoint(x: 160, y: 224))
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 256, y: rect.height / 256))
    }
}
