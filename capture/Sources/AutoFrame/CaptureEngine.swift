import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics
import AVFoundation

/// ScreenCaptureKit wrapper for the main display. Captures without the system
/// cursor (the renderer draws its own) and at a configurable minimum frame
/// interval, up to the display's actual refresh rate.
final class CaptureEngine: NSObject, SCStreamOutput, SCStreamDelegate {
    private let writer: Recorder
    private let fps: Int
    private let writeQueue = DispatchQueue(label: "com.sollama.autoframe.write")
    private var stream: SCStream?

    @MainActor var onError: ((String) -> Void)?

    init(writer: Recorder, fps: Int) {
        self.writer = writer
        self.fps = fps
        super.init()
    }

    func start(displayID: CGDirectDisplayID, pixelWidth: Int, pixelHeight: Int) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw RecordingError.screenCapture("The selected display is no longer available")
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])

        // Capture at the backing-store resolution (pixelWidth/Height from the
        // display mode), not CGDisplayPixelsWide, which is in points on Retina.
        let config = SCStreamConfiguration()
        config.width = max(2, pixelWidth & ~1)
        config.height = max(2, pixelHeight & ~1)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // Normalize wide-gamut displays before AVAssetWriter encodes the SDR file.
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = false
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.queueDepth = 8
        if #available(macOS 14.0, *) {
            config.captureResolution = .best
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: writeQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: writeQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream = stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        // Wait for buffers already submitted to the serial sample queue.
        await withCheckedContinuation { continuation in
            writeQueue.async { continuation.resume() }
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let attachments = attachmentsArray.first,
                  let statusRaw = attachments[SCStreamFrameInfo.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete else {
                return
            }
            writer.appendVideo(sampleBuffer)
        case .audio:
            writer.appendAudio(sampleBuffer)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in self?.onError?(message) }
    }

    // MARK: - Geometry helpers

    static func mainDisplayID() -> CGDirectDisplayID { CGMainDisplayID() }

    static func mainDisplaySnapshot() -> (displayID: CGDirectDisplayID, frame: CGRect, pixelWidth: Int, pixelHeight: Int) {
        let id = CGMainDisplayID()
        let frame = CGDisplayBounds(id)
        // CGDisplayPixelsWide/High report points on a scaled Retina mode; the
        // backing store (what the video should contain) is the mode's pixel size.
        let mode = CGDisplayCopyDisplayMode(id)
        let pw = max(2, (mode?.pixelWidth ?? CGDisplayPixelsWide(id)) & ~1)
        let ph = max(2, (mode?.pixelHeight ?? CGDisplayPixelsHigh(id)) & ~1)
        return (id, frame, pw, ph)
    }
}
