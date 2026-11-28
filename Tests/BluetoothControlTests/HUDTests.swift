import AppKit
import Testing
@testable import BluetoothControl

@MainActor
struct HUDTests {
    @Test func wakeWarningWaitsForPointerAfterThreeSecondDeadline() async throws {
        let manager = HUDManager()
        let hud = manager.begin(key: "hover", symbolName: "hand.tap", deviceName: "Automatic connections after wake are paused.", intent: .wakePaused)
        manager.complete(key: "hover", success: true)
        hud.setHovered(true)
        try await Task.sleep(for: .milliseconds(3300))
        #expect(hud.panel.isVisible && hud.panel.alphaValue > 0.9)
        hud.setHovered(false)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!hud.panel.isVisible)
    }
    @Test func leavingEarlyStillDismissesWarningAfterDeadline() async throws {
        let manager = HUDManager()
        let hud = manager.begin(key: "early", symbolName: "hand.tap", deviceName: "Warning", intent: .wakePaused)
        manager.complete(key: "early", success: true)
        hud.setHovered(true)
        hud.setHovered(false)
        try await Task.sleep(for: .milliseconds(3700))
        #expect(!hud.panel.isVisible)
    }
    @Test func wakeWarningRemainsVisibleLongEnoughToRead() async throws {
        let manager = HUDManager()
        let hud = manager.begin(key: "wake", symbolName: "hand.tap", deviceName: "Wake connections", intent: .wakePaused)
        manager.complete(key: "wake", success: true)
        try await Task.sleep(for: .seconds(2))
        #expect(hud.panel.isVisible)
        #expect(hud.panel.alphaValue > 0.9)
        hud.panel.orderOut(nil)
    }
    @Test func popupAvoidsOpenMenuButKeepsNormalPositionWhenClear() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let menu = NSRect(x: 692, y: 330, width: 308, height: 470)
        let normal = HUDManager.popupFrame(screen: screen, avoiding: nil)
        let shifted = HUDManager.popupFrame(screen: screen, avoiding: menu)
        #expect(!shifted.intersects(menu))
        #expect(normal.intersects(menu))
        #expect(screen.contains(shifted))
        let narrowScreen = NSRect(x: 0, y: 0, width: 400, height: 800)
        let narrowMenu = NSRect(x: 92, y: 330, width: 308, height: 470)
        let below = HUDManager.popupFrame(screen: narrowScreen, avoiding: narrowMenu)
        #expect(!below.intersects(narrowMenu))
        #expect(narrowScreen.contains(below))
    }
    @Test func newAndRestartedHUDsStackWithoutOverlap() async throws {
        let manager = HUDManager()
        let first = manager.begin(key: "first", symbolName: "circle", deviceName: "First", intent: .connect)
        let second = manager.begin(key: "second", symbolName: "circle", deviceName: "Second", intent: .connect)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        #expect(second.panel.frame.maxY == screen.visibleFrame.maxY - 12)
        try await Task.sleep(for: .milliseconds(400))
        #expect(first.panel.frame.maxY <= second.panel.frame.minY)
        manager.begin(key: "first", symbolName: "circle", deviceName: "First", intent: .connect)
        try await Task.sleep(for: .milliseconds(400))
        #expect(second.panel.frame.maxY <= first.panel.frame.minY)
        first.panel.orderOut(nil)
        second.panel.orderOut(nil)
    }

    @Test func restartingDuringFadeDoesNotDismissNewPresentation() async throws {
        let manager = HUDManager()
        let hud = manager.begin(key: "device", symbolName: "circle", deviceName: "Device", intent: .connect)
        manager.complete(key: "device", success: true)
        try await Task.sleep(for: .milliseconds(1200))
        manager.begin(key: "device", symbolName: "circle", deviceName: "Device", intent: .disconnect)
        try await Task.sleep(for: .milliseconds(500))
        #expect(manager.hasHUD(key: "device"))
        #expect(hud.panel.isVisible)
        hud.panel.orderOut(nil)
    }

    @Test func cancelledWakeCannotCompleteTheManualPopupThatReplacedIt() async throws {
        let manager = HUDManager()
        let wakeID = UUID()
        let hud = manager.begin(key: "device", symbolName: "headphones", deviceName: "Headphones", intent: .connect,
                                operationID: wakeID)
        defer { hud.panel.orderOut(nil) }
        manager.begin(key: "device", symbolName: "headphones", deviceName: "Headphones", intent: .connect)

        manager.complete(key: "device", success: false, operationID: wakeID)
        try await Task.sleep(for: .milliseconds(1650))
        #expect(manager.hasHUD(key: "device"))
        #expect(hud.panel.isVisible)

        manager.complete(key: "device", success: true)
        try await Task.sleep(for: .milliseconds(1650))
        #expect(!manager.hasHUD(key: "device"))
    }
}
