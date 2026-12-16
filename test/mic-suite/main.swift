import Foundation

// MicPriority.swift, MicInputs.swift's file read and the recorder's MicPick, on
// stand-in devices. The device names are ones seen on a real Mac.

enum AppSupport {
    nonisolated(unsafe) static var directory = URL(fileURLWithPath: "/nonexistent")
}

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String) {
    print("\(ok ? "PASS" : "FAIL")  \(label)\(ok ? "" : " — \(detail())")")
    if !ok { failures += 1 }
}

let mv7 = InputDevice(uid: "AppleUSBAudioEngine:Shure Inc:Shure MV7:20240000:2,1", name: "Shure MV7",
                      model: "Shure MV7:14ED:1012", transport: "usb")
let lav = InputDevice(uid: "AppleUSBAudioEngine:Generic:USB MIC/INPUT Adapter:1,1", name: "USB MIC/INPUT Adapter",
                      model: "USB MIC/INPUT Adapter:0D8C:0014", transport: "usb")
let airpods = InputDevice(uid: "F4-33-B7-48-E8-79:input", name: "Joel’s AirPods Pro", model: "2027 4c", transport: "bluetooth")
let motiv = InputDevice(uid: "ShureVirtualAudioDevice_UID", name: "MOTIV Mix Virtual",
                        model: "ShureVirtualAudioDevice_ModelUID", transport: "virtual")

let joelsFile = Data("""
{"mics": [
  {"label": "MV7", "name": "Shure MV7", "model": "Shure MV7:14ED:1012", "transport": "usb"},
  {"label": "Lav", "name": "USB MIC/INPUT Adapter", "transport": "usb"}
]}
""".utf8)

func list(_ json: String) -> MicList? {
    if case let .success(list) = MicList.parse(Data(json.utf8)) { return list }
    return nil
}

// MARK: - parse

