import AppKit

// Single instance: if another copy of this bundle id is already running, exit before any
// object is created, so we never end up with two menu-bar icons (or half-built state).
let me = NSRunningApplication.current
if let bundleID = me.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
       .contains(where: { $0.processIdentifier != me.processIdentifier }) {
    log.notice("Another instance already running; exiting")
    exit(0)
}

// Menu-bar agent (LSUIElement). Explicit NSApplication setup so we fully own the
// main run loop — IOBluetooth delivers its notifications there.
let app = NSApplication.shared
MainActor.assumeIsolated {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar app menu
    app.run()
}
