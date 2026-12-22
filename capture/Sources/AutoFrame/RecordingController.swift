import Foundation
import AVFoundation
import CoreGraphics
import ApplicationServices
import QuartzCore

final class RecordingSession {
    let dir: URL
    let writer: Recorder
    let engine: CaptureEngine
    let logger: EventLogger
    let startClock: TimeInterval
    let metaURL: URL
    var meta: RecordingMeta

    init(dir: URL, writer: Recorder, engine: CaptureEngine, logger: EventLogger,
         startClock: TimeInterval, metaURL: URL, meta: RecordingMeta) {
        self.dir = dir
        self.writer = writer
        self.engine = engine
        self.logger = logger
        self.startClock = startClock
        self.metaURL = metaURL
        self.meta = meta
    }
}

/// Owns the recording lifecycle: folder layout, permissions, start/stop,
/// and writing meta.json. See docs/RECORDING-FORMAT.md for the layout.
final class RecordingController {
    private(set) var session: RecordingSession?
    var recordingsRootOverride: URL?
    var onUnexpectedStop: ((String) -> Void)?

    private static var promptedAccessibility = false

    static var defaultRecordingsRoot: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        return movies.appendingPathComponent("AutoFrame", isDirectory: true)
    }

    var recordingsRoot: URL { recordingsRootOverride ?? Self.defaultRecordingsRoot }
    var isRecording: Bool { session != nil }
    var elapsed: Double? { session.map { CACurrentMediaTime() - $0.startClock } }
    var currentDir: URL? { session?.dir }

    /// Start a capture of the main display. Throws with a user-facing message.
    @MainActor
    func start(fps: Int, codec: Recorder.Codec, bitrate: Int? = nil) async throws {
        guard session == nil else { throw RecordingError.screenCapture("Already recording") }

        // Both are no-ops when already granted. Screen Recording is required to
        // capture; Accessibility is only needed for click telemetry.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw RecordingError.screenCapture(
                """
                AutoFrame needs Screen Recording permission.

                1. Open System Settings → Privacy & Security → Screen & System Audio Recording.
                2. Enable AutoFrame (or Terminal, for command-line recording).
                3. Quit and reopen the application if macOS asks you to.
                4. Choose Start Recording again.

                No recording has been started.
                """
            )
        }
        if !AXIsProcessTrusted() && !Self.promptedAccessibility {
            Self.promptedAccessibility = true
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }

        let display = CaptureEngine.mainDisplaySnapshot()
        let snapshot = DisplaySnapshot(
            frameX: Double(display.frame.minX),
            frameY: Double(display.frame.minY),
            pointWidth: Double(display.frame.width),
            pointHeight: Double(display.frame.height),
            pixelWidth: display.pixelWidth,
            pixelHeight: display.pixelHeight,
            scale: Double(display.pixelWidth) / Double(max(display.frame.width, 1))
        )

        let fm = FileManager.default
        let stamp = Self.timestamp()
        var dir = recordingsRoot.appendingPathComponent("rec-\(stamp)", isDirectory: true)
        do {
            try fm.createDirectory(at: recordingsRoot, withIntermediateDirectories: true)

            if fm.fileExists(atPath: dir.path) {
                let suffix = UUID().uuidString.prefix(8)
                dir = recordingsRoot.appendingPathComponent("rec-\(stamp)-\(suffix)", isDirectory: true)
            }

            // Never reuse a recording folder: cleanup must not remove older footage.
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        } catch {
            throw RecordingError.writerSetup("Could not create recordings folder: \(error.localizedDescription)")
        }

        let videoURL = dir.appendingPathComponent("video.\(codec.fileExtension)")
        let bps = bitrate ?? Self.defaultBitrate(width: display.pixelWidth, height: display.pixelHeight, fps: fps)

        let writer: Recorder
        do {
            writer = try Recorder(outputURL: videoURL, codec: codec, width: display.pixelWidth,
                                  height: display.pixelHeight, fps: fps, bitrate: bps)
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }

        let eventsURL = dir.appendingPathComponent("events.jsonl")
        let logger = EventLogger(fileURL: eventsURL, displayFrame: display.frame,
                                 pixelWidth: display.pixelWidth, pixelHeight: display.pixelHeight)
        let engine = CaptureEngine(writer: writer, fps: fps)
        var startupError: String?
        engine.onError = { [weak self, weak engine] message in
            if let engine, self?.session?.engine === engine {
                self?.onUnexpectedStop?(message)
            } else {
                startupError = message
            }
        }

        let startClock = CACurrentMediaTime()
        do {
            try logger.start(at: startClock)
            try await engine.start(displayID: display.displayID,
                                   pixelWidth: display.pixelWidth,
                                   pixelHeight: display.pixelHeight)
            if let startupError { throw RecordingError.screenCapture(startupError) }
        } catch {
            engine.onError = nil
            await engine.stop()
            logger.stop()
            _ = await writer.finish()
            try? fm.removeItem(at: dir)
            if !CGPreflightScreenCaptureAccess() {
                throw RecordingError.screenCapture("Screen Recording permission is not granted. Open System Settings → Privacy & Security → Screen Recording, enable AutoFrame, then try again.")
            }
            throw RecordingError.screenCapture("Screen capture failed: \(error.localizedDescription)")
        }

        let metaURL = dir.appendingPathComponent("meta.json")
        let meta = RecordingMeta(
            fps: fps,
            codec: codec.rawValue,
            display: snapshot,
            startedAt: ISO8601DateFormatter().string(from: Date()),
            videoFile: videoURL.lastPathComponent,
            eventsFile: eventsURL.lastPathComponent,
            duration: nil,
            frameCount: nil,
            droppedFrames: nil,
            videoStartOffset: nil,
            clicksCaptured: logger.tapActive
        )
        let session = RecordingSession(dir: dir, writer: writer, engine: engine, logger: logger,
                                       startClock: startClock, metaURL: metaURL, meta: meta)
        do {
            try Self.writeMeta(meta, to: metaURL)
        } catch {
            engine.onError = nil
            await engine.stop()
            logger.stop()
            _ = await writer.finish()
            throw RecordingError.writerSetup(
                "Could not save recording metadata: \(error.localizedDescription). Files retained at \(dir.path)"
            )
        }

        self.session = session

    }

    /// Stop the active recording, finalize files + meta.json, return its folder.
    @discardableResult
    @MainActor
    func stop() async throws -> URL? {
        guard let s = session else { return nil }

        session = nil
        s.engine.onError = nil
        let endClock = CACurrentMediaTime()

        await s.engine.stop()
        let telemetryError = s.logger.stop()
        let result = await s.writer.finish(endHostTime: endClock)

        s.meta.duration = s.writer.writtenDuration
        s.meta.frameCount = s.writer.frameCount
        s.meta.droppedFrames = s.writer.droppedFrames
        if let startSeconds = s.writer.sessionStartHostSeconds {
            s.meta.videoStartOffset = startSeconds - s.startClock
        }
        var failures: [String] = []

        if case .failure(let error) = result {
            failures.append("Video: \(error.localizedDescription)")
        }

        if let error = telemetryError {
            failures.append("Events: \(error.localizedDescription)")
        }

        do {
            try Self.writeMeta(s.meta, to: s.metaURL)
        } catch {
            failures.append("Metadata: \(error.localizedDescription)")
        }

        guard failures.isEmpty else {
            throw RecordingError.writerSetup(
                failures.joined(separator: "\n") + "\nFiles retained at \(s.dir.path)"
            )
        }

        return s.dir
    }

    // MARK: - Helpers

    /// 1080p60 is about 25 Mbps at this rate; scales up for 4K/5K and 120 fps.
    static func defaultBitrate(width: Int, height: Int, fps: Int) -> Int {
        let raw = Double(width) * Double(height) * Double(max(fps, 1)) * 0.10
        return max(20_000_000, min(300_000_000, Int(raw)))
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    private static func writeMeta(_ meta: RecordingMeta, to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(meta)
        try data.write(to: url, options: .atomic)
    }
}
