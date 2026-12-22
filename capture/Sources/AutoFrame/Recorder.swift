import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox
import QuartzCore

/// AVAssetWriter wrapper. All screen + audio sample buffers arrive on the same
/// serial queue from CaptureEngine, so the lock is mostly a safety net.
final class Recorder {
    enum Codec: String, CaseIterable {
        case hevc
        case h264
        case prores

        var fileExtension: String { self == .prores ? "mov" : "mp4" }

        var avCodec: AVVideoCodecType {
            switch self {
            case .hevc: return .hevc
            case .h264: return .h264
            case .prores: return .proRes422
            }
        }

        var displayName: String {
            switch self {
            case .hevc: return "HEVC (small files)"
            case .h264: return "H.264 (most compatible)"
            case .prores: return "ProRes 422 (editing, huge)"
            }
        }
    }

    let outputURL: URL
    let codec: Codec

    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput
    private let audioInputAdded: Bool
    private let lock = NSLock()
    private var sessionStarted = false
    private var finished = false
    private var sessionStartPTS: CMTime?
    private var lastVideoSample: CMSampleBuffer?
    private let frameDuration: CMTime
    private var finalizedEndPTS: CMTime?
    private var pendingAudioBuffers: [CMSampleBuffer] = []
    private let maxPendingAudioBuffers = 120

    private(set) var frameCount = 0
    private(set) var droppedFrames = 0
    private(set) var audioBuffers = 0
    private(set) var droppedAudioBuffers = 0
    private var appendFailure: String?
    private(set) var lastPTS: CMTime?

    /// Duration of written video (first frame PTS -> last frame PTS).
    var writtenDuration: Double {
        lock.lock(); defer { lock.unlock() }
        guard let start = sessionStartPTS, let last = finalizedEndPTS ?? lastPTS else { return 0 }
        return max(0, (last - start).seconds)
    }

    /// First frame PTS on the host clock (same clock as CACurrentMediaTime).
    var sessionStartHostSeconds: Double? {
        lock.lock(); defer { lock.unlock() }
        return sessionStartPTS?.seconds
    }

