// The bar's look. PickerBar says where it is, and the panel under it takes the clicks.

import SwiftUI

struct PickerBarView: View, Equatable {
    var isPointedAt = false

    /// Room for the shadow to draw in.
    static let shadowMargin: CGFloat = 60

    var body: some View {
        DisplayGlyph()
            .stroke(isPointedAt ? Color.white : Color.white.opacity(0.77), style: DisplayGlyph.line)
            .frame(width: DisplayGlyph.size, height: DisplayGlyph.size)
            .frame(width: PickerBar.buttonSize, height: PickerBar.buttonSize)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isPointedAt ? Theme.pickerSelectedFill : .clear))
            .frame(width: PickerBar.size.width, height: PickerBar.size.height)
            .background(Theme.pickerBar, in: RoundedRectangle(cornerRadius: Theme.pickerCorner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.pickerCorner, style: .continuous)
                    .strokeBorder(Theme.pillRing, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
            .padding(Self.shadowMargin)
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
