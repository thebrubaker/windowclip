import SwiftUI

// Trees whose bar held only the button for the whole screen.

let hasSeatEdge = false

@MainActor func squareBar(isPointedAt: Bool) -> PickerBarView { PickerBarView(isPointedAt: isPointedAt) }
@MainActor func barCases() { print("  SKIP  the bar: this tree's holds one button") }
