import AppKit
import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct NotificationAccessTests {
    @Test func refreshShowsPermissionWithoutAskingAtLaunch() async {
        var permission: NotificationAccess.Status = .notDetermined
        var requests = 0
        let access = NotificationAccess(readStatus: { permission }, requestAuthorization: {
            requests += 1
            permission = .allowed
        })

        await access.refresh()
        #expect(access.status.value == .notDetermined)
        #expect(requests == 0)
        #expect(await access.requestIfNeeded())
        #expect(access.status.value == .allowed)
        #expect(requests == 1)
    }

    @Test func deniedPermissionIsNotRequestedAgainAndRefreshDetectsChange() async {
        var permission: NotificationAccess.Status = .denied
        var requests = 0
        let access = NotificationAccess(readStatus: { permission }, requestAuthorization: { requests += 1 })

        #expect(!(await access.requestIfNeeded()))
        #expect(access.status.value == .denied)
        #expect(requests == 0)
        permission = .allowed
        await access.refresh()
        #expect(access.status.value == .allowed)
    }

    @Test func disablingNotificationsDuringPromptSuppressesThePendingBanner() async {
        var permission: NotificationAccess.Status = .notDetermined
        var enabled = true
        var requests = 0
        var delivered = 0
        var pendingRequest: CheckedContinuation<Void, Never>?
        let access = NotificationAccess(readStatus: { permission }, requestAuthorization: {
            requests += 1
            await withCheckedContinuation { pendingRequest = $0 }
            permission = .allowed
        })
        let notifier = Notifier(access: access, deliver: { _ in delivered += 1 })
        notifier.setUp(isEnabled: { enabled })
        notifier.notifyBlocked(address: "aa-bb-cc-dd-ee-ff", name: "Headphones", enabled: true)
        for _ in 0..<100 where pendingRequest == nil { await Task.yield() }
        #expect(requests == 1)
        enabled = false
        pendingRequest?.resume()
        for _ in 0..<100 where access.status.value != .allowed { await Task.yield() }
        #expect(access.status.value == .allowed)
        #expect(delivered == 0)
    }

    @Test func simultaneousRequestsShareOneSystemPrompt() async {
        var permission: NotificationAccess.Status = .notDetermined
        var requests = 0
        var pendingRequest: CheckedContinuation<Void, Never>?
        let access = NotificationAccess(readStatus: { permission }, requestAuthorization: {
            requests += 1
            await withCheckedContinuation { pendingRequest = $0 }
            permission = .allowed
        })

        let first = Task { await access.requestIfNeeded() }
        for _ in 0..<100 where pendingRequest == nil { await Task.yield() }
        let second = Task { await access.requestIfNeeded() }
        await Task.yield()
        pendingRequest?.resume()
        #expect(await first.value)
        #expect(await second.value)
        #expect(requests == 1)
    }

    @Test func settingsReflectPermissionChangesAfterReturning() async {
        let notifier = FakeNotifier()
        let app = AppDelegate(controller: FakeController(), power: FakePowerController(), notifier: notifier,
                              defaults: makeDefaults(), clock: TestClock())
        notifier.access.status.send(.denied)
        #expect(app.appState.notificationAccess == .denied)
        app.appState.refreshNotificationAccess()
        for _ in 0..<100 where app.appState.notificationAccess != .allowed { await Task.yield() }
        #expect(app.appState.notificationAccess == .allowed)
    }

    @Test func activatingTheAppRefreshesNotificationPermission() async {
        let notifier = FakeNotifier()
        let app = AppDelegate(controller: FakeController(), power: FakePowerController(), notifier: notifier,
                              defaults: makeDefaults(), clock: TestClock())
        notifier.access.status.send(.denied)
        app.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        for _ in 0..<100 where app.appState.notificationAccess != .allowed { await Task.yield() }
        #expect(app.appState.notificationAccess == .allowed)
    }

    @Test func showingAlreadyOpenSettingsRefreshesNotificationPermission() async {
        _ = NSApplication.shared
        let notifier = FakeNotifier()
        let app = AppDelegate(controller: FakeController(), power: FakePowerController(), notifier: notifier,
                              defaults: makeDefaults(), clock: TestClock())
        let window = SettingsWindowController(appState: app.appState, updates: UpdateController())
        window.show()
        for _ in 0..<100 where app.appState.notificationAccess != .allowed { await Task.yield() }
        notifier.access.status.send(.denied)
        window.show()
        for _ in 0..<100 where app.appState.notificationAccess != .allowed { await Task.yield() }
        #expect(app.appState.notificationAccess == .allowed)
        window.close()
    }
}
