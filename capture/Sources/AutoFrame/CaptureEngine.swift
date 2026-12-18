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

    var onError: ((String) -> Void)?

    init(writer: Recorder, fps: Int) {
        self.writer = writer
        self.fps = fps
        super.init()
    }

    func start(displayID: CGDirectDisplayID) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw RecordingError.screenCapture("No display available to capture")
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])

        let config = SCStreamConfiguration()
        config.width = max(2, CGDisplayPixelsWide(displayID) & ~1)
        config.height = max(2, CGDisplayPixelsHigh(displayID) & ~1)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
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
        onError?(error.localizedDescription)
    }

    // MARK: - Geometry helpers

    static func mainDisplayID() -> CGDirectDisplayID { CGMainDisplayID() }

    static func mainDisplaySnapshot() -> (displayID: CGDirectDisplayID, frame: CGRect, pixelWidth: Int, pixelHeight: Int) {
        let id = CGMainDisplayID()
        let frame = CGDisplayBounds(id)
        let pw = max(2, CGDisplayPixelsWide(id) & ~1)
        let ph = max(2, CGDisplayPixelsHigh(id) & ~1)
        return (id, frame, pw, ph)
    }
}
