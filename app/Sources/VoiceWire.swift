import Foundation

/// Remote voice: the link between the sender (the m3's Windowclip, which owns
/// the mic) and the relay (the mini's Windowclip, which feeds the recorder).
/// Every frame is `type (1 byte) · payload length (UInt32 LE) · payload`, the
/// shape the recorder's stream socket uses, with lowercase types. All integers
/// are little-endian. The first frame on a link must be a hello with the magic
/// and this version; anything else ends the link.
///
///   h  hello  magic "WCVOICE" · UInt16 version · UInt64 epoch · UTF-8 device name   (sender → relay)
///   o  open   UInt64 take                                                       (relay → sender)
///   c  close  UInt64 take                                                       (relay → sender)
///   p  ping   UInt32 seq · Int64 t1 (relay clock, ns)                           (relay → sender)
///   q  pong   UInt32 seq · Int64 t1 · Int64 t2 · Int64 t3 (sender clock) · UInt64 epoch
///   a  audio  UInt64 epoch · Int64 pts (sender host clock, ns) · UInt32 rate · Int16 mono samples
///   l  lost   UTF-8 reason (the sender's mic went away)
///
/// The epoch names one unbroken run of the sender's host clock. The sender
/// changes it whenever that clock may have jumped (it pauses while the Mac
/// sleeps), and the relay re-syncs before it relays audio of a new epoch.
enum VoiceWire {
    static let version: UInt16 = 1
    static let magic = Array("WCVOICE".utf8)
    static let maxPayload = 64 * 1024
}

enum VoiceMessage: Equatable {
    case hello(version: UInt16, epoch: UInt64, name: String)
    case open(take: UInt64)
    case close(take: UInt64)
    case ping(seq: UInt32, t1: Int64)
    case pong(seq: UInt32, t1: Int64, t2: Int64, t3: Int64, epoch: UInt64)
    case audio(epoch: UInt64, pts: Int64, rate: UInt32, samples: [Int16])
    case lost(reason: String)

    var frame: [UInt8] {
        var w = WireWriter()
        let type: Character
        switch self {
        case let .hello(version, epoch, name):
            type = "h"; w.bytes(VoiceWire.magic); w.u16(version); w.u64(epoch); w.bytes(Array(name.utf8))
        case let .open(take): type = "o"; w.u64(take)
        case let .close(take): type = "c"; w.u64(take)
        case let .ping(seq, t1): type = "p"; w.u32(seq); w.i64(t1)
        case let .pong(seq, t1, t2, t3, epoch): type = "q"; w.u32(seq); w.i64(t1); w.i64(t2); w.i64(t3); w.u64(epoch)
        case let .audio(epoch, pts, rate, samples):
            type = "a"; w.u64(epoch); w.i64(pts); w.u32(rate); w.samples(samples)
        case let .lost(reason): type = "l"; w.bytes(Array(reason.utf8))
        }
        return wireFrame(type, w.out)
    }
}

/// The frames the recorder reads on its stream socket (`cmd/recorder/Stream.swift`).
enum RecorderStreamFrame {
    static func hello(_ name: String) -> [UInt8] { wireFrame("H", Array(name.utf8)) }
    static func lost(_ reason: String) -> [UInt8] { wireFrame("L", Array(reason.utf8)) }
    /// `pts` is this Mac's host clock in ns; the recorder takes 48 kHz only.
    static func audio(pts: Int64, rate: UInt32, samples: [Int16]) -> [UInt8] {
        var w = WireWriter()
        w.i64(pts); w.u32(rate); w.samples(samples)
        return wireFrame("A", w.out)
    }
}

func wireFrame(_ type: Character, _ payload: [UInt8]) -> [UInt8] {
    var w = WireWriter()
    w.out.append(type.asciiValue!)
    w.u32(UInt32(payload.count))
    w.bytes(payload)
    return w.out
}

