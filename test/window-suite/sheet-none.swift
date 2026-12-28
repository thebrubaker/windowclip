import AppKit

// Trees that drew choosing on the panel that took its clicks, and cut from the bar to the pill.

@MainActor func drawings() -> [CALayer] { panels().compactMap { $0.contentView?.subviews.first?.layer } }
@MainActor func drawing(over screen: Desktop.Screen) -> CALayer? { panel(over: screen)?.contentView?.subviews.first?.layer }
@MainActor func barView(over screen: Desktop.Screen) -> NSView? { panel(over: screen)?.contentView?.subviews.dropFirst().last }

@MainActor func exitCases() { print("  SKIP  the bar turning into the pill: this tree cuts") }
@MainActor func placeCases() {}
