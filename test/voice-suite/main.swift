import Foundation

// Remote voice without sockets or a recorder: the wire parser, the clock
// estimator and the relay's rules, compiled with the tree's app/Sources/Voice*.swift.
// Seeded randomness, so a mutant run sees the same links as a clean one.

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("  \(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}

struct Seeded {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 11
    }
    mutating func unit() -> Double { Double(next() % 1_000_000) / 1_000_000 }
    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next()) }
}

let ms: Int64 = 1_000_000
let s: Int64 = 1_000_000_000
func f(_ v: Double) -> String { String(format: "%.3f", v) }

// MARK: Wire

let every: [VoiceMessage] = [
    .hello(version: VoiceWire.version, epoch: 0xDEAD_BEEF_0000_0001, name: "MacBook Air Microphone ✓"),
    .open(take: 42), .close(take: 42),
    .ping(seq: 7, t1: -5), .pong(seq: 7, t1: 1, t2: Int64.max, t3: Int64.min, epoch: 3),
    .audio(epoch: 3, pts: 123_456_789_012_345, rate: 48_000, samples: [0, 1, -1, .max, .min, 12345]),
    .audio(epoch: 3, pts: 0, rate: 48_000, samples: []),
    .lost(reason: "the mic went away"),
]
let stream = every.flatMap(\.frame)

