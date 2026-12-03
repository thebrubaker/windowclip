// The pill's mic model, for trees that have one (PillMic.swift).
extension PillController {
    private static var storedMic: PillMic?
    var mic: PillMic? {
        get { Self.storedMic }
        set { Self.storedMic = newValue }
    }
}
