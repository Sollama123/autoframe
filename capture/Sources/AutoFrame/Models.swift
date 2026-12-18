import Foundation
import CoreGraphics

/// Display geometry at record start, kept so the renderer never has to guess
/// about Retina scaling or multi-monitor offsets.
struct DisplaySnapshot: Codable {
    let frameX: Double
    let frameY: Double
    let pointWidth: Double
    let pointHeight: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: Double
}

struct RecordingMeta: Codable {
    var version = 1
    let fps: Int
    let codec: String
    let display: DisplaySnapshot
    let startedAt: String
    let videoFile: String
    let eventsFile: String
    var duration: Double?
    var frameCount: Int?
    var droppedFrames: Int?
    /// First video frame PTS minus the wall clock that event timestamps start from.
    /// Events are shifted by this when read, so t=0 is the first decoded frame.
    var videoStartOffset: Double?
    var clicksCaptured: Bool?
}

enum RecordingError: LocalizedError {
    case writerSetup(String)
    case screenCapture(String)

    var errorDescription: String? {
        switch self {
        case .writerSetup(let m), .screenCapture(let m): return m
        }
    }
}
