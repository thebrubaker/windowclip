import Foundation

/// One audio input the Mac has now.
struct InputDevice: Equatable {
    var uid: String
    var name: String
    var model: String?
    /// `usb`, `bluetooth`, `builtin`, `virtual`, … (`MicInputs.transportName`).
    var transport: String
}

/// Which mic a take records.
enum MicChoice: Equatable {
    /// No `mics.json`: the system's default input, as before the list existed.
    case systemDefault
    /// The first listed mic that is connected. `label` is the entry's label, or the device's name.
    case device(uid: String, name: String, label: String)
    /// A list, and none of it connected (or the list can't be used): record no mic at all.
    /// `wanted` is the list's labels in order, empty when the list can't be read.
    case none(reason: String, wanted: [String])

    /// The take line's field; empty for `systemDefault`, so a Mac with no list logs what it always did.
    var logField: String {
        switch self {
        case .systemDefault: return ""
        case let .device(_, name, label): return " mic=\(label) (\(name))"
        case let .none(reason, _): return " mic=none (\(reason))"
        }
    }
}

/// The user's mics in order of preference, from `mics.json`. Only listed mics are
/// ever used: a take with none of them connected gets no mic rather than whatever
/// macOS made the default.
///
///     {"mics": [{"label": "MV7", "name": "Shure MV7", "model": "…", "transport": "usb"},
///               {"label": "Lav", "name": "USB MIC/INPUT Adapter", "transport": "usb"}]}
///
/// `name` is required. `model` and `transport`, when given, must match too.
struct MicList: Equatable {
    struct Entry: Equatable {
        var label: String?
        var name: String
        var model: String?
        var transport: String?

        func matches(_ device: InputDevice) -> Bool {
            guard device.name.compare(name, options: .caseInsensitive) == .orderedSame else { return false }
            if let model, device.model != model { return false }
            if let transport, device.transport.caseInsensitiveCompare(transport) != .orderedSame { return false }
            return true
        }

        var shownLabel: String { label ?? name }
    }

    static let fileName = "mics.json"

    var entries: [Entry]

    enum ParseError: Error, Equatable, CustomStringConvertible {
        case notJSON
        case noList
        case badEntry(Int)

        var description: String {
            switch self {
            case .notJSON: return "\(MicList.fileName) isn't valid JSON"
            case .noList: return "\(MicList.fileName) has no \"mics\" list"
            case let .badEntry(n): return "\(MicList.fileName) entry \(n) has no \"name\""
            }
        }
    }

    static func parse(_ data: Data) -> Result<MicList, ParseError> {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failure(.notJSON) }
        guard let list = json["mics"] as? [Any] else { return .failure(.noList) }
        var entries: [Entry] = []
        for (index, item) in list.enumerated() {
            func text(_ key: String) -> String? {
                guard let value = (item as? [String: Any])?[key] as? String else { return nil }
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                return trimmed.isEmpty ? nil : trimmed
            }
            guard let name = text("name") else { return .failure(.badEntry(index + 1)) }
            entries.append(Entry(label: text("label"), name: name, model: text("model"), transport: text("transport")))
        }
        return .success(MicList(entries: entries))
    }

    func choose(from devices: [InputDevice]) -> MicChoice {
        for entry in entries {
            if let device = devices.first(where: entry.matches) {
                return .device(uid: device.uid, name: device.name, label: entry.shownLabel)
            }
        }
        let wanted = entries.map(\.shownLabel)
        if wanted.isEmpty { return .none(reason: "\(Self.fileName) lists no mics", wanted: []) }
        let names = wanted.count == 1 ? wanted[0] : wanted.dropLast().joined(separator: ", ") + " and " + wanted[wanted.count - 1]
        return .none(reason: "\(names) not connected", wanted: wanted)
    }

    /// The refused quick take's pill: "Connect MV7", "Connect MV7 or Lav",
    /// "Connect MV7, Lav or X"; nil with no labels.
    static func connectHint(_ wanted: [String]) -> String? {
        guard let last = wanted.last else { return nil }
        let head = wanted.dropLast()
        return "Connect " + (head.isEmpty ? last : head.joined(separator: ", ") + " or " + last)
    }

    /// The choice for a take starting now. `file` nil: the file isn't there.
    static func choose(file: Data?, devices: () -> [InputDevice]) -> MicChoice {
        guard let file else { return .systemDefault }
        switch parse(file) {
        case let .failure(error): return .none(reason: error.description, wanted: [])
        case let .success(list): return list.choose(from: devices())
        }
    }
}
