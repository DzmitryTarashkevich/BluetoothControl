import AppKit
import SwiftUI
import Testing
@testable import BluetoothControl

@MainActor
struct SettingsLayoutTests {
    @Test func largeWindowFitsSmallVisibleArea() {
        let rect = SettingsWindowLayout.fittedFrame(
            NSRect(x: 100, y: 100, width: 500, height: 700),
            visible: NSRect(x: 0, y: 60, width: 1024, height: 540))
        #expect(rect == NSRect(x: 100, y: 60, width: 500, height: 540))
    }

    @Test func wideWindowCannotExtendPastNarrowScreen() {
        let rect = SettingsWindowLayout.fittedFrame(
            NSRect(x: 100, y: -100, width: 2000, height: 800),
            visible: NSRect(x: 0, y: 24, width: 800, height: 576))
        #expect(rect == NSRect(x: 0, y: 24, width: 800, height: 576))
    }

    @Test func screenChangesUsePointsAndRespectNegativeOrigins() {
        let rect = SettingsWindowLayout.fittedFrame(
            NSRect(x: 100, y: 100, width: 500, height: 600),
            visible: NSRect(x: -1440, y: -100, width: 1440, height: 850))
        #expect(rect == NSRect(x: -500, y: 100, width: 500, height: 600))
        #expect(SettingsWindowLayout.fittedFrame(rect, visible: NSRect(x: -1440, y: -100, width: 1440, height: 850)) == rect)
    }

    @Test func hostingSurfaceClipsOverflowAtTabBoundary() {
        let host = SettingsContentHost(rootView: Color.red.offset(y: -50))
        host.loadViewIfNeeded()
        #expect(host.view.clipsToBounds)
        #expect(!host.sizingOptions.contains(.minSize))
    }
}