struct WireWriter {
    var out: [UInt8] = []
    mutating func bytes(_ b: [UInt8]) { out += b }
    mutating func u16(_ v: UInt16) { for i in 0..<2 { out.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
    mutating func u32(_ v: UInt32) { for i in 0..<4 { out.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
    mutating func u64(_ v: UInt64) { for i in 0..<8 { out.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
    mutating func samples(_ s: [Int16]) {
        out.reserveCapacity(out.count + 2 * s.count)
        for v in s { out.append(UInt8(truncatingIfNeeded: v)); out.append(UInt8(truncatingIfNeeded: v >> 8)) }
    }
}

struct WireReader {
    let bytes: ArraySlice<UInt8>
    var at: Int
    init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes; at = bytes.startIndex }
    var remaining: Int { bytes.endIndex - at }

    mutating func take(_ n: Int) -> ArraySlice<UInt8>? {
        guard n >= 0, remaining >= n else { return nil }
        defer { at += n }
        return bytes[at..<(at + n)]
    }
    mutating func uint(_ n: Int) -> UInt64? {
        take(n).map { $0.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
    }
    mutating func u16() -> UInt16? { uint(2).map { UInt16($0) } }
    mutating func u32() -> UInt32? { uint(4).map { UInt32($0) } }
    mutating func u64() -> UInt64? { uint(8) }
    mutating func i64() -> Int64? { uint(8).map { Int64(bitPattern: $0) } }
    mutating func rest() -> [UInt8] { Array(take(remaining) ?? []) }
}

/// Reads frames from a byte stream however it arrives: split anywhere, or
/// several frames in one read. A frame it can't trust (no hello first, a wrong
/// magic or version, a length over the cap, a payload too short for its type)
/// sets `failure`, after which it reads nothing more and the link must be
/// closed. Unknown types after the hello are skipped.
struct VoiceWireParser {
    private var buffer: [UInt8] = []
    private var start = 0
    private var greeted = false
    private(set) var failure: String?
    private(set) var skipped = 0

    /// The relay sends no hello, so the sender reads its frames with `expectsHello: false`.
    init(expectsHello: Bool = true) { greeted = !expectsHello }

    mutating func feed<C: Collection>(_ bytes: C) -> [VoiceMessage] where C.Element == UInt8 {
        guard failure == nil else { return [] }
        buffer.append(contentsOf: bytes)
        var out: [VoiceMessage] = []
        while failure == nil, buffer.count - start >= 5 {
            let type = buffer[start]
            let length = Int(UInt32(buffer[start + 1]) | UInt32(buffer[start + 2]) << 8
                | UInt32(buffer[start + 3]) << 16 | UInt32(buffer[start + 4]) << 24)
            guard length <= VoiceWire.maxPayload else { fail("a \(length)-byte frame is over the cap"); break }
            if buffer.count - start < 5 + length { break }
            let payload = buffer[(start + 5)..<(start + 5 + length)]
            start += 5 + length
            if let message = decode(type, payload) { out.append(message) }
        }
        if failure != nil { buffer = []; start = 0; return [] }
        if start > 0 { buffer.removeFirst(start); start = 0 }
        return out
    }

    private mutating func fail(_ reason: String) { failure = reason }

    private mutating func decode(_ type: UInt8, _ payload: ArraySlice<UInt8>) -> VoiceMessage? {
        var r = WireReader(payload)
        guard greeted || type == UInt8(ascii: "h") else {
            fail("the first frame is type \(type), not a hello")
            return nil
        }
        let message: VoiceMessage?
        switch type {
        case UInt8(ascii: "h"):
            guard r.take(VoiceWire.magic.count).map(Array.init) == VoiceWire.magic else {
                fail("a hello without the magic"); return nil
            }
            guard let version = r.u16(), let epoch = r.u64() else { message = nil; break }
            guard version == VoiceWire.version else {
                fail("version \(version); this side speaks \(VoiceWire.version)"); return nil
            }
            greeted = true
            message = .hello(version: version, epoch: epoch, name: String(decoding: r.rest(), as: UTF8.self))
        case UInt8(ascii: "o"): message = r.u64().map { .open(take: $0) }
        case UInt8(ascii: "c"): message = r.u64().map { .close(take: $0) }
        case UInt8(ascii: "p"):
            message = r.u32().flatMap { seq in r.i64().map { .ping(seq: seq, t1: $0) } }
        case UInt8(ascii: "q"):
            if let seq = r.u32(), let t1 = r.i64(), let t2 = r.i64(), let t3 = r.i64(), let epoch = r.u64() {
                message = .pong(seq: seq, t1: t1, t2: t2, t3: t3, epoch: epoch)
            } else { message = nil }
        case UInt8(ascii: "a"):
            if let epoch = r.u64(), let pts = r.i64(), let rate = r.u32(), r.remaining % 2 == 0 {
                var samples = [Int16](repeating: 0, count: r.remaining / 2)
                let base = r.at
                for i in samples.indices {
                    samples[i] = Int16(bitPattern: UInt16(payload[base + 2 * i]) | UInt16(payload[base + 2 * i + 1]) << 8)
                }
                message = .audio(epoch: epoch, pts: pts, rate: rate, samples: samples)
            } else { message = nil }
        case UInt8(ascii: "l"): message = .lost(reason: String(decoding: r.rest(), as: UTF8.self))
        default:
            skipped += 1
            return nil
        }
        if message == nil { fail("a type-\(type) frame of \(payload.count) bytes is too short") }
        return message
    }
}
