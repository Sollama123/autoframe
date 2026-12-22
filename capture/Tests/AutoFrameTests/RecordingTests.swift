import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox
import XCTest

@testable import AutoFrame

/// Offline checks for the capture package. Nothing here captures the screen,
/// needs Screen Recording / Accessibility permission, or touches the display:
/// sample buffers are synthesized in-process and written by the real `Recorder`.
final class RecordingTests: XCTestCase {
    private static let width = 640
    private static let height = 360
    private static let fps = 30
    private static let frames = 45 // 1.5 s

    // MARK: - Codec + bitrate

    func testCodecMappingMatchesRecordingFormat() {
        XCTAssertEqual(Recorder.Codec.allCases, [.hevc, .h264, .prores])
        XCTAssertEqual(Recorder.Codec.hevc.fileExtension, "mp4")
        XCTAssertEqual(Recorder.Codec.h264.fileExtension, "mp4")
        XCTAssertEqual(Recorder.Codec.prores.fileExtension, "mov")
        XCTAssertEqual(fourCC(Recorder.Codec.hevc.avCodec.rawValue), fourCC("hvc1"))
        XCTAssertEqual(fourCC(Recorder.Codec.h264.avCodec.rawValue), fourCC("avc1"))
        XCTAssertEqual(fourCC(Recorder.Codec.prores.avCodec.rawValue), fourCC("apcn"))
        for codec in Recorder.Codec.allCases {
            XCTAssertFalse(codec.displayName.isEmpty)
        }
    }

    func testDefaultBitrateScalesWithPixelsAndFPS() {
        // 0.10 bits per pixel per second, floored at 20 Mbps, capped at 300 Mbps.
        XCTAssertEqual(RecordingController.defaultBitrate(width: 1920, height: 1080, fps: 60), 20_000_000)
        XCTAssertEqual(RecordingController.defaultBitrate(width: 2940, height: 1912, fps: 60), 33_727_680)
        XCTAssertEqual(RecordingController.defaultBitrate(width: 2940, height: 1912, fps: 120), 67_455_360)
        XCTAssertEqual(RecordingController.defaultBitrate(width: 3840, height: 2160, fps: 120), 99_532_800)
        XCTAssertEqual(RecordingController.defaultBitrate(width: 7680, height: 4320, fps: 120), 300_000_000)
        XCTAssertEqual(RecordingController.defaultBitrate(width: 100, height: 100, fps: 0), 20_000_000)
    }

    // MARK: - Recording format

    func testRecordingMetaEncodesFormatV1() throws {
        let meta = RecordingMeta(
            fps: 60,
            codec: "h264",
            display: DisplaySnapshot(frameX: 0, frameY: 0, pointWidth: 1470, pointHeight: 956,
                                     pixelWidth: 2940, pixelHeight: 1912, scale: 2),
            startedAt: "2026-12-21T12:00:00Z",
            videoFile: "video.mp4",
            eventsFile: "events.jsonl",
            duration: 25.0,
            frameCount: 697,
            droppedFrames: 0,
            videoStartOffset: 0.125,
            clicksCaptured: true
        )
        let data = try JSONEncoder().encode(meta)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["fps"] as? Int, 60)
        XCTAssertEqual(object["codec"] as? String, "h264")
        XCTAssertEqual(object["startedAt"] as? String, "2026-12-21T12:00:00Z")
        XCTAssertEqual(object["videoFile"] as? String, "video.mp4")
        XCTAssertEqual(object["eventsFile"] as? String, "events.jsonl")
        XCTAssertEqual(object["duration"] as? Double, 25.0)
        XCTAssertEqual(object["frameCount"] as? Int, 697)
        XCTAssertEqual(object["droppedFrames"] as? Int, 0)
        XCTAssertEqual(object["videoStartOffset"] as? Double, 0.125)
        XCTAssertEqual(object["clicksCaptured"] as? Bool, true)

        let display = try XCTUnwrap(object["display"] as? [String: Any])
        XCTAssertEqual(Set(display.keys), ["frameX", "frameY", "pointWidth", "pointHeight",
                                           "pixelWidth", "pixelHeight", "scale"])
        XCTAssertEqual(display["pixelWidth"] as? Int, 2940)
        XCTAssertEqual(display["pixelHeight"] as? Int, 1912)
        XCTAssertEqual(display["scale"] as? Double, 2)

