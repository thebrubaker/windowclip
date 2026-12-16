import AVFoundation
import CoreMedia
import Foundation

/// The sending Mac's mic for remote voice, inside the app under its own grant.
/// It never asks for the grant: with none, or on a build that records no
/// microphone, `start` reports `lost` and opens nothing. A session is made at
/// each `start` and torn down at `stop`, so the mic is open only for a take.
final class MicVoiceCapture: NSObject, VoiceCapture, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let sender: String
    private let recordsMicrophone: Bool
    private let authorization: () -> AVAuthorizationStatus
    private let control = DispatchQueue(label: "windowclip.voice.mic")
    private let buffers = DispatchQueue(label: "windowclip.voice.mic.buffers", qos: .userInteractive)
    private let lock = NSLock()
    private var deliver: ((Int64, [Int16]) -> Void)?
    private var lost: ((String) -> Void)?
    private var session: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []
    private var deviceName: String?
    private(set) var sessionsMade = 0

    init(sender: String, recordsMicrophone: Bool,
         authorization: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }) {
        self.sender = sender
        self.recordsMicrophone = recordsMicrophone
        self.authorization = authorization
    }

    func start(_ deliver: @escaping (Int64, [Int16]) -> Void, lost: @escaping (String) -> Void) {
        if let refusal = Self.refusal(recordsMicrophone: recordsMicrophone, authorization: authorization(), sender: sender) {
            return lost(refusal)
        }
        lock.withLock {
            self.deliver = deliver
            self.lost = lost
        }
        control.async { [self] in open() }
    }

    /// Why the mic won't open, or nil. It never asks for the grant.
    static func refusal(recordsMicrophone: Bool, authorization: AVAuthorizationStatus, sender: String) -> String? {
        guard recordsMicrophone else { return VoiceCopy.devBuild(sender) }
        guard authorization == .authorized else { return VoiceCopy.noPermission(sender) }
        return nil
    }

    func stop() {
        lock.withLock {
            deliver = nil
            lost = nil
        }
        control.sync {
            session?.stopRunning()
            session = nil
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers = []
        }
        buffers.sync {}
    }

    private func open() {
        guard lock.withLock({ deliver != nil }) else { return }
        guard let device = AVCaptureDevice.default(for: .audio) else { return fail(nil) }
        deviceName = device.localizedName
        let session = AVCaptureSession()
        lock.withLock { sessionsMade += 1 }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            output.setSampleBufferDelegate(self, queue: buffers)
            guard session.canAddInput(input), session.canAddOutput(output) else { return fail(device.localizedName) }
            session.addInput(input)
            session.addOutput(output)
        } catch {
            return fail(device.localizedName)
        }
        observers = [
            NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) {
                [weak self] _ in self?.fail(device.localizedName)
            },
            NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
                [weak self] _ in self?.fail(device.localizedName)
            },
        ]
        self.session = session
        session.startRunning()
    }

    private func fail(_ device: String?) {
        let lost = lock.withLock { () -> ((String) -> Void)? in
            defer { self.lost = nil; deliver = nil }
            return self.lost
        }
        lost?(VoiceCopy.stopped(device, on: sender))
        control.async { [self] in
            session?.stopRunning()
            session = nil
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let deliver = lock.withLock({ deliver }) else { return }
        switch voicePacket(sampleBuffer) {
        case let .success(packet): deliver(packet.pts, packet.samples)
        case .failure: fail(deviceName)
        }
    }
}

struct VoicePacketError: Error, Equatable { let reason: String }

/// A capture buffer as the wire carries it: its first sample's time on the host
/// clock in ns, and 48 kHz mono Int16 samples. Anything else is refused.
func voicePacket(_ buffer: CMSampleBuffer) -> Result<(pts: Int64, samples: [Int16]), VoicePacketError> {
    guard let format = CMSampleBufferGetFormatDescription(buffer),
          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else {
        return .failure(.init(reason: "no audio format"))
    }
    guard asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate == 48_000, asbd.mChannelsPerFrame == 1,
          asbd.mBitsPerChannel == 16, asbd.mFormatFlags & kAudioFormatFlagIsFloat == 0,
          asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0, asbd.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 else {
        return .failure(.init(reason: "\(asbd.mSampleRate) Hz, \(asbd.mChannelsPerFrame) ch, \(asbd.mBitsPerChannel)-bit, flags \(asbd.mFormatFlags)"))
    }
    let frames = CMSampleBufferGetNumSamples(buffer)
    guard let block = CMSampleBufferGetDataBuffer(buffer), CMBlockBufferGetDataLength(block) >= 2 * frames else {
        return .failure(.init(reason: "a buffer shorter than its samples"))
    }
    var samples = [Int16](repeating: 0, count: frames)
    let copied = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 2 * frames, destination: $0.baseAddress!) }
    guard copied == kCMBlockBufferNoErr else { return .failure(.init(reason: "copy failed: \(copied)")) }
    let pts = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(buffer), timescale: 1_000_000_000, method: .roundHalfAwayFromZero).value
    return .success((pts, samples))
}
