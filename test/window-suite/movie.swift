import AVFoundation
import AppKit

// A made-up recording: 320 x 180, a second of each colour, with a track of silence for its sound.

func makeMovie(_ colours: [NSColor], at url: URL) {
    let writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
    ])
    let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
    ])
    let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
    ])
    for input in [video, sound] { writer.add(input) }
    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    let rate = 10, count = colours.count * rate
    var frame = 0, chunk = 0
    let done = DispatchGroup()
    done.enter()
    video.requestMediaDataWhenReady(on: DispatchQueue(label: "video")) {
        while video.isReadyForMoreMediaData {
            guard frame < count else {
                video.markAsFinished()
                return done.leave()
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, frames.pixelBufferPool!, &buffer)
            fill(buffer!, colours[frame / rate])
            frames.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)))
            frame += 1
        }
    }
    done.enter()
    sound.requestMediaDataWhenReady(on: DispatchQueue(label: "sound")) {
        while sound.isReadyForMoreMediaData {
            guard chunk < count else {
                sound.markAsFinished()
                return done.leave()
            }
            sound.append(silence(4800, at: chunk * 4800))
            chunk += 1
        }
    }
    done.wait()
    done.enter()
    writer.finishWriting { done.leave() }
    done.wait()
    precondition(writer.status == .completed, "\(String(describing: writer.error))")
}

private func fill(_ buffer: CVPixelBuffer, _ colour: NSColor) {
    CVPixelBufferLockBaseAddress(buffer, [])
    let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 320, height: 180, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.setFillColor(colour.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    CVPixelBufferUnlockBaseAddress(buffer, [])
}

private func silence(_ samples: Int, at start: Int) -> CMSampleBuffer {
    var kind = AudioStreamBasicDescription(
        mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &kind, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: samples * 2, blockAllocator: nil, customBlockSource: nil,
                                       offsetToData: 0, dataLength: samples * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    CMBlockBufferFillDataBytes(with: 0, blockBuffer: block!, offsetIntoDestination: 0, dataLength: samples * 2)
    var buffer: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: samples,
                                                         presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: 48000),
                                                         packetDescriptions: nil, sampleBufferOut: &buffer)
    return buffer!
}
