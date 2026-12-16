import Foundation

// The receiving side of remote voice: VoiceReceiver on 127.0.0.1, a real
// VoiceSender linked over TCP with silence for a mic, a stand-in recorder on
// the take's unix socket, and the optional extra check (ScreenSharingCheck) set by the suite.
//   receiver <scratch socket dir>

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("  \(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    if !ok { failures += 1 }
}
func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if done() { return true }; usleep(5_000) }
    return done()
}

final class Notes {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: [String] { lock.withLock { lines } }
    func has(_ prefix: String) -> Bool { all.contains { $0.hasPrefix(prefix) } }
}

final class FakeGuard: ScreenSharingCheck {
    var live = false
    var asked: [String] = []
    func isLive(from address: String) -> Bool { asked.append(address); return live }
}

/// Silence in 10 ms packets stamped on this Mac's clock; counts its opens.
final class SilentCapture: VoiceCapture {
    private let lock = NSLock()
    private var running = 0
    private(set) var opens = 0
    var isRunning: Bool { lock.withLock { running != 0 } }
    func start(_ deliver: @escaping (Int64, [Int16]) -> Void, lost: @escaping (String) -> Void) {
        let mine = lock.withLock { opens += 1; running = opens; return opens }
        Thread { [self] in
            var t = hostNanos()
            while lock.withLock({ running == mine }) {
                t += 10_000_000
                while hostNanos() < t { usleep(1_000) }
                deliver(t - 10_000_000, [Int16](repeating: 0, count: 480))
            }
        }.start()
    }
    func stop() { lock.withLock { running = 0 } }
}

/// What the recorder would do: connect once, read frames until told to hang up.
final class StandInRecorder {
    private let fd: Int32
    private let lock = NSLock()
    private var frames: [(type: UInt8, payload: [UInt8])] = []
    init?(_ path: String) {
        fd = unixConnect(path)
        guard fd >= 0 else { return nil }
        Thread { [self] in
            var buffer: [UInt8] = []
            var chunk = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if n <= 0 { break }
                buffer += chunk[0..<n]
                while buffer.count >= 5 {
                    let length = Int(buffer[1]) | Int(buffer[2]) << 8 | Int(buffer[3]) << 16 | Int(buffer[4]) << 24
                    guard buffer.count >= 5 + length else { break }
                    let frame = (buffer[0], Array(buffer[5..<(5 + length)]))
                    lock.withLock { frames.append(frame) }
                    buffer.removeFirst(5 + length)
                }
            }
        }.start()
    }
    func count(_ type: Character) -> Int { lock.withLock { frames.filter { $0.type == type.asciiValue! }.count } }
    func first(_ type: Character) -> [UInt8]? { lock.withLock { frames.first { $0.type == type.asciiValue! }?.payload } }
    func hangUp() { shutdown(fd, SHUT_RDWR); close(fd) }
}

extension VoiceReceiver.Decision {
    var streamSource: String? {
        if case let .stream(source, _) = self { return source }
        return nil
    }
}

func socketFiles() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".sock") }
}

// MARK: - Where it may listen

print("binding: loopback or the tailnet only")
for (address, ok) in [("127.0.0.1", true), ("100.100.0.10", true), ("100.64.0.1", true), ("100.127.255.254", true),
                      ("100.63.255.255", false), ("100.128.0.1", false), ("0.0.0.0", false), ("192.168.1.94", false),
                      ("::1", false), ("localhost", false)] {
    check("\(address) is \(ok ? "" : "not ")bindable", VoiceReceiver.bindable(address) == ok)
}
do {
    // 192.0.2.1 is on no interface here, so a mutant without the rule fails to bind rather than listening.
    let lan = VoiceReceiver(config: .init(listen: "192.0.2.1", port: 0, allow: ["127.0.0.1"]),
                            socketDirectory: dir, screenSharing: FakeGuard()) { _ in }
    var threw = ""
    do { try lan.start() } catch { threw = error.localizedDescription }
    check("a receiver asked to listen off loopback and the tailnet refuses, by the rule", threw.contains("loopback or a tailnet address only"), threw)
}

// MARK: - The link and the takes

print("the receiver on 127.0.0.1, a sender over TCP")
let notes = Notes()
let fakeGuard = FakeGuard()
let receiver = VoiceReceiver(config: .init(listen: "127.0.0.1", port: 0, allow: ["127.0.0.1"]),
                             socketDirectory: dir, screenSharing: fakeGuard) { notes.add($0) }
try! receiver.start()
check("it listens on a port of its own", receiver.boundPort != 0, "port \(receiver.boundPort)")
check("with no sender, a quick take uses this Mac's mic", receiver.beginQuickTake(1) == .local(reason: "no sender linked"))
check("and makes no take socket", socketFiles().isEmpty, "\(socketFiles())")
receiver.endQuickTake(1)

let capture = SilentCapture()
let link = tcpConnect("127.0.0.1", receiver.boundPort)
check("a sender connects", link >= 0)
VoiceSender(fd: link, name: "Probe Mic (fake m3)", epoch: { 0xE1 }, capture: capture).start()
check("the receiver says linked once the link is up", wait(1) { receiver.linked })
check("and logs where from", wait(1) { notes.has("voice: sender linked from 127.0.0.1") }, "\(notes.all)")
usleep(300_000)

fakeGuard.live = false
let unguarded = receiver.beginQuickTake(2)
check("linked, but the extra check says no: this Mac's mic, and the reason says so",
      unguarded == .local(reason: "sender linked, no Screen Sharing from 127.0.0.1"), "\(unguarded)")
