// Screen Sharing in front when a quick take's text is ready: ⌘V there would land on the
// other Mac, so the text is copied and left on the clipboard.
@MainActor func pasteRemoteCase(_ s: SessionController, take: () -> [String]) {
    let front = s.effects.frontmostBundleId
    s.effects.frontmostBundleId = { HotkeyStepAside.screenSharing }
    let did = take()
    check("Screen Sharing in front: copied, not pasted, and the log says why", did == ["copy"]
            && logLines().last { $0.contains("not pasted") }?.contains("Screen Sharing is the app in front") == true, "\(did)")
    s.effects.frontmostBundleId = { "com.probe.front" }
    let other = take()
    check("another app in front again: pasted", other == ["copy", "paste"], "\(other)")
    s.effects.frontmostBundleId = front
}
