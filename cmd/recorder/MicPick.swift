import Foundation

/// The input a take opens. `RECORDER_MIC` names one by its unique ID (the app's
/// mic list chose it); a named mic that is gone is no mic at all, never the
/// system default. Unset: the system default, as before.
enum MicPick<Device> {
    case device(Device)
    case missing(String)

    static func resolve(requested uid: String?, byID: (String) -> Device?, systemDefault: () -> Device?) -> MicPick {
        if let uid, !uid.isEmpty {
            return byID(uid).map(MicPick.device) ?? .missing("Mic disconnected as recording started (\(uid))")
        }
        return systemDefault().map(MicPick.device) ?? .missing("no default audio capture device")
    }
}
