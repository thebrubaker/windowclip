import AppKit

extension Recorder {
    static var maxSides: [Int?] = []
    static var eventsAsked: [Bool] = []
    static var encodings: [TakeEncoding?] = []
    func prepare(target: CaptureTarget, output: URL, background: URL?, maxSide: Int? = nil, events: Bool = false,
                 encoding: TakeEncoding? = nil, audioSource: String? = nil) throws {
        Recorder.targets.append(target.recorderArgument)
        Recorder.maxSides.append(maxSide)
        Recorder.eventsAsked.append(events)
        Recorder.encodings.append(encoding)
        try prepare(windowID: 0, output: output, background: background)
    }
}
