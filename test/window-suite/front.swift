import AppKit

// The picked window coming to the front, on a made-up order of windows. The shipping
// WindowRaiser decides; what it asks of macOS is answered here, so no real window moves.

@MainActor final class FrontDesk {
    let picked = Fake.window(21, "Browser", "Picked", 0, 0, 500, 400, pid: 7)
    let sibling = Fake.window(22, "Browser", "Sibling", 0, 0, 600, 500, pid: 7)
    let sheet = Fake.window(23, "Browser", "Sheet", 50, 50, 200, 200, pid: 7)
    let other = Fake.window(24, "Editor", "Other", 0, 0, 700, 600, pid: 8)
    var order: [CapturableWindow] = []
    var front: pid_t = 8
    var asked: [String] = []
    /// Why the exact window can't be raised, and whether anything moves when it can.
    var refusal: String?
    var raises = true
    var activates = true

    /// What it said of the last run.
    var came: Bool?

    func run(_ order: [CapturableWindow], front: pid_t) -> (asked: [String], notes: [String]) {
        self.order = order
        self.front = front
        asked = []
        notes = []
        var raiser = WindowRaiser()
        raiser.patience = 0.05
        raiser.windows = { self.order }
        raiser.frontApp = { self.front }
        raiser.raise = { window in
            self.asked.append("raise \(window.id)")
            if self.refusal == nil, self.raises { self.lift { $0.id == window.id }; self.front = window.pid }
            return self.refusal
        }
        raiser.activate = { pid, options in
            self.asked.append(options.contains(.activateAllWindows) ? "activate all" : "activate")
            guard self.activates else { return }
            let leader = self.order.first { $0.pid == pid }
            self.lift { options.contains(.activateAllWindows) ? $0.pid == pid : $0.id == leader?.id }
            self.front = pid
        }
        var done = false
        // Trees before it was asked said nothing.
        Task { let said: Any = await raiser.bringForward(picked); came = said as? Bool; done = true }
        let end = Date().addingTimeInterval(3)
        while !done, Date() < end { pump(0.01) }
        return (asked, done ? notes : ["never finished"])
    }

    private func lift(_ chosen: (CapturableWindow) -> Bool) { order = order.filter(chosen) + order.filter { !chosen($0) } }
}

@MainActor func frontCases() {
    let desk = FrontDesk()
    let (picked, sibling, sheet, other) = (desk.picked, desk.sibling, desk.sheet, desk.other)
    func expect(_ name: String, _ got: (asked: [String], notes: [String]), _ asked: [String], first: CapturableWindow, note: String?) {
        let said = note.map { got.notes.count == 1 && got.notes[0].contains($0) } ?? got.notes.isEmpty
        let isTold = desk.came == nil || desk.came == (note == nil || note == "in front after")
        check(name, got.asked == asked && desk.order.first == first && said && isTold, "came=\(desk.came.map(String.init) ?? "-") asked=\(got.asked) first=\(desk.order.first?.title ?? "-") log=\(got.notes)")
    }

    expect("a covered window comes to the front", desk.run([other, sibling, picked], front: 8), ["raise 21"], first: picked, note: "in front after")
    expect("so does one behind its own app's window", desk.run([sibling, picked, other], front: 7), ["raise 21"], first: picked, note: "in front after")
    expect("one on top whose app isn't in front is asked for too", desk.run([picked, other], front: 8), ["raise 21"], first: picked, note: "in front after")
    expect("one already in front is left alone", desk.run([picked, other], front: 7), [], first: picked, note: nil)

    desk.raises = false
    expect("its own sheet over it is no failure", desk.run([sheet, picked, other], front: 7), ["raise 21"], first: sheet, note: "in front after")
    expect("another app's window over it is", desk.run([other, picked, sibling], front: 7), ["raise 21", "activate"], first: picked, note: "in front after")
    expect("if nothing moved, its app comes forward", desk.run([other, sibling, picked], front: 8), ["raise 21", "activate all"], first: sibling, note: "it didn't come forward")
    desk.raises = true

    desk.refusal = "no permission"
    expect("without permission, its app's first window comes forward alone", desk.run([other, picked, sibling], front: 8), ["raise 21", "activate"], first: picked, note: "in front after")
    check("and the app's other windows stay put", desk.order == [picked, other, sibling], "\(desk.order.map(\.title))")
    expect("another one brings the whole app over what covers it", desk.run([other, sibling, picked], front: 8), ["raise 21", "activate all"], first: sibling, note: "no permission; its app came forward")
    check("so only its own app can still be over it", desk.order == [sibling, picked, other], "\(desk.order.map(\.title))")
    desk.activates = false
    expect("if nothing works it says so once and gives up", desk.run([other, sibling, picked], front: 8), ["raise 21", "activate all"], first: other, note: "no permission; nor its app")
}
