import AppKit
import Foundation

// MARK: - Headless CLI mode (same capture engine, no UI — handy for testing)

private func runHeadless(_ args: [String]) -> Never {
    func fail(_ message: String, status: Int32 = 1) -> Never {
        FileHandle.standardError.write(Data("AutoFrame: \(message)\n".utf8))
        exit(status)
    }

    var values: [String: String] = [:]
    var arguments = args.makeIterator()
    while let flag = arguments.next() {
        if flag == "--headless" { continue }
        guard ["--seconds", "--fps", "--codec", "--out"].contains(flag) else {
            fail("Unknown argument \(flag). Use --help for options.", status: 2)
        }
        guard let value = arguments.next(), !value.hasPrefix("--"), !value.isEmpty else {
            fail("\(flag) requires a value.", status: 2)
        }
        values[flag] = value
    }
    guard let seconds = Double(values["--seconds"] ?? "5"), seconds > 0,
          let nanoseconds = UInt64(exactly: (seconds * 1_000_000_000).rounded(.up)) else {
        fail("--seconds must be a positive, finite recording length.", status: 2)
    }
    guard let fps = Int(values["--fps"] ?? "60"), fps > 0, fps <= Int32.max else {
        fail("--fps must be a positive integer in the supported range.", status: 2)
    }
    guard let codec = Recorder.Codec(rawValue: values["--codec"] ?? "hevc") else {
        fail("--codec must be hevc, h264 or prores.", status: 2)
    }

    Task { @MainActor in
        let controller = RecordingController()
        if let out = values["--out"] {
            controller.recordingsRootOverride = URL(fileURLWithPath: out, isDirectory: true)
        }
        do {
            try await controller.start(fps: fps, codec: codec)
            print("AutoFrame: recording \(fps) fps \(codec.rawValue) for \(seconds)s…")
            let deadline = Task { try await Task.sleep(nanoseconds: nanoseconds) }
            var unexpectedError: String?
            controller.onUnexpectedStop = { message in
                unexpectedError = message
                deadline.cancel()
            }
            _ = await deadline.result
            guard let dir = try await controller.stop() else {
                throw RecordingError.writerSetup("No active recording was available to finish.")
            }
            if let unexpectedError {
                fail("Capture stopped unexpectedly: \(unexpectedError)\nFiles retained at \(dir.path)")
            }
            print("AutoFrame: saved to \(dir.path)")
            exit(0)
        } catch {
            fail(error.localizedDescription)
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
if arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) {
    runHeadless(Array(arguments.dropFirst()))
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
