import AppKit
import SwiftUI

/// Manages the single reusable Settings window.
/// The window is created lazily on first show() and reused on subsequent calls.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let appState: AppState
    private let updates: UpdateController
    private var centeredOnce = false
    private var fitScheduled = false

    init(appState: AppState, updates: UpdateController) {
        self.appState = appState
        self.updates = updates
        super.init(window: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show() {
        if window == nil { buildWindow() }
        // Showing an already-key window does not produce windowDidBecomeKey again.
        appState.refreshNotificationAccess()
        if !centeredOnce {
            window?.center()
            centeredOnce = true
        }
        fitToScreen()
        window?.makeKeyAndOrderFront(nil)
        // Bring the accessory app forward without switching to .regular policy.
        NSApp.activate()
    }

    private func buildWindow() {
        // A native NSTabViewController in .toolbar mode draws the System-Settings-style
        // tab bar (icon over label) across the title bar. Each tab is a SwiftUI view
        // hosted inside it. All tabs share the window's bounded, scrollable viewport.
        let tabs = SettingsTabController(appState: appState, updates: updates)
        let win = NSWindow(contentViewController: tabs)
        win.title = "Bluetooth Control Settings"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.contentMinSize = NSSize(width: 440, height: 260)
        win.setContentSize(NSSize(width: 480, height: 540))
        // Critical: prevents a crash when reopening after close.
        win.isReleasedWhenClosed = false
        win.delegate = self
        self.window = win
    }

    private func fitToScreen() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        var visible = screen.visibleFrame
        // Opt-in visual verification, without changing the user's display configuration.
        if let raw = ProcessInfo.processInfo.environment["BTGATE_SETTINGS_MAX_HEIGHT"],
           let height = Double(raw), height.isFinite, height >= 350, height < visible.height {
            visible.origin.y = visible.maxY - height
            visible.size.height = height
        }
        let fitted = SettingsWindowLayout.fittedFrame(window.frame, visible: visible)
        if fitted != window.frame { window.setFrame(fitted, display: true) }
    }

    private func scheduleFitToScreen() {
        guard !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fitScheduled = false
            self.fitToScreen()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        appState.refreshLoginItem()
        appState.refreshNotificationAccess()
    }
    func windowDidResize(_ notification: Notification) { scheduleFitToScreen() }
    func windowDidChangeScreen(_ notification: Notification) { scheduleFitToScreen() }
}
