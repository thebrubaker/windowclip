import AppKit

extension Recorder {
    static var maxSides: [Int?] = []
    static var eventsAsked: [Bool] = []
    func prepare(target: CaptureTarget, output: URL, background: URL?, maxSide: Int? = nil, events: Bool = false) throws {
        Recorder.targets.append(target.recorderArgument)
        Recorder.maxSides.append(maxSide)
        Recorder.eventsAsked.append(events)
        try prepare(windowID: 0, output: output, background: background)
    }
}
