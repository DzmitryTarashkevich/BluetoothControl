import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct ConnectEventCoordinatorTests {
    let addr = "84-d3-52-8b-dc-cb"
    let controller = FakeController()
    let notifier = FakeNotifier()
    let clock = TestClock()
    let blocklist: Blocklist
    let coordinator: ConnectEventCoordinator
    let settings: Settings

    init() {
        let defaults = makeDefaults()
        blocklist = Blocklist(defaults: defaults)
        settings = Settings(defaults: defaults)
        coordinator = ConnectEventCoordinator(
            controller: controller, blocklist: blocklist, settings: settings,
            notifier: notifier, usage: UsageTracker(defaults: defaults), clock: clock)
        controller.add(addr, name: "Anker PowerConf S3")
        blocklist.setBlocked(true, address: addr)
    }

    @Test func batteryEligibilityUsesGlobalPolicyAndPermittedSessions() {
        #expect(!coordinator.permitsBatteryRead(address: addr))
        blocklist.setBlocked(false, address: addr)
        #expect(coordinator.permitsBatteryRead(address: addr))
        settings.manualOnlyForAll = true
        #expect(!coordinator.permitsBatteryRead(address: addr))
        coordinator.permitCurrentSession(address: addr, reason: "manual")
        #expect(coordinator.permitsBatteryRead(address: addr))
        coordinator.deviceDisconnected(address: addr)
        #expect(!coordinator.permitsBatteryRead(address: addr))
        coordinator.noteManualConnect(address: addr)
        #expect(coordinator.permitsBatteryRead(address: addr))
        clock.advance(by: 61)
        #expect(!coordinator.permitsBatteryRead(address: addr))
    }

    @Test func globalModeBlocksAutomaticReconnectAfterManualSession() async {
        blocklist.setBlocked(false, address: addr)
        settings.manualOnlyForAll = true
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
        coordinator.noteManualConnect(address: addr)
        clock.advance(by: 3)
        await autoConnect()
        #expect(controller.isConnected(addr))
        #expect(!blocklist.isBlocked(addr))

        coordinator.deviceDisconnected(address: addr)
        controller.setConnected(addr, false)
        clock.advance(by: 3)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr, addr])
        #expect(!controller.isConnected(addr))
    }

    /// The device (re)connects and IOBluetooth reports it.
    func autoConnect() async {
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        await coordinator.waitForPendingDisconnects()
    }

    @Test func autoConnectOfBlockedDeviceIsDisconnected() async {
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
        #expect(!controller.isConnected(addr))
        #expect(notifier.blocked == [addr])
    }

    @Test func allowedDeviceIsLeftAloneAndWatched() async {
        blocklist.setBlocked(false, address: addr)
        await autoConnect()
        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(coordinator.isPermitted(addr))
        #expect(controller.observed.contains(addr))
    }

    @Test func manualGraceAllowsConnectAndProtectsSession() async {
        coordinator.noteManualConnect(address: addr)
        await autoConnect()
        #expect(controller.forceDisconnectCalls.isEmpty)
        #expect(coordinator.isPermitted(addr))

        clock.advance(by: 120)   // grace long gone
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.isConnected(addr))
    }

    @Test func manualGraceIsOneShot() async {
        coordinator.noteManualConnect(address: addr)
        await autoConnect()
        coordinator.deviceDisconnected(address: addr)
        controller.setConnected(addr, false)
        clock.advance(by: 5)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func debouncedReconnectIsRecheckedNotDropped() async {
        await autoConnect()
        clock.advance(by: 0.5)
        await autoConnect()      // inside the 2s debounce window
        #expect(controller.forceDisconnectCalls.count == 1)
        #expect(controller.isConnected(addr))
        #expect(coordinator.pendingRecheckCount == 1)

        clock.advance(by: 2)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.count == 2)
        #expect(!controller.isConnected(addr))
    }

    @Test func stormDefersThenRecheckDisconnects() async {
        for _ in 0..<3 {
            await autoConnect()
            clock.advance(by: 3)
        }
        #expect(controller.forceDisconnectCalls.count == 3)
        #expect(notifier.storms.count == 1)

        // The Anker case: reconnect during cooldown must not stay connected.
        await autoConnect()
        #expect(controller.forceDisconnectCalls.count == 3)
        #expect(controller.isConnected(addr))
        #expect(coordinator.pendingRecheckCount == 1)

        clock.advance(by: coordinator.stormCooldown)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.count == 4)
        #expect(!controller.isConnected(addr))
    }

    @Test func launchImmunityLastsUntilFirstDisconnect() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "connected at launch")
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.isEmpty)

        controller.setConnected(addr, false)
        coordinator.deviceDisconnected(address: addr)
        clock.advance(by: 5)
        await autoConnect()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func wakeSweepRespectsProtectedConnections() async {
        let other = "88-c9-e8-fa-73-91"
        controller.add(other, name: "WH-1000XM4", connected: true)
        blocklist.setBlocked(true, address: other)
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "connected when blocked")

        coordinator.sweepBlockedConnected(reason: "wake")
        await coordinator.waitForPendingDisconnects()
        #expect(controller.isConnected(addr))
        #expect(controller.forceDisconnectCalls == [other])
        #expect(controller.connectionChecks == [[addr, other]])
    }

    @Test func sweepEndsSessionOfDeviceSeenDisconnected() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "manual")
        controller.setConnected(addr, false)
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(!coordinator.isPermitted(addr))
        #expect(!controller.observed.contains(addr))
    }

    @Test func eventBeforeLinkIsUpIsRechecked() async {
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        #expect(coordinator.pendingRecheckCount == 1)
        controller.setConnected(addr, true)
        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [addr])
    }

    @Test func reconnectReportedByFreshProbeIsBlockedEvenWhenLocalStateStaysDisconnected() async {
        await autoConnect()
        clock.advance(by: 0.2)
        coordinator.connectEventReceived(address: addr, name: "Anker PowerConf S3")
        #expect(!controller.isConnected(addr))
        controller.probedConnectionStates[addr] = true

        clock.advance(by: coordinator.linkSettleDelay + 0.1)
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr, addr])
        #expect(!controller.isConnected(addr))
    }

    @Test func sweepFindsAReconnectWithNoEventAndStaleLocalState() async {
        await autoConnect()
        controller.probedConnectionStates[addr] = true
        #expect(!controller.isConnected(addr))

        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()

        #expect(controller.forceDisconnectCalls == [addr, addr])
        #expect(!controller.isConnected(addr))
    }

    @Test func unavailableSweepDoesNotEndAPermittedSession() async {
        controller.setConnected(addr, true)
        coordinator.permitCurrentSession(address: addr, reason: "manual")
        controller.setConnected(addr, false)
        controller.connectionProbeUnavailable = true

        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()

        #expect(coordinator.isPermitted(addr))
        #expect(controller.observed.contains(addr))
        #expect(controller.forceDisconnectCalls.isEmpty)

        controller.connectionProbeUnavailable = false
        coordinator.sweepBlockedConnected(reason: "periodic")
        await coordinator.waitForPendingDisconnects()
        #expect(!coordinator.isPermitted(addr))
    }

    @Test func failedDisconnectIsRetried() async {
        controller.disconnectSucceeds = false
        await autoConnect()
        #expect(coordinator.pendingRecheckCount == 1)
        controller.disconnectSucceeds = true
        clock.advance(by: coordinator.failedDisconnectRetryDelay + 0.1)
        await coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.count == 2)
        #expect(!controller.isConnected(addr))
    }

    @Test func stateChangeEmittedForEveryConnectEvent() async {
        var count = 0
        let sub = coordinator.events.sink { if case .stateChanged = $0 { count += 1 } }
        blocklist.setBlocked(false, address: addr)
        controller.setConnected(addr, true)
        coordinator.connectEventReceived(address: addr, name: "x")
        #expect(count == 1)
        sub.cancel()
    }
}
