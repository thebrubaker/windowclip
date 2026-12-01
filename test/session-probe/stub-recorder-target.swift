import AppKit

extension Recorder {
    static var maxSides: [Int?] = []
    func prepare(target: CaptureTarget, output: URL, background: URL?, maxSide: Int? = nil) throws {
        Recorder.targets.append(target.recorderArgument)
        Recorder.maxSides.append(maxSide)
        try prepare(windowID: 0, output: output, background: background)
    }
}
