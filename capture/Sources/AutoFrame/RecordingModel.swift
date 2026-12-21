import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// A finished recording shown in the popover's "Recent recordings" list.
struct RecentRecording: Identifiable, Equatable {
    let url: URL
    let name: String
    let detail: String

    var id: String { url.path }
}

extension Recorder.Codec {
    var shortName: String {
        switch self {
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        case .prores: return "ProRes"
        }
    }

    /// One-line description shown under the codec picker.
    var detail: String {
        switch self {
        case .hevc: return "Small files, 10-bit friendly — saved as video.mp4"
        case .h264: return "Plays everywhere — saved as video.mp4"
        case .prores: return "Editing codec, very large files — saved as video.mov"
        }
    }
}

/// State + actions behind the menu-bar popover. All capture work still goes
/// through `RecordingController`; this type only exposes it to SwiftUI and
/// keeps the bits that can be checked without a screen (formatting, recent
/// list) as pure helpers.
@MainActor
final class RecordingModel: ObservableObject {
    static let fpsOptions = [30, 60, 120]
    static let recentLimit = 3

    @Published var isRecording = false
    @Published var elapsed: TimeInterval = 0
    @Published var busy = false
    @Published var fps = 60
    @Published var codec: Recorder.Codec = .hevc
    @Published var screenGranted = false
    @Published var axGranted = false
    @Published var recent: [RecentRecording] = []

    let controller: RecordingController

    /// Replaced in tests so no modal alert can appear on screen.
    var presentAlert: ((String, String) -> Void)?

    init(controller: RecordingController = RecordingController()) {
        self.controller = controller
        controller.onUnexpectedStop = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.stop(revealInFinder: true)
                self.alert(title: "Recording stopped unexpectedly", message: message)
            }
        }
    }

    // MARK: - Derived state

    var formattedElapsed: String { Self.format(elapsed) }

    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: - Refreshing

    /// Called every 0.25 s by the app delegate and by the status-bar timer text.
    func tick() {
        let recording = controller.isRecording
        if isRecording != recording { isRecording = recording }
        if recording { elapsed = controller.elapsed ?? elapsed }
    }

    func refreshForOpen() {
        refreshPermissions()
        refreshRecent()
        tick()
    }

    func refreshPermissions() {
        screenGranted = CGPreflightScreenCaptureAccess()
        axGranted = AXIsProcessTrusted()
    }

    func refreshRecent() {
        recent = Self.loadRecent(in: controller.recordingsRoot, limit: Self.recentLimit)
    }

    // MARK: - Actions

    func toggle() {
        if controller.isRecording {
            Task { @MainActor in await self.stop() }
        } else {
            Task { @MainActor in await self.start() }
        }
    }

    func start() async {
        guard !busy, !controller.isRecording else { return }
        busy = true
        defer { busy = false }
        do {
            try await controller.start(fps: fps, codec: codec)
            isRecording = true
            elapsed = 0
        } catch {
            alert(title: "Couldn't start recording", message: error.localizedDescription)
        }
    }

    /// Finalizes the recording and reveals its folder. Returns true when the
    /// session was written successfully (or there was nothing to stop).
    @discardableResult
    func stop(revealInFinder: Bool = true) async -> Bool {
        guard controller.isRecording else {
            isRecording = false
            return true
        }
        guard !busy else { return false }
        busy = true
        defer {
            busy = false
            tick()
        }
        do {
            let dir = try await controller.stop()
            isRecording = false
            elapsed = 0
            refreshRecent()
            if revealInFinder, let dir { reveal(dir) }
            return true
        } catch {
            isRecording = false
            refreshRecent()
            alert(title: "Recording could not be finalized", message: error.localizedDescription)
            return false
        }
    }

    func openRecordingsFolder() {
        let root = controller.recordingsRoot
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(root)
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func quit() {
        guard controller.isRecording else {
            NSApp.terminate(nil)
            return
        }
        Task { @MainActor in
            if await self.stop(revealInFinder: false) {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - Alerts

    private func alert(title: String, message: String) {
        if let presentAlert {
            presentAlert(title, message)
            return
        }
        Self.presentModalAlert(title, message)
    }

    static func presentModalAlert(_ title: String, _ message: String) {
        activateApp()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    static func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Recent recordings (pure helpers)

    /// Newest first. Recordings are named `rec-YYYYMMDD-HHmmss`, so the folder
    /// name sorts chronologically; anything that is not a `rec-*` directory is ignored.
    static func loadRecent(in root: URL, limit: Int) -> [RecentRecording] {
        guard limit > 0,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return [] }

        let recordings = entries.filter { url in
            guard url.lastPathComponent.hasPrefix("rec-") else { return false }
            return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        .sorted { $0.lastPathComponent > $1.lastPathComponent }

        return recordings.prefix(limit).map { url in
            RecentRecording(url: url, name: url.lastPathComponent, detail: summary(for: url))
        }
    }

    /// "0:25 · 697 frames · h264" from meta.json; tolerant of an in-progress
    /// or missing file.
    static func summary(for dir: URL) -> String {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "No meta.json"
        }
        var parts: [String] = []
        if let duration = meta["duration"] as? Double, duration > 0 {
            parts.append(format(duration))
        }
        if let frames = meta["frameCount"] as? Int, frames > 0 {
            parts.append("\(frames) frames")
        }
        if let codec = meta["codec"] as? String, !codec.isEmpty {
            parts.append(codec)
        }
        if let dropped = meta["droppedFrames"] as? Int, dropped > 0 {
            parts.append("\(dropped) dropped")
        }
        return parts.isEmpty ? "No frames recorded" : parts.joined(separator: " · ")
    }
}