        // The renderer treats a missing/null optional field as "unknown", so the
        // in-progress meta.json written at record start must still decode.
        var inProgress = meta
        inProgress.duration = nil
        inProgress.frameCount = nil
        inProgress.droppedFrames = nil
        inProgress.videoStartOffset = nil
        inProgress.clicksCaptured = nil
        let progress = try JSONDecoder().decode(RecordingMeta.self, from: JSONEncoder().encode(inProgress))
        XCTAssertEqual(progress.fps, 60)
        XCTAssertNil(progress.duration)
        XCTAssertEqual(progress.display.pixelWidth, 2940)
    }

    func testEventLoggerMapsDisplayPointsToPixels() {
        let logger = EventLogger(
            fileURL: URL(fileURLWithPath: "/dev/null"),
            displayFrame: CGRect(x: 100, y: 50, width: 1470, height: 956),
            pixelWidth: 2940, pixelHeight: 1912
        )
        let topLeft = logger.toPixel(CGPoint(x: 100, y: 50))
        XCTAssertEqual(topLeft.0, 0, accuracy: 0.001)
        XCTAssertEqual(topLeft.1, 0, accuracy: 0.001)

        let bottomRight = logger.toPixel(CGPoint(x: 1570, y: 1006))
        XCTAssertEqual(bottomRight.0, 2940, accuracy: 0.001)
        XCTAssertEqual(bottomRight.1, 1912, accuracy: 0.001)

        let centre = logger.toPixel(CGPoint(x: 835, y: 528))
        XCTAssertEqual(centre.0, 1470, accuracy: 0.001)
        XCTAssertEqual(centre.1, 956, accuracy: 1.0)

        // Off-display points clamp into the frame instead of going negative.
        let clamped = logger.toPixel(CGPoint(x: -500, y: 5000))
        XCTAssertEqual(clamped.0, 0, accuracy: 0.001)
        XCTAssertEqual(clamped.1, 1912, accuracy: 0.001)
    }

    // MARK: - Recorder (AVAssetWriter)

    func testRecorderWritesEveryCodecWithAudio() async throws {
        for codec in Recorder.Codec.allCases {
            let type = fourCC(codec.avCodec.rawValue)
            try XCTSkipUnless(encoderAvailable(for: type),
                              "no VideoToolbox encoder for \(codec.rawValue) on this machine")

            let dir = makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("video.\(codec.fileExtension)")
            let recorder = try Recorder(outputURL: url, codec: codec, width: Self.width,
                                        height: Self.height, fps: Self.fps, bitrate: 4_000_000)
            let pcmFormat = makeAudioFormat()

            for index in 0..<Self.frames {
                // Audio first: before the first video frame there is no session
                // yet, so buffer 0 must be ignored (44 of 45 end up in the file).
                recorder.appendAudio(makeAudioSample(pts: Int64(index) * 1600, frameCount: 1600,
                                                     format: pcmFormat))
                recorder.appendVideo(makeVideoSample(index: index, fps: Self.fps))
                usleep(16_000) // ~half of real time, so the real-time writer keeps up
            }

            let result = await recorder.finish()
            guard case .success = result else {
                XCTFail("\(codec.rawValue): finish failed: \(result)")
                continue
            }
            XCTAssertEqual(recorder.frameCount, Self.frames, "\(codec.rawValue) frameCount")
            XCTAssertEqual(recorder.droppedFrames, 0, "\(codec.rawValue) droppedFrames")
            XCTAssertEqual(recorder.audioBuffers, Self.frames - 1, "\(codec.rawValue) audioBuffers")
            XCTAssertEqual(recorder.writtenDuration, Double(Self.frames - 1) / Double(Self.fps), accuracy: 0.02)

            // The file on disk must be what the recording format promises.
            let asset = AVURLAsset(url: url)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(videoTracks.count, 1, "\(codec.rawValue) video tracks")
            XCTAssertEqual(audioTracks.count, 1, "\(codec.rawValue) audio tracks")

            let size = try await videoTracks[0].load(.naturalSize)
            XCTAssertEqual(Int(size.width), Self.width, "\(codec.rawValue) width")
            XCTAssertEqual(Int(size.height), Self.height, "\(codec.rawValue) height")

            let videoDescriptions = try await videoTracks[0].load(.formatDescriptions)
            let videoFormat = try XCTUnwrap(videoDescriptions.first)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(videoFormat), type, "\(codec.rawValue) codec")

            let audioDescriptions = try await audioTracks[0].load(.formatDescriptions)
            let audioFormat = try XCTUnwrap(audioDescriptions.first)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(audioFormat), kAudioFormatMPEG4AAC,
                           "\(codec.rawValue) audio codec")

            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(duration, recorder.writtenDuration, accuracy: 0.1, "\(codec.rawValue) duration")

            let fileSize = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            XCTAssertGreaterThan(fileSize, 1_000, "\(codec.rawValue) file size")
        }
    }

    func testRecorderDropsDuplicateAndOutOfOrderFrames() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("video.mp4")
        let recorder = try Recorder(outputURL: url, codec: .h264, width: 320, height: 180,
                                    fps: Self.fps, bitrate: 1_000_000)

        let fps = CMTimeScale(Self.fps)
        let first = makeVideoSample(index: 0, fps: Self.fps)
        recorder.appendVideo(first)
        recorder.appendVideo(makeVideoSample(index: 1, fps: Self.fps,
                                             pts: CMTime(value: 0, timescale: fps))) // duplicate
        recorder.appendVideo(makeVideoSample(index: 2, fps: Self.fps,
                                             pts: CMTime(value: -1, timescale: fps))) // backwards
        usleep(30_000)
        recorder.appendVideo(makeVideoSample(index: 3, fps: Self.fps)) // 2/30
        usleep(30_000)

        XCTAssertEqual(recorder.frameCount, 2)
        XCTAssertEqual(recorder.droppedFrames, 2)
        XCTAssertEqual(recorder.audioBuffers, 0)

        guard case .success = await recorder.finish() else {
            return XCTFail("finished session should succeed")
        }
        // Finishing twice is a safe no-op (RecordingController may call it on cleanup).
        guard case .success = await recorder.finish() else {
            return XCTFail("second finish should be a no-op")
        }
    }

    func testH264RejectsDimensionsBeyondHardwareLimit() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("video.mp4")
        XCTAssertThrowsError(try Recorder(outputURL: url, codec: .h264, width: 5000, height: 2800,
                                          fps: Self.fps, bitrate: 20_000_000)) { error in
            XCTAssertTrue(error.localizedDescription.contains("4096×2304"))
        }
    }

    func testFinishRepeatsLastFrameThroughRequestedTail() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("video.mp4")
        let recorder = try Recorder(outputURL: url, codec: .h264, width: 320, height: 180,
                                    fps: Self.fps, bitrate: 1_000_000)
        for index in 0..<3 {
            recorder.appendVideo(makeVideoSample(index: index, fps: Self.fps))
            usleep(30_000)
        }
        let end = Double(2) / Double(Self.fps) + 0.5
        guard case .success = await recorder.finish(endHostTime: end) else {
            return XCTFail("tail-preserving finish should succeed")
        }
        XCTAssertGreaterThanOrEqual(recorder.writtenDuration, end - 0.02)
        XCTAssertEqual(recorder.frameCount, 4, "one held tail frame is appended")
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let duration = try await track.load(.timeRange).duration.seconds
        XCTAssertEqual(duration, end, accuracy: 1.0 / Double(Self.fps))
    }

    func testRecorderFailsCleanlyWithoutFrames() async throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("video.mp4")
        let recorder = try Recorder(outputURL: url, codec: .h264, width: 320, height: 180,
                                    fps: Self.fps, bitrate: 1_000_000)
        guard case .failure(let error) = await recorder.finish() else {
            return XCTFail("a session with no frames must not report success")
        }
        XCTAssertFalse(error.localizedDescription.isEmpty)
        XCTAssertEqual(recorder.frameCount, 0)

        recorder.appendVideo(makeVideoSample(index: 0, fps: Self.fps))
        XCTAssertEqual(recorder.frameCount, 0, "frames after finish must be ignored")
    }

    // MARK: - Helpers

    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("af-recorder-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func fourCC(_ text: String) -> FourCharCode {
        let value: FourCharCode = text.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
        return value
    }

    private func encoderAvailable(for codecType: FourCharCode) -> Bool {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr,
              let encoders = list as? [[String: Any]] else { return false }
        return encoders.contains { entry in
            (entry[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value == codecType
        }
    }

    private func makePixelBuffer(_ index: Int) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, Self.width, Self.height,
                                         kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        precondition(status == kCVReturnSuccess, "CVPixelBufferCreate failed: \(status)")
        let pixels = buffer!
        CVPixelBufferLockBaseAddress(pixels, [])
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
            let rows = CVPixelBufferGetHeight(pixels)
            let value = UInt8(truncatingIfNeeded: 40 + index * 4)
            for row in 0..<rows {
                let rowPointer = base.advanced(by: row * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<rowBytes {
                    rowPointer[x] = x < rowBytes / 2 ? value : value / 2
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }

    private func makeVideoSample(index: Int, fps: Int, pts: CMTime? = nil) -> CMSampleBuffer {
        let pixels = makePixelBuffer(index)
        var format: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescriptionOut: &format)
        precondition(formatStatus == noErr, "video format: \(formatStatus)")
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
            presentationTimeStamp: pts ?? CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescription: format!,
            sampleTiming: &timing, sampleBufferOut: &sample)
        precondition(status == noErr, "video sample: \(status)")
        return sample!
    }

    private func makeAudioFormat() -> CMAudioFormatDescription {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        precondition(status == noErr, "audio format: \(status)")
        return format!
    }

    private func makeAudioSample(pts: Int64, frameCount: Int,
                                 format: CMAudioFormatDescription) -> CMSampleBuffer {
        let byteCount = frameCount * 4
        var samples = [Int16](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let value = Int16(9000 * sin(Double(i) * 2 * .pi * 440 / 48_000))
            samples[2 * i] = value
            samples[2 * i + 1] = value
        }
        var block: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block)
        precondition(blockStatus == kCMBlockBufferNoErr, "audio block: \(blockStatus)")
        samples.withUnsafeBytes { raw in
            let status = CMBlockBufferReplaceDataBytes(
                with: raw.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: byteCount)
            precondition(status == kCMBlockBufferNoErr, "audio bytes: \(status)")
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: CMTimeValue(frameCount), timescale: 48_000),
            presentationTimeStamp: CMTime(value: pts, timescale: 48_000),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: frameCount, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        precondition(status == noErr, "audio sample: \(status)")
        return sample!
    }
}
