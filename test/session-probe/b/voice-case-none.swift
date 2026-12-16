import Foundation

// Trees before remote voice: today's quick take only, for env-compare.sh.
@MainActor func voiceCasesB(_ s: SessionController, scratch: String) {
    let dir = voiceEnvSetup(scratch)
    defer { voiceEnvTeardown() }
    _ = quickSetup(s, scratch: scratch, command: { nil })
    let plain = quickTakeEnv(s, dir: dir)
    check("today's quick take: its recorder's environment was written", plain != nil, "\(envEntries(plain).count) entries")
    exportEnv(plain, as: "quick-plain.env")
    pump(4.0)
}
