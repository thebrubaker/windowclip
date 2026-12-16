import Foundation

// The stand-in Recorder's prepare, for trees whose SessionController passes the mic list's choice.
nonisolated(unsafe) var probeMicChoices: [MicChoice] = []

extension Recorder {
    func prepare(target: CaptureTarget, output: URL, background: URL?, maxSide: Int? = nil, events: Bool = false,
                 encoding: TakeEncoding? = nil, audioSource: String? = nil, mic: MicChoice) throws {
        probeMicChoices.append(mic)
        try prepare(target: target, output: output, background: background, maxSide: maxSide, events: events,
                    encoding: encoding, audioSource: audioSource)
    }
}
