import AppKit
import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct WakeConnectionTests {
    @Test func globalAndIndividualManualOnlyAreExcludedUnlessWakeExceptionEnabled() {
        #expect(WakeConnectionPolicy.targets(selected: ["a", "b"], beforeSleep: [], blocked: ["a"], restore: false, always: true, globalManualOnly: true, allowManualOnly: false).isEmpty)
        #expect(WakeConnectionPolicy.targets(selected: ["a", "b"], beforeSleep: [], blocked: ["a"], restore: false, always: true, globalManualOnly: true, allowManualOnly: true) == ["a", "b"])
        #expect(WakeConnectionPolicy.targets(selected: ["a", "b"], beforeSleep: [], blocked: ["a"], restore: false, always: true, globalManualOnly: false, allowManualOnly: false) == ["b"])
    }
    @Test func restoreIgnoresSelectedListAndExcludesManualOnly() {
        #expect(WakeConnectionPolicy.targets(selected: ["c"], beforeSleep: ["a", "b"], blocked: ["b"], restore: true, always: false) == ["a"])
    }
    @Test func alwaysWorksWithoutPreSleepConnections() {
        #expect(WakeConnectionPolicy.targets(selected: ["a", "b"], beforeSleep: [], blocked: ["b"], restore: false, always: true) == ["a"])
    }
    @Test func combinesSourcesWithoutDuplicatesAndDisabledMeansNoTargets() {
        #expect(WakeConnectionPolicy.targets(selected: ["a", "c"], beforeSleep: ["a", "b"], blocked: [], restore: true, always: true) == ["a", "b", "c"])
        #expect(WakeConnectionPolicy.targets(selected: ["a"], beforeSleep: ["b"], blocked: [], restore: false, always: false).isEmpty)
    }
    @Test func preferencesPersistAndDefaultOff() {
        let name = "WakeConnectionTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = Settings(defaults: defaults)
        #expect(!settings.restoreConnectionsAfterWake && !settings.alwaysConnectAfterWake)
        settings.restoreConnectionsAfterWake = true
        settings.alwaysConnectAfterWake = true
        settings.wakeDevices = ["aa"]
        let loaded = Settings(defaults: defaults)
        #expect(loaded.restoreConnectionsAfterWake && loaded.alwaysConnectAfterWake && loaded.wakeDevices == ["aa"])
    }
}

@MainActor
struct WakeConnectionRunnerTests {
    @Test func slowDeviceDoesNotDelayAnotherAndCancellationStopsSlowDevice() async {
        var started: Set<String> = []
        var fastFinished = false
        var slowCancelled = false
        let task = Task {
            await WakeConnectionRunner.run(["slow", "fast"]) { address in
                started.insert(address)
                if address == "slow" {
                    do { try await Task.sleep(for: .seconds(30)) }
                    catch { slowCancelled = true }
                } else { fastFinished = true }
            }
        }
        for _ in 0..<100 where !fastFinished || !started.contains("slow") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(started == ["slow", "fast"])
        #expect(fastFinished)
        task.cancel()
        await task.value
        #expect(slowCancelled)
    }
}

@MainActor
struct WakeObserverTests {
    @Test func laterSleepCancelsEarlierWakeBeforeNextWakeSettles() {
        let center = NotificationCenter()
        let clock = TestClock()
        let observer = WakeObserver(notificationCenter: center, clock: clock)
        var settledWakes = 0
        let subscription = observer.settledWakes.sink { settledWakes += 1 }
        defer {
            observer.stop()
            subscription.cancel()
        }
        observer.start()

        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        clock.advance(by: 0.5)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        clock.advance(by: 0.7)
        #expect(settledWakes == 0)

        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        clock.advance(by: 0.5)
        #expect(settledWakes == 0)
        clock.advance(by: 0.5)
        #expect(settledWakes == 1)
    }
}

struct WakeConnectionCycleTests {
    @Test func cancellationWhileSettlingDiscardsWakeConnections() {
        var cycle = WakeConnectionCycle.idle
        cycle.sleep(connected: ["old"])
        cycle.wake()
        cycle.cancelPending()
        #expect(cycle.takePending() == nil)

        cycle.sleep(connected: ["new"])
        cycle.wake()
        #expect(cycle.takePending() == ["new"])
        #expect(cycle.takePending() == nil)
    }

    @Test func duplicateSleepKeepsSnapshotButNewSleepReplacesIt() {
        var cycle = WakeConnectionCycle.idle
        cycle.sleep(connected: ["original"])
        cycle.sleep(connected: [])
        cycle.wake()
        #expect(cycle.takePending() == ["original"])

        cycle.sleep(connected: ["old"])
        cycle.wake()
        cycle.sleep(connected: ["new"])
        #expect(cycle.takePending() == nil)
        cycle.wake()
        #expect(cycle.takePending() == ["new"])
    }
}
