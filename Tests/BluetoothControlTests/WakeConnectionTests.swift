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