func wire() {
    print("wire: framing between the sender and the relay")
    var p = VoiceWireParser()
    check("every message survives encode and parse, joined in one read", p.feed(stream) == every && p.failure == nil,
          "\(every.count) messages, \(stream.count) bytes")

    p = VoiceWireParser()
    var got: [VoiceMessage] = []
    for b in stream { got += p.feed([b]) }
    check("one byte per read gives the same messages", got == every && p.failure == nil, "\(got.count) of \(every.count)")

    var rng = Seeded(state: 1)
    var allSame = true
    for _ in 0..<200 {
        p = VoiceWireParser()
        got = []
        var at = 0
        while at < stream.count {
            let n = min(stream.count - at, Int(rng.next() % 40) + 1)
            got += p.feed(stream[at..<(at + n)])
            at += n
        }
        if got != every || p.failure != nil { allSame = false }
    }
    check("200 random splittings give the same messages", allSame, "")

    p = VoiceWireParser()
    let notHello = wireFrame("p", [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
    let first = p.feed(notHello + every[0].frame)
    check("a first frame that is not a hello ends the link", first.isEmpty && p.failure != nil, p.failure ?? "no failure")

    p = VoiceWireParser()
    let huge: [UInt8] = [UInt8(ascii: "h"), 0, 0, 0, 0x40]
    let none = p.feed(huge)
    check("a frame claiming 1 GiB ends the link at once, not after waiting for it", none.isEmpty && p.failure != nil,
          p.failure ?? "no failure")
    check("nothing more is read after a failure", p.feed(stream).isEmpty, "")

    p = VoiceWireParser()
    var badMagic = every[0].frame
    badMagic[5] = UInt8(ascii: "X")
    _ = p.feed(badMagic)
    check("a hello without the magic ends the link", p.failure != nil, p.failure ?? "no failure")

    p = VoiceWireParser()
    _ = p.feed(VoiceMessage.hello(version: 2, epoch: 1, name: "future").frame)
    check("another version ends the link and says which", p.failure?.contains("version 2") == true, p.failure ?? "no failure")

    p = VoiceWireParser()
    let unknown = every[0].frame + wireFrame("z", [9, 9, 9]) + VoiceMessage.open(take: 1).frame
    got = p.feed(unknown)
    check("an unknown type after the hello is skipped", got == [every[0], .open(take: 1)] && p.skipped == 1 && p.failure == nil,
          "\(got.count) messages, \(p.skipped) skipped")

    p = VoiceWireParser()
    _ = p.feed(every[0].frame + wireFrame("p", [1, 2, 3]))
    check("a ping too short for its fields ends the link", p.failure != nil, p.failure ?? "no failure")

    p = VoiceWireParser()
    _ = p.feed(every[0].frame + wireFrame("a", Array(repeating: 0, count: 21)))
    check("audio with half a sample ends the link", p.failure != nil, p.failure ?? "no failure")

    var corrupted = 0
    for _ in 0..<3000 {
        var bytes = stream
        for _ in 0..<(rng.next() % 6 + 1) { bytes[Int(rng.next() % UInt64(bytes.count))] = rng.byte() }
        p = VoiceWireParser()
        var at = 0
        while at < bytes.count {
            let n = min(bytes.count - at, Int(rng.next() % 64) + 1)
            _ = p.feed(bytes[at..<(at + n)])
            at += n
        }
        corrupted += p.failure == nil ? 0 : 1
    }
    check("3000 corrupted streams parse without a trap", true, "\(corrupted) ended the link")

    var rp = VoiceWireParser(expectsHello: false)
    check("the sender reads the relay's frames, which start with no hello",
          rp.feed(VoiceMessage.ping(seq: 1, t1: 2).frame) == [.ping(seq: 1, t1: 2)] && rp.failure == nil, rp.failure ?? "")
}

// MARK: Clock

/// A sender clock `offset` ahead of the relay's and running `ppm` fast.
struct SenderClock {
    let origin: Int64, offset: Int64, ppm: Double
    func at(_ relay: Int64) -> Int64 { relay + offset + Int64((Double(relay - origin) * ppm * 1e-6).rounded()) }
}

struct Link {
    var forward: (Double, Double)
    var back: (Double, Double)
    /// Chance that a pong queues behind audio on the way back, and for how long (ms).
    var spikeChance = 0.0
    var spike: (Double, Double) = (5, 40)
}

/// Pings every `every` from `origin` for `seconds`; the worst and the mean error
/// of the relay-clock time of a sender time, once synced, in ms.
func simulate(sender: SenderClock, link: Link, seconds: Double, every: Int64 = 500 * ms, seed: UInt64)
    -> (worst: Double, mean: Double, syncedAfter: Int, worstAt: Int, estimator: ClockEstimator) {
    var rng = Seeded(state: seed)
    var est = ClockEstimator()
    var t1 = sender.origin
    var worst = 0.0, sum = 0.0, n = 0, syncedAfter = -1, count = 0, worstAt = 0
    let end = sender.origin + Int64(seconds * 1e9)
    while t1 < end {
        let a = Int64(rng.range(link.forward.0, link.forward.1) * 1e6)
        var b = Int64(rng.range(link.back.0, link.back.1) * 1e6)
        if rng.unit() < link.spikeChance { b += Int64(rng.range(link.spike.0, link.spike.1) * 1e6) }
        let t2 = sender.at(t1 + a)
        let t3 = t2 + 50_000
        let t4 = t1 + a + 50_000 + b
        est.add(ClockSample(t1: t1, t2: t2, t3: t3, t4: t4))
        count += 1
        if est.isSynced {
            if syncedAfter < 0 { syncedAfter = count }
            for probe in [t4, t4 + every / 2] {
                guard let back = est.toRelay(sender.at(probe)) else { continue }
                let e = abs(Double(back - probe)) / 1e6
                if e > worst { worstAt = count }
                worst = max(worst, e); sum += e; n += 1
            }
        }
        t1 += count < 5 ? 20 * ms : every
    }
    return (worst, n > 0 ? sum / Double(n) : .nan, syncedAfter, worstAt, est)
}

func clockSync() {
    print("clock: the sender's host clock on the relay's")
    let origin: Int64 = 9_000 * s
    let still = simulate(sender: SenderClock(origin: origin, offset: 12_345 * s, ppm: 0),
                         link: Link(forward: (3, 3), back: (3, 3)), seconds: 30, seed: 2)
    check("an even 6 ms round trip: the offset to well under 0.1 ms", still.worst < 0.1,
          "worst \(f(still.worst)) ms, synced after \(still.syncedAfter) pings")

    let lan = Link(forward: (1.0, 2.0), back: (2.5, 4.5), spikeChance: 0.4)
    let runs = (3...10).map { seed in
        simulate(sender: SenderClock(origin: origin, offset: 12_345 * s + 678_901_234, ppm: 200), link: lan, seconds: 600, seed: UInt64(seed))
    }
    let drifting = runs.max { $0.worst < $1.worst }!
    let rate = drifting.estimator.model.map { $0.rate * 1e6 } ?? .nan
    check("a LAN-like link (5-6 ms round trip, 40% of pongs 5-40 ms late behind audio), 200 ppm, 10 minutes, 8 seeds: within 3 ms",
          drifting.worst < 3, "worst \(f(drifting.worst)) ms at ping \(drifting.worstAt), mean \(f(drifting.mean)) ms, rate read as \(f(rate)) ppm")
    check("synced after 3 pings", drifting.syncedAfter == ClockEstimator.samplesToSync, "\(drifting.syncedAfter)")

    let typical = simulate(sender: SenderClock(origin: origin, offset: -4_321 * s, ppm: -30),
                           link: lan, seconds: 180, seed: 4)
    check("30 ppm slow, sender behind the relay, 3 minutes: within 3 ms", typical.worst < 3,
          "worst \(f(typical.worst)) ms at ping \(typical.worstAt), mean \(f(typical.mean)) ms")

    var est = drifting.estimator
    est.reset()
    check("a reset estimator is not synced and maps nothing", !est.isSynced && est.toRelay(origin) == nil, "")
}

// MARK: Relay

/// The recorder frames among a relay's outputs: (type, pts or nil, text).
func recorderFrames(_ outputs: [VoiceRelayCore.Output]) -> [(type: Character, pts: Int64?, text: String)] {
    outputs.compactMap { output in
        guard case let .toRecorder(bytes) = output else { return nil }
        let type = Character(UnicodeScalar(bytes[0]))
        let payload = Array(bytes[5...])
        if type == "A" {
            let pts = payload[0..<8].reversed().reduce(Int64(0)) { $0 << 8 | Int64($1) }
            return (type, pts, "")
        }
        return (type, nil, String(decoding: payload, as: UTF8.self))
    }
}
func toSender(_ outputs: [VoiceRelayCore.Output]) -> [VoiceMessage] {
    outputs.compactMap { if case let .toSender(m) = $0 { return m } else { return nil } }
}

/// Answers every ping the relay sends with a pong over a 2 ms even round trip.
func pongs(_ core: VoiceRelayCore, from now: inout Int64, until: (VoiceRelayCore) -> Bool, sender: SenderClock, epoch: UInt64,
           limit: Int = 20) -> [VoiceRelayCore.Output] {
    var out: [VoiceRelayCore.Output] = []
    for _ in 0..<limit {
        for m in toSender(core.tick(now: now)) {
            guard case let .ping(seq, t1) = m else { continue }
            let t2 = sender.at(t1 + ms)
            now = t1 + 2 * ms
            out += core.receive(.pong(seq: seq, t1: t1, t2: t2, t3: t2, epoch: epoch), now: now)
        }
        if until(core) { break }
        now += 5 * ms
    }
    return out
}

func relay() {
    print("relay: restamping the sender's audio for the recorder")
    let origin: Int64 = 50_000 * s
    var now = origin
    let awake = SenderClock(origin: origin, offset: 12_345 * s, ppm: 0)
    let core = VoiceRelayCore()

    check("with no sender, the recorder connecting sends nothing", core.recorderConnected(take: 7).isEmpty, "")
    core.senderConnected(now: now)
    let greeted = core.receive(.hello(version: 1, epoch: 1, name: "MacBook Air Microphone"), now: now)
    check("the sender's hello reaches the recorder as H, and the sender is told to open the take",
          recorderFrames(greeted).map(\.type) == ["H"] && recorderFrames(greeted).first?.text == "MacBook Air Microphone"
              && toSender(greeted) == [.open(take: 7)], "\(greeted)")

    let early = core.receive(.audio(epoch: 1, pts: awake.at(now), rate: 48_000, samples: [1, 2, 3]), now: now)
    check("audio before the clock is synced is held, not sent", recorderFrames(early).isEmpty, "\(early.count) outputs")

    var pingTimes: [Int64] = []
    var t = now
    let probe = VoiceRelayCore()
    probe.senderConnected(now: t)
    _ = probe.receive(.hello(version: 1, epoch: 9, name: "x"), now: t)
    for _ in 0..<400 {
        if !toSender(probe.tick(now: t)).isEmpty { pingTimes.append(t) }
        t += ms
    }
    check("unsynced, it pings every 20 ms", pingTimes.count >= 19 && zip(pingTimes, pingTimes.dropFirst()).allSatisfy { $1 - $0 == 20 * ms },
          "\(pingTimes.count) pings in 400 ms")

    let released = pongs(core, from: &now, until: { $0.clock.isSynced }, sender: awake, epoch: 1)
    let firstOut = recorderFrames(released)
    check("held audio goes out once synced, at its own time",
          firstOut.count == 1 && firstOut[0].pts.map { abs($0 - origin) <= ms / 10 } == true,
          "\(firstOut.count) frames, pts \(firstOut.first?.pts.map { f(Double($0 - origin) / 1e6) } ?? "none") ms from where it was spoken")

    pingTimes = []
    t = now
    for _ in 0..<2000 {
        if !toSender(core.tick(now: t)).isEmpty { pingTimes.append(t) }
        t += ms
    }
    check("synced, it pings every 0.5 s", pingTimes.count == 4 || pingTimes.count == 5, "\(pingTimes.count) pings in 2 s")
    now = t

    let spokenAt = now
    let live = recorderFrames(core.receive(.audio(epoch: 1, pts: awake.at(spokenAt), rate: 48_000, samples: [5]), now: now + 30 * ms))
    check("synced audio is sent at once, at its own time", live.count == 1 && live[0].pts.map { abs($0 - spokenAt) <= ms / 10 } == true,
          "\(live.first?.pts.map { f(Double($0 - spokenAt) / 1e6) } ?? "none") ms off")

    // The m3 sleeps for 0.4 s: its host clock stops, so it comes back 0.4 s behind, under a new epoch.
    now += 400 * ms
    let woke = SenderClock(origin: origin, offset: 12_345 * s - 400 * ms, ppm: 0)
    let wokeAt = now
    let afterSleep = core.receive(.audio(epoch: 2, pts: woke.at(wokeAt), rate: 48_000, samples: [7, 7]), now: now)
    check("audio of a new epoch waits for a fresh sync", recorderFrames(afterSleep).isEmpty,
          "\(recorderFrames(afterSleep).count) frames sent before re-syncing")
    let resynced = recorderFrames(pongs(core, from: &now, until: { $0.clock.isSynced }, sender: woke, epoch: 2))
    check("after the re-sync it lands where it was spoken, not 400 ms off",
          resynced.count == 1 && resynced[0].pts.map { abs($0 - wokeAt) <= ms / 10 } == true,
          "\(resynced.count) frames, \(resynced.first?.pts.map { f(Double($0 - wokeAt) / 1e6) } ?? "none") ms off")

    let stale = core.receive(.audio(epoch: 1, pts: awake.at(now), rate: 48_000, samples: [1]), now: now)
    check("audio of an epoch already left is dropped", stale.isEmpty && core.droppedStale == 1, "\(core.droppedStale) dropped")

    let lostLink = core.senderGone(reason: "the link closed")
    let lostFrames = recorderFrames(lostLink)
    check("a lost sender is an L to the recorder, and nothing closes it",
          lostFrames.count == 1 && lostFrames[0].type == "L" && lostFrames[0].text.hasPrefix("Lost connection to "), "\(lostLink)")
    check("with the sender gone, nothing is pinged", core.tick(now: now + s).isEmpty, "")

    core.senderConnected(now: now)
    let back = core.receive(.hello(version: 1, epoch: 2, name: "MacBook Air Microphone"), now: now)
    check("a sender back within the take is told to open it again, with no second H",
          toSender(back) == [.open(take: 7)] && recorderFrames(back).isEmpty, "\(back)")
    let backAt = now + 10 * ms
    let resumed = recorderFrames(core.receive(.audio(epoch: 2, pts: woke.at(backAt), rate: 48_000, samples: [3]), now: backAt + 30 * ms))
    check("a link back under the same epoch is the same clock: its audio lands at once, in place",
          resumed.count == 1 && resumed[0].pts.map { abs($0 - backAt) <= ms / 10 } == true,
          "\(resumed.count) frames, \(resumed.first?.pts.map { f(Double($0 - backAt) / 1e6) } ?? "none") ms off")

    var overflow = 0
    let late = VoiceRelayCore()
    _ = late.recorderConnected(take: 1)
    late.senderConnected(now: now)
    _ = late.receive(.hello(version: 1, epoch: 5, name: "x"), now: now)
    for i in 0..<150 {
        overflow += late.receive(.audio(epoch: 5, pts: Int64(i) * 10 * ms, rate: 48_000, samples: Array(repeating: 1, count: 480)), now: now).count
    }
    check("held audio is capped at 1 s; the oldest goes first", overflow == 0 && late.droppedHeld == 50 * 480,
          "\(late.droppedHeld) samples dropped of \(150 * 480)")

    let closing = core.recorderGone()
    check("the recorder hanging up closes the take on the sender", toSender(closing) == [.close(take: 7)], "\(closing)")
    let after = core.receive(.audio(epoch: 2, pts: woke.at(now), rate: 48_000, samples: [1]), now: now)
    check("after the take, nothing reaches the recorder", recorderFrames(after).isEmpty, "")
}

// MARK: Mic rate

/// A mic `micPPM` fast against real time, stamped by a sender clock `clockPPM` fast,
/// in 10 ms packets with a 0.6 s gap; the meter must read the mic against the sender.
func rate() {
    print("rate: the sender's mic against its own clock")
    for (mic, clockPPM) in [(300.0, 200.0), (-45.0, 0.0), (0.0, -120.0)] {
        var meter = VoiceRateMeter()
        let sender = SenderClock(origin: 1_000 * s, offset: 777 * s, ppm: clockPPM)
        var real = 1_000.0
        var emitted = 0
        while emitted < 48_000 * 60 {
            if emitted == 48_000 * 20 { meter.breakRun(); real += 0.6 }
            meter.add(pts: sender.at(Int64(real * 1e9)), samples: 480)
            real += 480 / (48_000 * (1 + mic * 1e-6))
            emitted += 480
        }
        let read = meter.ppm ?? .nan
        check("mic \(f(mic)) ppm fast, sender clock \(f(clockPPM)) ppm: the meter reads \(f(mic - clockPPM)) against the sender, within 1 ppm",
              abs(read - (mic - clockPPM)) < 1, "read \(f(read)) ppm over \(f(meter.seconds)) s")
    }
    var short = VoiceRateMeter()
    short.add(pts: 0, samples: 480)
    check("under 1 s of audio there is no reading", short.ppm == nil, "")

    let origin: Int64 = 70_000 * s
    let clockPPM = 200.0, mic = 300.0
    let sender = SenderClock(origin: origin, offset: 5 * s, ppm: clockPPM)
    let core = VoiceRelayCore()
    _ = core.recorderConnected(take: 3)
    core.senderConnected(now: origin)
    _ = core.receive(.hello(version: 1, epoch: 4, name: "x"), now: origin)
    var now = origin
    var real = Double(origin)
    for _ in 0..<60 {
        _ = pongs(core, from: &now, until: { _ in true }, sender: sender, epoch: 4, limit: 1)
        let until = now + 500 * ms
        while Int64(real) < until {
            _ = core.receive(.audio(epoch: 4, pts: sender.at(Int64(real)), rate: 48_000, samples: Array(repeating: 0, count: 480)), now: Int64(real))
            real += 480 / (48_000 * (1 + mic * 1e-6)) * 1e9
        }
        now = until
    }
    let line = core.rateLine() ?? "none"
    let micRead = line.split(separator: " ").first { $0.hasPrefix("mic=") }.flatMap { Double($0.dropFirst(4).dropLast(3)) } ?? .nan
    check("the take's rate line reads the mic against this Mac's clock (\(f(mic)) ppm) within 10 ppm", abs(micRead - mic) < 10, line)
}

// MARK: The sender's epoch and the config's role

func epoch() {
    print("the sender's epoch")
    final class Slept { var ns: Int64 = 0 }
    let slept = Slept()
    slept.ns = 7_249_999_950
    var e = VoiceEpoch(sleptNanos: { slept.ns })
    let first = e.read()
    check("the epoch is the slept time in whole ms", first == 7_249, "\(first)")
    slept.ns += 83
    check("a few ns between the two clock reads keep it, across a ms boundary", e.read() == first, "\(e.read())")
    slept.ns += 600_000
    check("so does 0.6 ms", e.read() == first, "\(e.read())")
    slept.ns += 4 * s
    let woke = e.read()
    check("a 4 s sleep gives a new epoch", woke != first && woke == 11_250, "\(first) → \(woke)")
    slept.ns += 40
    check("which then holds", e.read() == woke, "\(e.read())")
    var again = VoiceEpoch(sleptNanos: { slept.ns })
    check("an app relaunched with no sleep in between reads the same epoch", again.read() == woke, "\(again.read())")
    let real = VoiceEpoch()
    check("on this Mac the real clocks give an epoch", real.value < UInt64.max, "\(real.value) ms slept")
}

func roles() {
    print("remote-voice.json: one role per Mac")
    func parse(_ text: String) -> Result<VoiceRole, VoiceRole.ConfigError> { VoiceRole.parse(Data(text.utf8), defaultPort: 47392) }
    check("listen and allow make a receiver", parse(#"{"listen":"100.100.0.10","allow":["100.100.0.20"]}"#)
          == .success(.receive(.init(listen: "100.100.0.10", port: 47392, allow: ["100.100.0.20"]))), "")
    check("send makes a sender, on the identity's port", parse(#"{"send":"100.100.0.10"}"#)
          == .success(.send(.init(host: "100.100.0.10", port: 47392))), "")
    check("with a port of its own", parse(#"{"send":"127.0.0.1","port":5000}"#) == .success(.send(.init(host: "127.0.0.1", port: 5000))), "")
    let both = parse(#"{"send":"100.100.0.10","listen":"100.100.0.10","allow":["100.100.0.20"]}"#)
    check("both roles in one file is an error", both == .failure(.init("both \"send\" and \"listen\"/\"allow\": pick one role")), "\(both)")
    check("send with only allow is an error too", (try? parse(#"{"send":"127.0.0.1","allow":["x"]}"#).get()) == nil, "")
    check("a send that isn't a string", (try? parse(#"{"send":5}"#).get()) == nil, "")
    check("a bad port", (try? parse(#"{"send":"127.0.0.1","port":0}"#).get()) == nil, "")
    check("not an object", (try? parse("[]").get()) == nil, "")
    check("a receiver with no allow", (try? parse(#"{"listen":"127.0.0.1"}"#).get()) == nil, "")
}

wire()
clockSync()
relay()
rate()
epoch()
roles()
print("voice suite: \(failures) failing")
exit(failures == 0 ? 0 : 1)
