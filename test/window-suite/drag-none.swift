import Foundation

// Trees whose bar held a recording that couldn't be dragged and wasn't followed.

extension Shelf {
    func makeDiskWait(_ wait: @escaping @Sendable () -> Void) { shelf.stamp = { wait(); return BarShelf.Stamp(of: $0) } }
}

@MainActor func dragCases(_ desk: Desk, _ sources: Shelf, _ movie: URL) { print("  SKIP  dragging the recording out: this tree can't") }
