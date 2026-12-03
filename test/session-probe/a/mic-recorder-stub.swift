// Probe A's stub recorder never prints mic lines; it only has to accept the hook.
extension Recorder {
    private static var storedOnMic: (MicEvent) -> Void = { _ in }
    var onMic: (MicEvent) -> Void {
        get { Self.storedOnMic }
        set { Self.storedOnMic = newValue }
    }
}