guard case let .success(joels) = MicList.parse(joelsFile) else { fatalError("Joel's file must parse") }
check("Joel's file parses to two entries, in order", joels.entries.map(\.shownLabel) == ["MV7", "Lav"], "\(joels.entries)")
check("an entry without a model leaves it nil", joels.entries[1].model == nil && joels.entries[1].transport == "usb", "\(joels.entries[1])")
check("blank strings count as absent, and a missing label shows the name",
      list(#"{"mics":[{"label":"  ","name":" Shure MV7 ","model":""}]}"#)?.entries == [.init(label: nil, name: "Shure MV7", model: nil, transport: nil)]
        && list(#"{"mics":[{"name":"Shure MV7"}]}"#)?.entries.first?.shownLabel == "Shure MV7",
      "\(String(describing: list(#"{"mics":[{"label":"  ","name":" Shure MV7 ","model":""}]}"#)))")
for (json, expected) in [("not json", MicList.ParseError.notJSON), (#"["Shure MV7"]"#, .notJSON),
                         (#"{"mic":[]}"#, .noList), (#"{"mics":"Shure MV7"}"#, .noList),
                         (#"{"mics":[{"name":"Shure MV7"},{"label":"Lav"}]}"#, .badEntry(2)),
                         (#"{"mics":[{"name":"Shure MV7"},"Lav"]}"#, .badEntry(2))] {
    let result = MicList.parse(Data(json.utf8))
    check("refuses \(json) as \(expected)", result == .failure(expected), "\(result)")
}

// MARK: - choose

check("both connected: the first listed wins, whatever order macOS lists them in",
      joels.choose(from: [airpods, lav, motiv, mv7]) == .device(uid: mv7.uid, name: "Shure MV7", label: "MV7"),
      "\(joels.choose(from: [airpods, lav, motiv, mv7]))")
check("MV7 gone: the lav",
      joels.choose(from: [airpods, lav, motiv]) == .device(uid: lav.uid, name: "USB MIC/INPUT Adapter", label: "Lav"),
      "\(joels.choose(from: [airpods, lav, motiv]))")
let nothing = joels.choose(from: [airpods, motiv])
check("neither connected: no mic, never the AirPods or the virtual device",
      nothing == .none(reason: "MV7 and Lav not connected", wanted: ["MV7", "Lav"]), "\(nothing)")
check("no inputs at all: no mic", joels.choose(from: []) == nothing, "\(joels.choose(from: []))")
let wrongModel = InputDevice(uid: "other", name: "Shure MV7", model: "Shure MV7+:14ED:1019", transport: "usb")
check("a listed model must match: another model with the same name is not the MV7",
      joels.choose(from: [wrongModel]) == nothing, "\(joels.choose(from: [wrongModel]))")
let bluetoothNamesake = InputDevice(uid: "bt", name: "USB MIC/INPUT Adapter", model: nil, transport: "bluetooth")
check("a listed transport must match: a Bluetooth input with the lav's name is not the lav",
      joels.choose(from: [bluetoothNamesake]) == nothing, "\(joels.choose(from: [bluetoothNamesake]))")
check("names match without regard to case", list(#"{"mics":[{"name":"shure mv7","transport":"USB"}]}"#)?.choose(from: [mv7])
        == .device(uid: mv7.uid, name: "Shure MV7", label: "shure mv7"), "case")
check("an empty list allows no mic", list(#"{"mics":[]}"#)?.choose(from: [mv7]) == .none(reason: "mics.json lists no mics", wanted: []),
      "\(String(describing: list(#"{"mics":[]}"#)?.choose(from: [mv7])))")
check("one entry, three entries: the reason joins with \"and\"",
      list(#"{"mics":[{"label":"MV7","name":"x"}]}"#)?.choose(from: []) == .none(reason: "MV7 not connected", wanted: ["MV7"])
        && list(#"{"mics":[{"label":"A","name":"x"},{"label":"B","name":"y"},{"label":"C","name":"z"}]}"#)?.choose(from: [])
        == .none(reason: "A, B and C not connected", wanted: ["A", "B", "C"]), "reasons")

var asked = 0
let noFile = MicList.choose(file: nil) { asked += 1; return [airpods] }
check("no file: the system default, as before, without listing devices", noFile == .systemDefault && asked == 0, "\(noFile), asked \(asked)")
let broken = MicList.choose(file: Data("{".utf8)) { asked += 1; return [mv7] }
check("a broken file: no mic, with the reason, even with the MV7 connected",
      broken == .none(reason: "mics.json isn't valid JSON", wanted: []) && asked == 0, "\(broken)")

check("log fields", MicChoice.systemDefault.logField == "" && joels.choose(from: [mv7]).logField == " mic=MV7 (Shure MV7)"
        && nothing.logField == " mic=none (MV7 and Lav not connected)", "\(joels.choose(from: [mv7]).logField)")
check("the refused pill's hint", MicList.connectHint(["MV7"]) == "Connect MV7" && MicList.connectHint(["MV7", "Lav"]) == "Connect MV7 or Lav"
        && MicList.connectHint(["MV7", "Lav", "X"]) == "Connect MV7, Lav or X" && MicList.connectHint([]) == nil,
      "\(String(describing: MicList.connectHint(["MV7", "Lav", "X"])))")

// MARK: - the app's file read

let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
check("the file lives in the support folder", MicList.fileURL.path == "/nonexistent/mics.json", MicList.fileURL.path)
check("no file at the path: the system default", MicList.forNextTake(at: scratch.appendingPathComponent("mics.json")) == .systemDefault,
      "\(MicList.forNextTake(at: scratch.appendingPathComponent("mics.json")))")
let folder = scratch.appendingPathComponent("folder.json", isDirectory: true)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
check("a path that can't be read: no mic, not the default", MicList.forNextTake(at: folder) == .none(reason: "mics.json can't be read", wanted: []),
      "\(MicList.forNextTake(at: folder))")
let absent = scratch.appendingPathComponent("absent.json")
try! Data(#"{"mics":[{"label":"Probe","name":"Mic That Is Not Here 7f3a","transport":"usb"}]}"#.utf8).write(to: absent)
check("a list naming no connected input: no mic (lists this Mac's inputs, opens none)",
      MicList.forNextTake(at: absent) == .none(reason: "Probe not connected", wanted: ["Probe"]), "\(MicList.forNextTake(at: absent))")
let real = MicInputs.current()
check("this Mac's inputs have a uid, a name and a transport", real.allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty && !$0.transport.isEmpty },
      "\(real)")

// MARK: - the recorder's pick

var defaultAsked = 0
func pick(_ uid: String?, have: [String]) -> MicPick<String> {
    MicPick.resolve(requested: uid, byID: { have.contains($0) ? $0 : nil }, systemDefault: { defaultAsked += 1; return "default" })
}
func describe(_ p: MicPick<String>) -> String {
    switch p {
    case let .device(d): return "device \(d)"
    case let .missing(reason): return "missing: \(reason)"
    }
}
defaultAsked = 0
let named = pick(mv7.uid, have: [mv7.uid, "default"])
check("RECORDER_MIC names a connected mic: the recorder opens it", describe(named) == "device \(mv7.uid)" && defaultAsked == 0, describe(named))
let gone = pick(mv7.uid, have: ["default"])
check("RECORDER_MIC names a mic that's gone: no mic, and the default is never asked for",
      describe(gone) == "missing: Mic disconnected as recording started (\(mv7.uid))" && defaultAsked == 0,
      "\(describe(gone)), default asked \(defaultAsked)")
check("no RECORDER_MIC, or an empty one: the system default, as before",
      describe(pick(nil, have: [])) == "device default" && describe(pick("", have: [])) == "device default", describe(pick(nil, have: [])))
let noDefault = MicPick<String>.resolve(requested: nil, byID: { _ in nil }, systemDefault: { nil })
check("no default input: the old reason", describe(noDefault) == "missing: no default audio capture device", describe(noDefault))

print(failures == 0 ? "mic suite: all pass" : "mic suite: \(failures) failing")
exit(failures == 0 ? 0 : 1)
