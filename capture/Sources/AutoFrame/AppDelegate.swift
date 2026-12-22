import AppKit
import SwiftUI

/// Menu-bar presence: a status item that opens the SwiftUI popover on click
/// (right-click still gives a small menu with Quit) plus the ⌘⇧R hotkey.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    // Created on the main thread in applicationDidFinishLaunching: RecordingModel is @MainActor.
    private var model: RecordingModel!
    private var popover: NSPopover!
    private var statusTimer: Timer?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = RecordingModel()
        popover = makePopover()
        setupStatusItem()
        installHotKey()
        NotificationCenter.default.addObserver(
            self, selector: #selector(appBecameActive),
            name: NSApplication.didBecomeActiveNotification, object: nil)
        // Drives the status-bar timer; the popover observes the model directly.
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func appBecameActive() {
        // Coming back from System Settings: pick up permission changes + new files.
        model.refreshForOpen()
    }

    private func refresh() {
        model.tick()
        updateStatusItem()
    }

    // MARK: - Status item + popover

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "AutoFrame")
        button.imagePosition = .imageLeading
        button.toolTip = "AutoFrame — auto-zoom screen recorder"
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func makePopover() -> NSPopover {
        let host = NSHostingController(rootView: PopoverView(model: model))
        host.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = host
        return popover
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        if model.isRecording {
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
            button.title = " " + model.formattedElapsed
            button.contentTintColor = .systemRed
        } else {
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "AutoFrame")
            button.title = ""
            button.contentTintColor = nil
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        model.refreshForOpen()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        RecordingModel.activateApp()
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Right-click: a tiny menu that keeps the familiar Quit item.
    private func showContextMenu() {
        let menu = NSMenu()
        let status = NSMenuItem(
            title: model.isRecording ? "Recording \(model.formattedElapsed)" : "AutoFrame — idle",
            action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        menu.autoenablesItems = false
        let quit = NSMenuItem(title: "Quit AutoFrame", action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        quit.isEnabled = !model.busy
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func quitFromMenu() {
        model.quit()
    }

    // MARK: - Hotkey

    private func installHotKey() {
        // ⌘⇧R. Global monitoring needs Accessibility; the popover button always works.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Ignore key repeat: holding ⌘⇧R must not start and immediately stop.
            if event.keyCode == 15, !event.isARepeat, event.modifierFlags.contains([.command, .shift]) {
                DispatchQueue.main.async { self?.model.toggle() }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 15, !event.isARepeat, event.modifierFlags.contains([.command, .shift]) {
                self?.model.toggle()
                return nil
            }
            return event
        }
    }
}
