import CoreMedia
import Foundation

/// The host clock the recorder stamps frames on, in ns.
func hostNanos() -> Int64 {
    CMTimeConvertScale(CMClockGetTime(CMClockGetHostTimeClock()), timescale: 1_000_000_000, method: .roundHalfAwayFromZero).value
}

/// One ping and its pong: t1 and t4 on the relay's clock, t2 and t3 on the sender's.
struct ClockSample: Equatable {
    let t1: Int64, t2: Int64, t3: Int64, t4: Int64

    /// Sender clock minus relay clock, in ns, if both legs took as long.
    var offset: Double { (Double((t2 - t1) + (t3 - t4))) / 2 }
    /// Time on the wire, both legs together.
    var roundTrip: Int64 { (t4 - t1) - (t3 - t2) }
    var relayMid: Int64 { t1 + (t4 - t1) / 2 }
}

/// Maps the sender's host clock onto the relay's from ping samples.
///
/// A sample's offset is wrong by half the difference between its two legs, so
/// each 2 s bucket keeps only its lowest round trip, the one a queue delayed
/// least, and a bucket whose best is still well over the window's best (every
/// pong in it queued) is left out. Once the buckets span 20 s, a least-squares
/// line through them gives the rate as well, since the two crystals drift apart
/// by tens of ppm; until then the lowest round trip of the last 6 s stands alone.
struct ClockEstimator {
    static let bucket: Int64 = 2_000_000_000
    static let horizon: Int64 = 60_000_000_000
    static let spanForRate: Int64 = 20_000_000_000
    /// Until the rate is fit, the lowest round trip of this last stretch stands alone.
    static let recent: Int64 = 6_000_000_000
    /// A bucket whose best round trip is this much over the window's best is left out of the fit.
    static let roundTripSlack: Int64 = 3_000_000
    static let maxRate = 1e-3
    static let samplesToSync = 3

    private(set) var samples: [ClockSample] = []
    /// offset(t) = offset + rate × (t − ref), t on the relay's clock.
    private(set) var model: (ref: Int64, offset: Double, rate: Double)?

    var isSynced: Bool { samples.count >= Self.samplesToSync && model != nil }

    mutating func reset() {
        samples = []
        model = nil
    }

    mutating func add(_ sample: ClockSample) {
        guard sample.roundTrip >= 0, sample.t4 >= sample.t1 else { return }
        samples.append(sample)
        samples.removeAll { sample.relayMid - $0.relayMid > Self.horizon }
        refit()
    }

    /// The relay-clock time of a sender-clock time.
    func toRelay(_ senderTime: Int64) -> Int64? {
        guard isSynced, let model else { return nil }
        let x = Double(senderTime - model.ref) - model.offset
        return model.ref + Int64((x / (1 + model.rate)).rounded())
    }

    func offset(at relayTime: Int64) -> Double? {
        model.map { $0.offset + $0.rate * Double(relayTime - $0.ref) }
    }

    private mutating func refit() {
        guard let latest = samples.last else { model = nil; return }
        var best: [Int64: ClockSample] = [:]
        for s in samples {
            let key = s.relayMid / Self.bucket
            if let b = best[key], b.roundTrip <= s.roundTrip { continue }
            best[key] = s
        }
        let floor = best.values.map(\.roundTrip).min()!
        let points = best.values.filter { $0.roundTrip <= floor + Self.roundTripSlack }.sorted { $0.relayMid < $1.relayMid }
        guard points.count >= 3, let first = points.first, let last = points.last, last.relayMid - first.relayMid >= Self.spanForRate else {
            let recent = samples.filter { latest.relayMid - $0.relayMid <= Self.recent }
            let lowest = recent.min { $0.roundTrip < $1.roundTrip }!
            model = (lowest.relayMid, lowest.offset, 0)
            return
        }
        let ref = last.relayMid
        let xs = points.map { Double($0.relayMid - ref) }, ys = points.map(\.offset)
        let n = Double(points.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for (x, y) in zip(xs, ys) { sxy += (x - mx) * (y - my); sxx += (x - mx) * (x - mx) }
        let slope = sxx > 0 ? sxy / sxx : 0
        let rate = max(-Self.maxRate, min(Self.maxRate, slope))
        model = (ref, my - rate * mx, rate)
    }
}

/// The sender's epoch: one value for one unbroken run of its host clock. The
/// host clock stops while the Mac sleeps and the continuous clock doesn't, so
/// the gap between them grows by each sleep. The epoch is that gap in whole ms,
/// and changes only when the gap moves by more than `tolerance`: reading the
/// two clocks one after the other differs by a tick or two.
struct VoiceEpoch {
    static let tolerance: Int64 = 1_000_000
    private let sleptNanos: () -> Int64
    private var anchor: Int64
    private(set) var value: UInt64

    init(sleptNanos: @escaping () -> Int64 = VoiceEpoch.machSleptNanos) {
        self.sleptNanos = sleptNanos
        anchor = sleptNanos()
        value = UInt64(max(0, anchor) / 1_000_000)
    }

    mutating func read() -> UInt64 {
        let now = sleptNanos()
        if abs(now - anchor) > Self.tolerance {
            anchor = now
            value = UInt64(max(0, now) / 1_000_000)
        }
        return value
    }

    static func machSleptNanos() -> Int64 {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = Int64(bitPattern: mach_continuous_time() &- mach_absolute_time())
        return ticks * Int64(timebase.numer) / Int64(timebase.denom)
    }
}

/// `VoiceEpoch` behind a lock, for the sender's threads.
final class VoiceEpochSource {
    private let lock = NSLock()
    private var epoch: VoiceEpoch
    init(_ epoch: VoiceEpoch = VoiceEpoch()) { self.epoch = epoch }
    func read() -> UInt64 { lock.withLock { epoch.read() } }
}
