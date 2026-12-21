import AppKit
import SwiftUI
import XCTest

@testable import AutoFrame

/// Offline checks for the popover's model helpers and layout. Nothing is shown
/// on screen: SwiftUI is rendered into an offscreen bitmap via ImageRenderer.
@MainActor
final class PopoverTests: XCTestCase {
    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs { try? FileManager.default.removeItem(at: dir) }
        tempDirs = []
        super.tearDown()
    }

    // MARK: - Model helpers

    func testFormatElapsed() {
        XCTAssertEqual(RecordingModel.format(0), "0:00")
        XCTAssertEqual(RecordingModel.format(9.9), "0:09")
        XCTAssertEqual(RecordingModel.format(59.99), "0:59")
        XCTAssertEqual(RecordingModel.format(60), "1:00")
        XCTAssertEqual(RecordingModel.format(73.4), "1:13")
        XCTAssertEqual(RecordingModel.format(3599), "59:59")
        XCTAssertEqual(RecordingModel.format(3600), "1:00:00")
        XCTAssertEqual(RecordingModel.format(3723), "1:02:03")
        XCTAssertEqual(RecordingModel.format(-5), "0:00")
    }

    func testCodecPresentation() {
        let names = Recorder.Codec.allCases.map(\.shortName)
        XCTAssertEqual(names, ["HEVC", "H.264", "ProRes"])
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(RecordingModel.fpsOptions, [30, 60, 120])
        for codec in Recorder.Codec.allCases {
            XCTAssertFalse(codec.detail.isEmpty)
            XCTAssertTrue(codec.detail.contains("video.\(codec.fileExtension)"), codec.detail)
        }
    }

    func testRecentRecordingsAreNewestFirstAndSummarised() throws {
        let root = makeTempDir()
        let older = try makeRecording(in: root, name: "rec-20261220-100000",
                                      meta: ["version": 1, "duration": 7.5, "frameCount": 190, "codec": "hevc", "droppedFrames": 0])
        let newer = try makeRecording(in: root, name: "rec-20261221-093012",
                                      meta: ["version": 1, "duration": 25.0, "frameCount": 697, "codec": "h264", "droppedFrames": 0])
        // Not recordings: a non-rec file, a hidden folder and a plain file.
        try FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("rec-file.txt"))

        let recent = RecordingModel.loadRecent(in: root, limit: 3)
        XCTAssertEqual(recent.map(\.name), [newer.lastPathComponent, older.lastPathComponent])
        XCTAssertEqual(recent.first?.detail, "0:25 · 697 frames · h264")
        XCTAssertEqual(recent.last?.detail, "0:07 · 190 frames · hevc")
        XCTAssertEqual(recent.first?.url.resolvingSymlinksInPath(), newer.resolvingSymlinksInPath())

        XCTAssertEqual(RecordingModel.loadRecent(in: root, limit: 1).map(\.name), [newer.lastPathComponent])
        XCTAssertTrue(RecordingModel.loadRecent(in: root, limit: 0).isEmpty)
        XCTAssertTrue(RecordingModel.loadRecent(in: root.appendingPathComponent("missing"), limit: 3).isEmpty)
    }

    func testSummaryIsTolerantOfMissingOrPartialMeta() throws {
        let root = makeTempDir()
        let noMeta = root.appendingPathComponent("rec-20261219-100000")
        try FileManager.default.createDirectory(at: noMeta, withIntermediateDirectories: true)
        XCTAssertEqual(RecordingModel.summary(for: noMeta), "No meta.json")

        // What meta.json looks like while a recording is still in progress.
        let partial = try makeRecording(in: root, name: "rec-20261221-093014",
                                        meta: ["version": 1, "codec": "prores"])
        XCTAssertEqual(RecordingModel.summary(for: partial), "prores")

        let full = try makeRecording(in: root, name: "rec-20261221-093016",
                                     meta: ["version": 1, "duration": 12.25, "frameCount": 300,
                                            "codec": "h264", "droppedFrames": 4])
        XCTAssertEqual(RecordingModel.summary(for: full), "0:12 · 300 frames · h264 · 4 dropped")
    }

    // MARK: - Layout (offscreen, no window)

    func testPopoverFitsItsFixedWidthAndStaysCompact() throws {
        let model = RecordingModel()
        model.screenGranted = true
        model.axGranted = false
        let host = NSHostingController(rootView: PopoverView(model: model))
        let size = host.sizeThatFits(in: CGSize(width: 348, height: 2000))
        XCTAssertEqual(size.width, 348, accuracy: 1)
        XCTAssertGreaterThan(size.height, 300)
        XCTAssertLessThan(size.height, 700)
    }

    func testPopoverWithRecentsAndRecordingStateStillFits() throws {
        let model = RecordingModel()
        model.isRecording = true
        model.elapsed = 73.4
        model.recent = (0..<RecordingModel.recentLimit).map { index in
            RecentRecording(url: URL(fileURLWithPath: "/tmp/rec-\(index)"),
                            name: "rec-20261221-09301\(index)", detail: "0:25 · 697 frames · h264")
        }
        let host = NSHostingController(rootView: PopoverView(model: model))
        let size = host.sizeThatFits(in: CGSize(width: 348, height: 2000))
        XCTAssertEqual(size.width, 348, accuracy: 1)
        XCTAssertGreaterThan(size.height, 300)
        XCTAssertLessThan(size.height, 760)
    }

    /// Writes PNG snapshots only when AF_SNAPSHOT_DIR is set, e.g.
    /// `AF_SNAPSHOT_DIR=/tmp/af-shots swift test --package-path capture`.
    func testPopoverSnapshotWhenRequested() throws {
        guard let dir = ProcessInfo.processInfo.environment["AF_SNAPSHOT_DIR"], !dir.isEmpty else {
            throw XCTSkip("set AF_SNAPSHOT_DIR to write popover snapshots")
        }
        let model = RecordingModel()
        model.screenGranted = true
        model.axGranted = true
        model.recent = [
            RecentRecording(url: URL(fileURLWithPath: "/tmp/rec-20261221-093012"),
                            name: "rec-20261221-093012", detail: "0:25 · 697 frames · h264"),
            RecentRecording(url: URL(fileURLWithPath: "/tmp/rec-20261221-081500"),
                            name: "rec-20261221-081500", detail: "0:07 · 190 frames · hevc"),
        ]
        try writeSnapshot(model, name: "idle", scheme: .light, to: dir)
        try writeSnapshot(model, name: "idle-dark", scheme: .dark, to: dir)

        model.isRecording = true
        model.elapsed = 73.4
        model.screenGranted = false
        model.axGranted = false
        try writeSnapshot(model, name: "recording", scheme: .light, to: dir)
        try writeSnapshot(model, name: "recording-dark", scheme: .dark, to: dir)
    }

    private func writeSnapshot(_ model: RecordingModel, name: String, scheme: ColorScheme, to dir: String) throws {
        let backdrop: Color = scheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.13)
            : Color(red: 0.94, green: 0.94, blue: 0.96)
        let renderer = ImageRenderer(content: PopoverView(model: model)
            .environment(\.colorScheme, scheme)
            .background(backdrop))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = URL(fileURLWithPath: dir).appendingPathComponent("popover-\(name).png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
    }

    // MARK: - Helpers

    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("af-popover-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    private func makeRecording(in root: URL, name: String, meta: [String: Any]) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: dir.appendingPathComponent("meta.json"))
        return dir
    }
}
