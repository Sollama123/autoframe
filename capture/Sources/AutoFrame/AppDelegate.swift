import AppKit
import ApplicationServices
import CoreGraphics

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var controller = RecordingController()
    private var fps = 60
    private var codec: Recorder.Codec = .hevc
    private var statusTimer: Timer?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var busy = false
    private var fpsItems: [Int: NSMenuItem] = [:]
    private var codecItems: [Recorder.Codec: NSMenuItem] = [:]
    private var toggleItem: NSMenuItem!
    private var statusLineItem: NSMenuItem!
    private let fpsOptions = [30, 60, 120]

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.onUnexpectedStop = { [weak self] message in
            DispatchQueue.main.async { self?.recordingEnded(unexpected: message) }
        }
        setupStatusItem()
        setupMenu()
        installHotKey()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        tick()
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusTimer?.invalidate()
    }

    // MARK: - Status item + menu

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "AutoFrame")
            button.imagePosition = .imageLeading
            button.toolTip = "AutoFrame — auto-zoom screen recorder"
        }
    }

    private func setupMenu() {
        let menu = NSMenu()

        statusLineItem = NSMenuItem(title: "Idle", action: nil, keyEquivalent: "")
        statusLineItem.isEnabled = false
        menu.addItem(statusLineItem)
        menu.addItem(.separator())

        toggleItem = NSMenuItem(title: "Start Recording", action: #selector(toggleRecording), keyEquivalent: "r")
        toggleItem.keyEquivalentModifierMask = [.command, .shift]
        toggleItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())

        let fpsRoot = NSMenuItem(title: "Frame Rate", action: nil, keyEquivalent: "")
        let fpsMenu = NSMenu()
        for value in fpsOptions {
            let item = NSMenuItem(title: "\(value) fps", action: #selector(selectFPS(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            fpsMenu.addItem(item)
            fpsItems[value] = item
        }
        fpsRoot.submenu = fpsMenu
        menu.addItem(fpsRoot)

        let codecRoot = NSMenuItem(title: "Codec", action: nil, keyEquivalent: "")
        let codecMenu = NSMenu()
        for c in Recorder.Codec.allCases {
            let item = NSMenuItem(title: c.displayName, action: #selector(selectCodec(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.rawValue
            codecMenu.addItem(item)
            codecItems[c] = item
        }
        codecRoot.submenu = codecMenu
        menu.addItem(codecRoot)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Recordings Folder", action: #selector(openRecordingsFolder), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let permItem = NSMenuItem(title: "Screen Recording Permissions…", action: #selector(openScreenRecordingPermissions), keyEquivalent: "")
        permItem.target = self
        menu.addItem(permItem)

        let axItem = NSMenuItem(title: "Accessibility Permissions (click tracking)…", action: #selector(openAccessibilityPermissions), keyEquivalent: "")
        axItem.target = self
        menu.addItem(axItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit AutoFrame", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        refreshMenu()
    }

    private func refreshMenu() {
        for (value, item) in fpsItems { item.state = value == fps ? .on : .off }
        for (c, item) in codecItems { item.state = c == codec ? .on : .off }
        toggleItem.title = controller.isRecording ? "Stop Recording" : "Start Recording"
        toggleItem.isEnabled = !busy
        if controller.isRecording, let elapsed = controller.elapsed {
            statusLineItem.title = "Recording  \(Self.format(elapsed))  ·  \(fps) fps  ·  \(codec.rawValue)"
        } else {
            statusLineItem.title = "Idle  ·  \(fps) fps  ·  \(codec.rawValue)  ·  ⌘⇧R to toggle"
        }
    }

    private func tick() {
        guard let button = statusItem.button else { return }
        if controller.isRecording, let elapsed = controller.elapsed {
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
            button.title = " " + Self.format(elapsed)
        } else {
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "AutoFrame")
            button.title = ""
        }
        refreshMenu()
    }

    // MARK: - Hotkey

    private func installHotKey() {
        // ⌘⇧R. Global monitoring needs Accessibility; without it the menu still works.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Ignore key repeat: holding ⌘⇧R must not start and immediately stop.
            if event.keyCode == 15, !event.isARepeat, event.modifierFlags.contains([.command, .shift]) {
                DispatchQueue.main.async { self?.toggleRecording() }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 15, !event.isARepeat, event.modifierFlags.contains([.command, .shift]) {
                self?.toggleRecording()
                return nil
            }
            return event
        }
    }

    // MARK: - Actions

    @objc private func toggleRecording() {
        guard !busy else { return }
        if controller.isRecording {
            Task { @MainActor in await self.stopRecording() }
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        busy = true
        refreshMenu()
        let requestedFPS = fps
        let requestedCodec = codec
        Task { @MainActor in
            do {
                try await controller.start(fps: requestedFPS, codec: requestedCodec)
            } catch {
                NSSound.beep()
                self.showAlert(title: "Couldn't start recording", message: error.localizedDescription)
            }
            self.busy = false
            self.refreshMenu()
        }
    }

    @MainActor
    private func stopRecording() async {
        busy = true
        refreshMenu()
        defer {
            busy = false
            refreshMenu()
        }

        do {
            if let dir = try await controller.stop() {
                NSWorkspace.shared.activateFileViewerSelecting([dir])
            }
        } catch {
            NSSound.beep()
            showAlert(
                title: "Recording could not be finalized",
                message: error.localizedDescription
            )
        }
    }

    private func recordingEnded(unexpected message: String) {
        guard controller.isRecording else { return }
        Task { @MainActor in
            _ = await self.stopRecording()
            self.showAlert(title: "Recording stopped unexpectedly", message: message)
        }
    }

    @objc private func selectFPS(_ sender: NSMenuItem) {
        guard !controller.isRecording, let value = sender.representedObject as? Int else { return }
        fps = value
        refreshMenu()
    }

    @objc private func selectCodec(_ sender: NSMenuItem) {
        guard !controller.isRecording, let raw = sender.representedObject as? String,
              let selected = Recorder.Codec(rawValue: raw) else { return }
        codec = selected
        refreshMenu()
    }

    @objc private func openRecordingsFolder() {
        let root = controller.recordingsRoot
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(root)
    }

    @objc private func openScreenRecordingPermissions() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openAccessibilityPermissions() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() {
        guard !busy else { return }

        if controller.isRecording {
            busy = true
            refreshMenu()

            Task { @MainActor in
                do {
                    _ = try await self.controller.stop()
                    NSApp.terminate(nil)
                } catch {
                    self.busy = false
                    self.refreshMenu()
                    self.showAlert(
                        title: "Recording could not be finalized",
                        message: error.localizedDescription
                    )
                }
            }
        } else {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Misc

    private func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
