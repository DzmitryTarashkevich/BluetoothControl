import AppKit
import CoreBluetooth
import Testing
@testable import BluetoothControl

@MainActor
struct WakeIntegrationTests {
    @Test func wakeWaitsForLateSleepPowerOffBeforeReconnecting() async throws {
        _ = NSApplication.shared
        let address = "aa-01-02-03-04-05"
        let controller = FakeController()
        controller.add(address, name: "Headphones", connected: true)
        let power = BluetoothPowerController(initialPoweredOn: true) { _ in }
        let clock = TestClock()
        let notifications = NotificationCenter()
        let suite = "WakeIntegrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppDelegate(controller: controller, power: power, notifier: FakeNotifier(),
                              defaults: defaults, clock: clock, wakeNotifications: notifications)
        app.appState.settings.disableBluetoothDuringSleep = true
        app.appState.settings.restoreConnectionsAfterWake = true
        app.startObservingSleepAndWake()
        defer { app.stopObservingSleepAndWake(); app.appState.cancelWakeConnections() }

        notifications.post(name: NSWorkspace.willSleepNotification, object: nil)
        notifications.post(name: NSWorkspace.didWakeNotification, object: nil)
        controller.setConnected(address, false)
        clock.advance(by: 1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!controller.isConnected(address))
        power.observeState(.poweredOff, authorization: .allowedAlways)
        power.observeState(.poweredOn, authorization: .allowedAlways)
        let deadline = ContinuousClock.now + .seconds(2)
        while !controller.isConnected(address), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(controller.isConnected(address))
    }

    @Test func delayedSleepPowerOffDoesNotCancelWakeReconnections() async throws {
        _ = NSApplication.shared
        let address = "aa-01-02-03-04-05"
        let controller = FakeController()
        controller.add(address, name: "Headphones", connected: true)
        let power = BluetoothPowerController(initialPoweredOn: true) { _ in }
        let clock = TestClock()
        let notifications = NotificationCenter()
        let suite = "WakeIntegrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppDelegate(controller: controller, power: power, notifier: FakeNotifier(),
                              defaults: defaults, clock: clock, wakeNotifications: notifications)
        app.appState.settings.disableBluetoothDuringSleep = true
        app.appState.settings.restoreConnectionsAfterWake = true
        app.startObservingSleepAndWake()
        defer { app.stopObservingSleepAndWake(); app.appState.cancelWakeConnections() }

        notifications.post(name: NSWorkspace.willSleepNotification, object: nil)
        notifications.post(name: NSWorkspace.didWakeNotification, object: nil)
        controller.setConnected(address, false)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        clock.advance(by: 1)
        await Task.yield()
        power.observeState(.poweredOn, authorization: .allowedAlways)
        let deadline = ContinuousClock.now + .seconds(2)
        while !controller.isConnected(address), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(controller.isConnected(address))
    }
    @Test func earlyWakeReconnectKeepsOnlyTheEligibleSessionUnderGlobalBlocking() async throws {
        _ = NSApplication.shared
        let restored = "aa-01-02-03-04-05"
        let other = "bb-01-02-03-04-05"
        let controller = FakeController()
        let clock = TestClock()
        let sleepNotifications = NotificationCenter()
        let suite = "WakeIntegrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        controller.add(restored, name: "Previously connected headphones")
        controller.add(other, name: "Other headphones")
        let app = AppDelegate(controller: controller, power: FakePowerController(), notifier: FakeNotifier(),
                              defaults: defaults, clock: clock, wakeNotifications: sleepNotifications)
        app.startObservingSleepAndWake()
        defer {
            app.stopObservingSleepAndWake()
            app.appState.cancelWakeConnections()
        }

        controller.simulateConnection(restored)
        app.appState.toggleBlockAll()
        app.appState.settings.restoreConnectionsAfterWake = true
        app.appState.settings.allowManualOnlyAfterWake = true
        try #require(app.coordinator.isPermitted(restored))

        sleepNotifications.post(name: NSWorkspace.willSleepNotification, object: nil)
        controller.simulateDisconnect(restored)
        try #require(!app.coordinator.isPermitted(restored))

        sleepNotifications.post(name: NSWorkspace.didWakeNotification, object: nil)
        controller.simulateConnection(restored)
        controller.simulateConnection(other)
        await app.coordinator.waitForPendingDisconnects()

        // macOS reconnects before the delayed wake work has run.
        try #require(controller.isConnected(restored))
        #expect(!controller.isConnected(other))
        #expect(controller.forceDisconnectCalls == [other])

        clock.advance(by: 1)
        await app.coordinator.waitForPendingDisconnects()
        let deadline = ContinuousClock.now + .seconds(2)
        while !app.coordinator.isPermitted(restored), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(app.coordinator.isPermitted(restored))
        #expect(controller.isConnected(restored))
        #expect(controller.forceDisconnectCalls == [other])

        controller.simulateDisconnect(restored)
        controller.simulateConnection(restored)
        await app.coordinator.waitForPendingDisconnects()
        #expect(!controller.isConnected(restored))
        #expect(controller.forceDisconnectCalls == [other, restored])
    }
}
