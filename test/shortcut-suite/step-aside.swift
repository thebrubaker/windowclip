// While Screen Sharing is in front, ⌥⌘R and the quick-take keys are let go for the Mac on the
// other end, unless a take of this Mac's is live.
func stepAsideCases() {
    let sharing = HotkeyStepAside.screenSharing
    check("Screen Sharing is Apple's app, by bundle id", sharing == "com.apple.ScreenSharing", sharing)
    check("Screen Sharing in front, no take: the keys are let go",
          !HotkeyStepAside.holdsKeys(front: sharing, takeLive: false), "")
    check("Screen Sharing in front with a take of this Mac's live: the keys are kept until it stops",
          HotkeyStepAside.holdsKeys(front: sharing, takeLive: true), "")
    let others: [String?] = ["com.cmuxterm.app", "com.apple.finder", "com.apple.ScreenSharingAgent", "com.apple.screensharing", nil]
    let held = others.filter { HotkeyStepAside.holdsKeys(front: $0, takeLive: false) }
    check("any other app in front (near-miss ids, none read): the keys are kept", held.count == others.count,
          "\(others.count - held.count) let go")
    check("auto-paste sees Screen Sharing in front, and nothing else",
          HotkeyStepAside.isRemoteScreen(sharing) && !others.contains { HotkeyStepAside.isRemoteScreen($0) }, "")
}
