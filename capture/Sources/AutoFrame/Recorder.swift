import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox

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
            case .hevc: return "HEVC (small, 10-bit friendly)"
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

    private(set) var frameCount = 0
    private(set) var droppedFrames = 0
    private(set) var audioBuffers = 0
    private(set) var droppedAudioBuffers = 0
    private var appendFailure: String?
    private(set) var lastPTS: CMTime?

    /// Duration of written video (first frame PTS -> last frame PTS).
    var writtenDuration: Double {
        lock.lock(); defer { lock.unlock() }
        guard let start = sessionStartPTS, let last = lastPTS else { return 0 }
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

        let fileType: AVFileType = codec == .prores ? .mov : .mp4
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        } catch {
            throw RecordingError.writerSetup("Could not create \(outputURL.lastPathComponent): \(error.localizedDescription)")
        }

        // Even dimensions keep every encoder happy.
        let w = max(2, width & ~1)
        let h = max(2, height & ~1)

        var videoSettings: [String: Any] = [
            AVVideoCodecKey: codec.avCodec,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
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
        if videoInput.append(sampleBuffer) {
            frameCount += 1
            lastPTS = pts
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

        guard audioInput.isReadyForMoreMediaData else {
            droppedAudioBuffers += 1
            return
        }

        if audioInput.append(sampleBuffer) {
            audioBuffers += 1
        } else {
            droppedAudioBuffers += 1
            if writer.status == .failed {
                appendFailure = writer.error?.localizedDescription
                    ?? "The audio writer rejected a buffer."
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

    /// Finish writing and report success. Safe to call twice.
    func finish() async -> Result<Void, Error> {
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
