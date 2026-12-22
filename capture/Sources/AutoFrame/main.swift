import AppKit
import Foundation

// MARK: - Headless CLI mode (same capture engine, no UI — handy for testing)

private func runHeadless(_ args: [String]) -> Never {
    func value(for flag: String) -> String? {
        if let i = args.firstIndex(of: flag), i + 1 < args.count { return args[i + 1] }
        return nil
    }

    let seconds = max(0.1, Double(value(for: "--seconds") ?? "5") ?? 5)
    let fps = Int(value(for: "--fps") ?? "60") ?? 60
    let codec = Recorder.Codec(rawValue: value(for: "--codec") ?? "hevc") ?? .hevc
    let controller = RecordingController()
    controller.onUnexpectedStop = { message in
        Task {
            _ = try? await controller.stop()
            FileHandle.standardError.write(Data("AutoFrame: capture stopped unexpectedly: \(message)\n".utf8))
            exit(1)
        }
    }
    if let out = value(for: "--out") {
        controller.recordingsRootOverride = URL(fileURLWithPath: out, isDirectory: true)
    }

    Task {
        do {
            try await controller.start(fps: fps, codec: codec)
            print("AutoFrame: recording \(fps) fps \(codec.rawValue) for \(seconds)s…")
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let dir = try await controller.stop() else {
                throw RecordingError.writerSetup("No active recording was available to finish.")
            }
            print("AutoFrame: saved to \(dir.path)")
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("AutoFrame: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    // Run the main run loop (not dispatchMain) so the CGEventTap on the main
    // run loop actually delivers clicks/scrolls in headless captures too.
    RunLoop.main.run(until: .distantFuture)
    exit(0)
}

private let helpText = """
AutoFrame — auto-zoom screen recorder (macOS)

Menu bar app:
    Build with scripts/bundle-app.sh, then open dist/AutoFrame.app
    Click the menu-bar icon for the recording panel (frame rate, codec, permissions,
    recent recordings); start/stop with the button or ⌘⇧R. Right-click the icon to quit.
    Recordings land in ~/Movies/AutoFrame.

Headless capture (same engine, no UI):
    AutoFrame --seconds 8 --fps 120 --codec hevc --out ~/Movies/AutoFrame

Options:
    --seconds <s>     recording length (default 5)
    --fps <n>         minimum frame interval target: 30, 60 or 120 (default 60)
    --codec <name>    hevc | h264 | prores (default hevc)
    --out <dir>       recordings root (default ~/Movies/AutoFrame)

Render with auto-zoom:
    python3 -m autoframe_render <recording-dir> -o out.mp4
"""

let arguments = CommandLine.arguments
if arguments.contains("--help") || arguments.contains("-h") {
    print(helpText)
    exit(0)
}
if arguments.contains("--headless") || arguments.contains("--seconds") {
    runHeadless(arguments)
}

// Top-level code runs on the main thread but is not MainActor-isolated in
// Swift 5 mode; the delegate is. `app.run()` never returns, so the delegate
// stays alive for the lifetime of the process.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