    init(outputURL: URL, codec: Codec, width: Int, height: Int, fps: Int, bitrate: Int) throws {
        self.outputURL = outputURL
        self.codec = codec
        self.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))

        let fileType: AVFileType = codec == .prores ? .mov : .mp4
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        } catch {
            throw RecordingError.writerSetup("Could not create \(outputURL.lastPathComponent): \(error.localizedDescription)")
        }

        // VideoToolbox's hardware H.264 path is limited to 4096x2304. Fail
        // clearly rather than letting AVAssetWriter fall back or fail obscurely.
        if codec == .h264 && (width > 4096 || height > 2304) {
            throw RecordingError.writerSetup(
                "H.264 capture is limited to 4096×2304. Choose HEVC or reduce the display capture resolution."
            )
        }

        // Even dimensions keep every encoder happy.
        let w = max(2, width & ~1)
        let h = max(2, height & ~1)

        var videoSettings: [String: Any] = [
            AVVideoCodecKey: codec.avCodec,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: kCVImageBufferTransferFunction_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        if codec != .prores {
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: max(1, fps * 2),
            ]
            if codec == .h264 {
                compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            }
            videoSettings[AVVideoCompressionPropertiesKey] = compression
        }

        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(videoInput) else {
            throw RecordingError.writerSetup("Video input rejected for codec \(codec.rawValue)")
        }
        writer.add(videoInput)

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160_000,
        ]
        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = true
        audioInputAdded = writer.canAdd(audioInput)
        guard audioInputAdded else {
            throw RecordingError.writerSetup(
                "The AAC audio input was rejected. Recording was not started."
            )
        }
        writer.add(audioInput)

        guard writer.startWriting() else {
            throw RecordingError.writerSetup("startWriting failed: \(writer.error?.localizedDescription ?? "unknown")")
        }
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !finished, writer.status == .writing else { return }
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer) else {
            droppedFrames += 1
            return
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isNumeric else {
            droppedFrames += 1
            return
        }

        guard videoInput.isReadyForMoreMediaData else {
            droppedFrames += 1
            return
        }

        if !sessionStarted {
            writer.startSession(atSourceTime: pts)
            sessionStartPTS = pts
            sessionStarted = true
        }

        if let last = lastPTS, CMTimeCompare(pts, last) <= 0 {
            droppedFrames += 1
            return
        }
        drainPendingAudioLocked()
        if videoInput.append(sampleBuffer) {
            frameCount += 1
            lastPTS = pts
            lastVideoSample = sampleBuffer
        } else {
            droppedFrames += 1
            if frameCount == 0 || writer.status == .failed {
                appendFailure = writer.error?.localizedDescription
                    ?? "The video writer rejected a frame."
            }
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard audioInputAdded, !finished,
              writer.status == .writing, sessionStarted else { return }

        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer) else {
            droppedAudioBuffers += 1
            return
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isNumeric else {
            droppedAudioBuffers += 1
            return
        }

        if let start = sessionStartPTS, CMTimeCompare(pts, start) < 0 {
            return
        }

        pendingAudioBuffers.append(sampleBuffer)
        if pendingAudioBuffers.count > maxPendingAudioBuffers {
            pendingAudioBuffers.removeFirst()
            droppedAudioBuffers += 1
        }
        drainPendingAudioLocked()
    }

    /// Drain timestamp-ordered captured audio while AVAssetWriter is ready.
    /// Buffers are held briefly rather than being discarded on transient backpressure.
    private func drainPendingAudioLocked() {
        while !pendingAudioBuffers.isEmpty, audioInput.isReadyForMoreMediaData {
            let sample = pendingAudioBuffers.removeFirst()
            if audioInput.append(sample) {
                audioBuffers += 1
            } else {
                droppedAudioBuffers += 1
                if writer.status == .failed {
                    appendFailure = writer.error?.localizedDescription
                        ?? "The audio writer rejected a buffer."
                }
                break
            }
        }
    }

    /// Returns (wasAlreadyFinishing, hadStartedSession) under the lock.
    private func markFinishing() -> (alreadyFinished: Bool, started: Bool) {
        lock.lock(); defer { lock.unlock() }
        if finished { return (true, sessionStarted) }
        finished = true
        return (false, sessionStarted)
    }

    /// Finish writing and report success. Safe to call twice. When supplied,
    /// `endHostTime` is on the same host clock as ScreenCaptureKit PTS; duplicate
    /// the final image at the tail so an unchanged screen remains visible to stop.
    func finish(endHostTime: Double? = nil) async -> Result<Void, Error> {
        let state = markFinishing()
        if state.alreadyFinished { return .success(()) }
        guard state.started, frameCount > 0 else {
            let reason = writer.error?.localizedDescription
                ?? appendFailure
                ?? "No video frames were successfully captured."
            if writer.status == .writing {
                writer.cancelWriting()
            }
            return .failure(RecordingError.writerSetup(reason))
        }

        guard writer.status == .writing else {
            return .failure(RecordingError.writerSetup(
                writer.error?.localizedDescription ?? appendFailure ?? "Writer stopped unexpectedly."
            ))
        }

        if audioInputAdded {
            // AVAssetWriter readiness is transient under video load. Preserve
            // queued audio until the writer accepts it, with a bounded drain at stop.
            for _ in 0..<100 {
                lock.lock()
                drainPendingAudioLocked()
                let empty = pendingAudioBuffers.isEmpty
                lock.unlock()
                if empty { break }
                Thread.sleep(forTimeInterval: 0.005)
            }
            lock.lock()
            droppedAudioBuffers += pendingAudioBuffers.count
            pendingAudioBuffers.removeAll()
            lock.unlock()
        }

        if let endHostTime,
           let last = lastPTS,
           let lastSample = lastVideoSample,
           endHostTime.isFinite {
            var endPTS = CMTime(seconds: endHostTime, preferredTimescale: 600)
            let minimumEnd = last + frameDuration
            if CMTimeCompare(endPTS, minimumEnd) < 0 { endPTS = minimumEnd }
            var repeatPTS = endPTS - frameDuration
            if CMTimeCompare(repeatPTS, last) <= 0 {
                repeatPTS = last + frameDuration
                endPTS = repeatPTS + frameDuration
            }
            if CMTimeCompare(repeatPTS, last) > 0 {
                var timing = CMSampleTimingInfo(duration: frameDuration,
                                               presentationTimeStamp: repeatPTS,
                                               decodeTimeStamp: .invalid)
                var repeated: CMSampleBuffer?
                let status = CMSampleBufferCreateCopyWithNewTiming(
                    allocator: kCFAllocatorDefault, sampleBuffer: lastSample,
                    sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                    sampleBufferOut: &repeated)
                if status == noErr, let repeated, videoInput.isReadyForMoreMediaData,
                   videoInput.append(repeated) {
                    frameCount += 1
                    lastPTS = repeatPTS
                    lastVideoSample = repeated
                    finalizedEndPTS = endPTS
                } else if status != noErr {
                    appendFailure = "Could not preserve the final static video frame (\(status))."
                }
            }
            writer.endSession(atSourceTime: endPTS)
            if finalizedEndPTS == nil { finalizedEndPTS = endPTS }
        }

        videoInput.markAsFinished()
        if audioInputAdded { audioInput.markAsFinished() }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        if writer.status == .completed {
            if let failure = appendFailure {
                return .failure(RecordingError.writerSetup(failure))
            }

            if audioBuffers == 0 {
                FileHandle.standardError.write(
                    Data("AutoFrame warning: no audio buffers were written.\n".utf8)
                )
            }

            if droppedAudioBuffers > 0 {
                FileHandle.standardError.write(
                    Data("AutoFrame warning: dropped \(droppedAudioBuffers) audio buffers.\n".utf8)
                )
            }

            print("AutoFrame: \(frameCount) video frames, \(droppedFrames) dropped, \(audioBuffers) audio buffers.")
            return .success(())
        }
        return .failure(RecordingError.writerSetup(writer.error?.localizedDescription ?? "Writer failed"))
    }
}
