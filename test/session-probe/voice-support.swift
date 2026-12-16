import Foundation

// What the remote-voice cases share with trees that have no remote voice, so the
// same quick take can be compared across trees.

/// Every recorder of these takes writes its environment to the returned folder,
/// and inherits a RECORDER_AUDIO_SOURCE from the app, as if it had been launched with one.
@MainActor func voiceEnvSetup(_ scratch: String) -> String {
    let dir = "\(scratch)/recorder-env"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    setenv("STANDIN_ENV_DIR", dir, 1)
    setenv("STANDIN_ARM_DELAY", "0.2", 1)
    setenv("RECORDER_AUDIO_SOURCE", "inherited:probe", 1)
    return dir
}

func voiceEnvTeardown() {
    unsetenv("STANDIN_ENV_DIR"); unsetenv("STANDIN_ARM_DELAY"); unsetenv("RECORDER_AUDIO_SOURCE")
}

/// One quick take, from the hotkey to saved: the environment its recorder was given.
@MainActor func quickTakeEnv(_ s: SessionController, dir: String) -> Data? {
    let fm = FileManager.default
    let before = Set((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
    s.quickToggle(); pump(0.8)
    s.quickToggle(); pump(1.2)
    let made = Set((try? fm.contentsOfDirectory(atPath: dir)) ?? []).subtracting(before)
    guard made.count == 1, let name = made.first else { return nil }
    return fm.contents(atPath: "\(dir)/\(name)")
}

func envEntries(_ data: Data?) -> [String] {
    (data ?? Data()).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
}

/// For `env-compare.sh`: the dump, where SESSION_PROBE_ENV_OUT says.
func exportEnv(_ data: Data?, as name: String) {
    guard let out = ProcessInfo.processInfo.environment["SESSION_PROBE_ENV_OUT"], let data else { return }
    try? data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}

/// The newest `take N: source=…` line of the log.
func lastTakeLine() -> String {
    Log.flush()
    let text = (try? String(contentsOf: Log.fileURL, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").last { $0.contains("[take]") && $0.contains(" source=") }.map(String.init) ?? "<none>"
}
