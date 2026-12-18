import Foundation
import CoreGraphics
import ApplicationServices
import QuartzCore

// C callback has to be a free function (no captures) or Swift can't convert it.
private func autoframeTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon = refcon {
        let logger = Unmanaged<EventLogger>.fromOpaque(refcon).takeUnretainedValue()
        logger.handleTap(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}

/// Writes events.jsonl at ~60 Hz: cursor samples plus clicks/scrolls.
/// No keystrokes are ever recorded — only pointer telemetry.
final class EventLogger {
    private let fileURL: URL
    private let displayFrame: CGRect
    private let pixelWidth: Double
    private let pixelHeight: Double
    private let lock = NSLock()

    private var handle: FileHandle?
    private var startClock: TimeInterval = 0
    private var timer: DispatchSourceTimer?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var lastX = Double.nan
    private var lastY = Double.nan
    private var lastLogTime = -1.0

    private(set) var tapActive = false

    init(fileURL: URL, displayFrame: CGRect, pixelWidth: Int, pixelHeight: Int) {
        self.fileURL = fileURL
        self.displayFrame = displayFrame
        self.pixelWidth = Double(pixelWidth)
        self.pixelHeight = Double(pixelHeight)
    }

    func start(at hostTime: TimeInterval) {
        startClock = hostTime
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        handle = try? FileHandle(forWritingTo: fileURL)
        startCursorTimer()
        startEventTap()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        eventTap = nil
        lock.lock()
        try? handle?.close()
        handle = nil
        lock.unlock()
    }

    // MARK: - Cursor samples

    private func startCursorTimer() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        t.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.sampleCursor() }
        t.resume()
        timer = t
    }

    private func sampleCursor() {
        // CGEvent(source: nil) reports the live cursor in global points, top-left origin.
        let p = CGEvent(source: nil)?.location ?? .zero
        let now = CACurrentMediaTime() - startClock
        let (x, y) = toPixel(p)
        lock.lock()
        let moved = x != lastX || y != lastY
        let stale = now - lastLogTime >= 0.25
        lock.unlock()
        guard moved || stale else { return }
        lock.lock()
        lastX = x
        lastY = y
        lastLogTime = now
        lock.unlock()
        write(type: "move", t: now, x: x, y: y)
    }

    // MARK: - Clicks / scroll

    private func startEventTap() {
        let types: [CGEventType] = [
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .scrollWheel, .leftMouseDragged, .rightMouseDragged,
        ]
        var mask: CGEventMask = 0
        for type in types { mask |= CGEventMask(1) << CGEventMask(type.rawValue) }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: autoframeTapCallback,
            userInfo: userInfo
        ) else {
            tapActive = false
            return
        }
        eventTap = tap
        tapActive = true
        if let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    fileprivate func handleTap(type: CGEventType, event: CGEvent) {
        let p = event.location
        // Tap delivery is sub-millisecond; wall clock keeps us on the same timebase as cursor samples.
        let now = CACurrentMediaTime() - startClock
        let (x, y) = toPixel(p)
        switch type {
        case .leftMouseDown:
            write(type: "click", t: now, x: x, y: y)
        case .rightMouseDown:
            write(type: "rclick", t: now, x: x, y: y)
        case .scrollWheel:
            write(type: "scroll", t: now, x: x, y: y)
        default:
            break
        }
    }

    // MARK: - Encoding

    private func toPixel(_ p: CGPoint) -> (Double, Double) {
        let nx = Double(p.x - displayFrame.minX) / Double(max(displayFrame.width, 1))
        let ny = Double(p.y - displayFrame.minY) / Double(max(displayFrame.height, 1))
        let cx = min(max(nx, 0.0), 1.0)
        let cy = min(max(ny, 0.0), 1.0)
        return (cx * pixelWidth, cy * pixelHeight)
    }

    private func write(type: String, t: Double, x: Double, y: Double) {
        let line = String(format: "{\"t\":%.4f,\"type\":\"%@\",\"x\":%.1f,\"y\":%.1f}\n", t, type, x, y)
        guard let data = line.data(using: .utf8) else { return }
        lock.lock()
        try? handle?.write(contentsOf: data)
        lock.unlock()
    }
}