check("the check was asked about the sender's address", fakeGuard.asked.last == "127.0.0.1", "\(fakeGuard.asked)")
check("no take socket, and the m3's mic stays shut", socketFiles().isEmpty && capture.opens == 0, "\(socketFiles()) opens=\(capture.opens)")
receiver.endQuickTake(2)

fakeGuard.live = true
let streamed = receiver.beginQuickTake(3)
let path = dir.appendingPathComponent("voice-\(getpid())-3.sock").path
check("linked and the check says yes: the take gets the stream", streamed == .stream(source: "stream:\(path)", from: "127.0.0.1"), "\(streamed)")
var info = stat()
check("its socket is there before the recorder spawns", stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK)
let recorder = StandInRecorder(path)
check("the recorder connects", recorder != nil)
check("the recorder hears the sender's name", wait(1) { recorder?.first("H").map { String(decoding: $0, as: UTF8.self) } == "Probe Mic (fake m3)" })
check("the m3's mic opens for the take", wait(1) { capture.isRunning })
check("audio reaches the recorder, stamped on this Mac's clock", wait(1.5) { (recorder?.count("A") ?? 0) > 20 })
if let a = recorder?.first("A") {
    let pts = a[0..<8].enumerated().reduce(Int64(0)) { $0 | Int64($1.element) << (8 * $1.offset) }
    let age = Double(hostNanos() - pts) / 1e9
    check("its pts are this Mac's recent past", age > 0 && age < 3, String(format: "%.3f s ago", age))
}
check("the socket file is gone once the recorder is in", !FileManager.default.fileExists(atPath: path))
usleep(1_400_000)
recorder?.hangUp()
receiver.endQuickTake(3)
check("when the recorder hangs up, the m3's mic closes", wait(1) { !capture.isRunning })
check("and the take's rate line reaches the log with its take", wait(1) { notes.has("take 3: voice rate:") },
      notes.all.first { $0.contains("voice rate") } ?? "\(notes.all)")

let abandoned = receiver.beginQuickTake(4)
check("another streamed take", abandoned.streamSource != nil, "\(abandoned)")
let opensBefore = capture.opens
receiver.endQuickTake(4)
check("a take whose recorder never connected leaves no socket behind", wait(1) { socketFiles().isEmpty }, "\(socketFiles())")
usleep(200_000)
check("and never opened the m3's mic", capture.opens == opensBefore && !capture.isRunning, "opens \(opensBefore) → \(capture.opens)")

let lostTake = receiver.beginQuickTake(5)
let lostPath = String(lostTake.streamSource?.dropFirst("stream:".count) ?? "")
let second = StandInRecorder(lostPath)
check("a take with a recorder", second != nil && wait(1) { capture.isRunning })
shutdown(link, SHUT_RDWR)
check("the sender drops mid-take: the recorder gets a lost frame", wait(1) { (second?.count("L") ?? 0) == 1 })
check("the loss is logged under the take", wait(1) { notes.has("take 5: voice: sender lost") }, "\(notes.all)")
check("and the receiver no longer says linked", wait(1) { !receiver.linked })
second?.hangUp()
receiver.endQuickTake(5)
let afterLoss = receiver.beginQuickTake(6)
check("the next quick take uses this Mac's mic", afterLoss == .local(reason: "no sender linked"), "\(afterLoss)")
receiver.endQuickTake(6)

let relink = tcpConnect("127.0.0.1", receiver.boundPort)
VoiceSender(fd: relink, name: "Probe Mic (fake m3)", epoch: { 0xE1 }, capture: capture).start()
check("a sender that comes back links again", wait(1) { receiver.linked })

receiver.stop()
usleep(200_000)
let after = tcpConnect("127.0.0.1", receiver.boundPort)
check("a stopped receiver no longer listens", after < 0)
if after >= 0 { close(after) }
check("a stopped receiver drops the sender", wait(1) { !receiver.linked })

print("the app's receiver: no extra check, so a linked sender is the rule")
let plainNotes = Notes()
let plain = VoiceReceiver(config: .init(listen: "127.0.0.1", port: 0, allow: ["127.0.0.1"]), socketDirectory: dir) { plainNotes.add($0) }
try! plain.start()
check("with no sender, this Mac's mic", plain.beginQuickTake(1) == .local(reason: "no sender linked"))
plain.endQuickTake(1)
let plainLink = tcpConnect("127.0.0.1", plain.boundPort)
VoiceSender(fd: plainLink, name: "Probe Mic (fake m3)", epoch: { 0xE2 }, capture: SilentCapture()).start()
check("a sender links", wait(1) { plain.linked })
let plainTake = plain.beginQuickTake(2)
check("a linked sender: the take gets the stream", plainTake.streamSource != nil, "\(plainTake)")
plain.endQuickTake(2)
check("and its unused socket goes", wait(1) { socketFiles().isEmpty }, "\(socketFiles())")
plain.stop()

print("a sender from an address not on the list")
let refusing = Notes()
let picky = VoiceReceiver(config: .init(listen: "127.0.0.1", port: 0, allow: ["127.0.0.2"]),
                          socketDirectory: dir, screenSharing: FakeGuard()) { refusing.add($0) }
try! picky.start()
let stranger = tcpConnect("127.0.0.1", picky.boundPort)
VoiceSender(fd: stranger, name: "Stranger", epoch: { 1 }, capture: SilentCapture()).start()
check("is refused, and the refusal is logged", wait(1) { refusing.has("voice: refused a link from 127.0.0.1") }, "\(refusing.all)")
check("and is never linked", !picky.linked)
picky.stop()

print("receiver suite: \(failures) failing")
exit(failures == 0 ? 0 : 1)
