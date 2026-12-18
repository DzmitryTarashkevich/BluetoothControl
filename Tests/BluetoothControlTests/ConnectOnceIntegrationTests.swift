import AppKit
import Combine
import Testing
@testable import BluetoothControl

@MainActor
struct ConnectOnceIntegrationTests {
    @Test func connectOnceUsesFreshStateWhenTheNativeAttemptReportsFailure() async throws {
        _ = NSApplication.shared
        let address = "aa-01-02-03-04-05"
        let controller = FakeController()
        let notifier = FakeNotifier()
        let clock = TestClock()
        let defaults = makeDefaults()
        controller.add(address)
        Blocklist(defaults: defaults).setBlocked(true, address: address)
        let app = AppDelegate(controller: controller, power: FakePowerController(), notifier: notifier,
                              defaults: defaults, clock: clock)

        controller.connectSucceeds = false
        controller.probedConnectionStates[address] = true
        let connected = try await connectOnce(address, notifier: notifier, state: app.appState)
        #expect(connected)
        #expect(app.coordinator.isPermitted(address))
        #expect(app.appState.devices.first?.isConnected == true)

        clock.advance(by: 90)
        app.coordinator.sweepBlockedConnected(reason: "periodic")
        await app.coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls.isEmpty)
    }

    @Test func lateConnectionResultCannotPermitAnAutomaticReconnect() async throws {
        _ = NSApplication.shared
        let address = "aa-01-02-03-04-05"
        let controller = FakeController()
        let notifier = FakeNotifier()
        let defaults = makeDefaults()
        controller.add(address)
        Blocklist(defaults: defaults).setBlocked(true, address: address)
        let app = AppDelegate(controller: controller, power: FakePowerController(), notifier: notifier,
                              defaults: defaults, clock: TestClock())

        controller.connectSucceeds = false
        controller.beforeManualConnectResult = { [weak controller] in
            guard let controller else { return }
            controller.simulateConnection(address)
            controller.simulateDisconnect(address)
            // The new link arrives without a connect event, before the original request finishes.
            controller.probedConnectionStates[address] = true
        }
        let connected = try await connectOnce(address, notifier: notifier, state: app.appState)
        #expect(!connected)
        #expect(!app.coordinator.isPermitted(address))

        app.coordinator.sweepBlockedConnected(reason: "periodic")
        await app.coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [address])
        #expect(app.appState.devices.first?.isConnected == false)
    }

    @Test func connectOnceClearsTheWarningAndAllowsOnlyTheCurrentSession() async throws {
        _ = NSApplication.shared
        let address = "aa-01-02-03-04-05"
        let name = "Test headphones"
        let controller = FakeController()
        let notifier = FakeNotifier()
        let clock = TestClock()
        let defaults = makeDefaults()
        controller.add(address, name: name)
        Blocklist(defaults: defaults).setBlocked(true, address: address)
        let app = AppDelegate(controller: controller, power: FakePowerController(), notifier: notifier,
                              defaults: defaults, clock: clock)
        let tray = NSButton()
        let trayBinding = app.bindTray(to: tray)
        defer { trayBinding.cancel() }

        controller.simulateConnection(address)
        await app.coordinator.waitForPendingDisconnects()
        #expect(notifier.blocked == [address])
        #expect(tray.toolTip == "Auto-connect blocked: \(name)")
        let blockedRow = try #require(app.appState.devices.first)
        #expect(!blockedRow.isConnected && blockedRow.isBlocked)

        controller.connectSucceeds = false
        let failed = try await connectOnce(address, notifier: notifier, state: app.appState)
        #expect(!failed)
        #expect(tray.toolTip == "Auto-connect blocked: \(name)")
        #expect(app.appState.devices.first?.isConnected == false)

        controller.connectSucceeds = true
        let blockedAt = clock.now
        let connected = try await connectOnce(address, notifier: notifier, state: app.appState)
        #expect(connected)
        #expect(clock.now == blockedAt)
        #expect(tray.toolTip == "Bluetooth Control — 1 device connected")
        #expect(tray.image?.accessibilityDescription == "Bluetooth Control — 1 device connected")
        let connectedRow = try #require(app.appState.devices.first)
        #expect(connectedRow.isConnected && connectedRow.isBlocked && !connectedRow.isBusy)

        controller.simulateDisconnect(address)
        controller.simulateConnection(address)
        await app.coordinator.waitForPendingDisconnects()
        #expect(controller.forceDisconnectCalls == [address, address])
        #expect(notifier.blocked == [address, address])
        #expect(tray.toolTip == "Auto-connect blocked: \(name)")
        #expect(app.appState.devices.first?.isConnected == false)

        clock.advance(by: 7)
        #expect(tray.toolTip == "Auto-connect blocked: \(name)")
        clock.advance(by: 1)
        #expect(tray.toolTip == "Bluetooth Control — No devices connected")
    }

    private func connectOnce(_ address: String, notifier: FakeNotifier, state: AppState) async throws -> Bool {
        var result: Bool?
        let completion = state.actionCompleted.sink {
            if $0.address == address { result = $0.success }
        }
        defer { completion.cancel() }
        notifier.connectOnceRequests.send(address)
        let deadline = ContinuousClock.now + .seconds(2)
        while result == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        return try #require(result as Bool?)
    }
}
