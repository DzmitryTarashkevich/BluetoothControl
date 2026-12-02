import Foundation
import CoreBluetooth
import Testing
@testable import BluetoothControl

@MainActor
struct SleepBluetoothTests {
    @Test func lateOppositeTransitionGetsAFullWindowToSettle() async throws {
        var commands: [Bool] = []
        let power = BluetoothPowerController(initialPoweredOn: true) { commands.append($0) }
        power.setPower(false)
        power.setPower(true)
        let waiter = Task { await power.powerOnAndWait() }
        try await Task.sleep(for: .seconds(7))
        power.observeState(.poweredOff, authorization: .allowedAlways)
        try await Task.sleep(for: .seconds(2))
        #expect(power.pendingPowerTarget == true)
        power.observeState(.poweredOn, authorization: .allowedAlways)
        #expect(await waiter.value)
        #expect(commands == [false, true, true])
    }

    @Test func externalPowerChangeAfterRequestTimeoutIsRespected() async throws {
        var commands: [Bool] = []
        let power = BluetoothPowerController(initialPoweredOn: true) { commands.append($0) }
        power.setPower(false)
        power.setPower(true)
        let waiter = Task { await power.powerOnAndWait() }
        let deadline = ContinuousClock.now + .seconds(15)
        while power.pendingPowerTarget != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(power.pendingPowerTarget == nil)
        #expect(await !waiter.value)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        #expect(commands == [false, true])
        #expect(!power.isPoweredOn)
    }

    @Test func externalPowerChangeAfterCompletedRequestIsRespected() {
        var commands: [Bool] = []
        let power = BluetoothPowerController(initialPoweredOn: true) { commands.append($0) }
        power.setPower(false)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        power.setPower(true)
        power.observeState(.poweredOn, authorization: .allowedAlways)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        #expect(commands == [false, true])
        #expect(!power.isPoweredOn)
        #expect(power.pendingPowerTarget == nil)
    }

    @Test func latePowerOffAfterWakeReissuesThePendingRestoreOnce() {
        var commands: [Bool] = []
        let power = BluetoothPowerController(initialPoweredOn: true) { commands.append($0) }
        let sleep = SleepBluetoothCoordinator { power.setPower($0) }
        sleep.sleep(enabled: true, poweredOn: true, canToggle: true)
        sleep.wake()
        // A stale "on" observation can arrive before the prior off request settles.
        power.observeState(.poweredOn, authorization: .allowedAlways)
        #expect(power.pendingPowerTarget == true)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        power.observeState(.poweredOn, authorization: .allowedAlways)
        #expect(commands == [false, true, true])
        #expect(power.isPoweredOn)
        #expect(power.pendingPowerTarget == nil)
    }

    @Test func newerManualPowerOffIsNeverUndoneByLateCallbacks() {
        var commands: [Bool] = []
        let power = BluetoothPowerController(initialPoweredOn: true) { commands.append($0) }
        power.setPower(false)
        power.setPower(true)
        power.setPower(false)
        power.observeState(.poweredOn, authorization: .allowedAlways)
        power.observeState(.poweredOff, authorization: .allowedAlways)
        #expect(commands == [false, true, false, false])
        #expect(!power.isPoweredOn)
    }
    @Test func restoresOnlyWhenItTurnedBluetoothOff() {
        var commands: [Bool] = []
        let policy = SleepBluetoothCoordinator { commands.append($0) }
        policy.sleep(enabled: true, poweredOn: true, canToggle: true)
        policy.sleep(enabled: true, poweredOn: false, canToggle: true)
        policy.wake()
        policy.wake()
        #expect(commands == [false, true])
    }

    @Test func leavesExistingOffAndDisabledStatesAlone() {
        var commands: [Bool] = []
        let policy = SleepBluetoothCoordinator { commands.append($0) }
        policy.sleep(enabled: true, poweredOn: false, canToggle: true)
        policy.wake()
        policy.sleep(enabled: false, poweredOn: true, canToggle: true)
        policy.wake()
        policy.sleep(enabled: true, poweredOn: true, canToggle: false)
        policy.wake()
        #expect(commands.isEmpty)
    }

    @Test func settingDefaultsOffAndPersists() {
        let name = "SleepBluetoothTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = Settings(defaults: defaults)
        #expect(!settings.disableBluetoothDuringSleep)
        settings.disableBluetoothDuringSleep = true
        #expect(Settings(defaults: defaults).disableBluetoothDuringSleep)
    }

    @Test func secondSleepSupersedesAnUnconfirmedPowerRestore() {
        var powerChanges: [Bool] = []
        let policy = SleepBluetoothCoordinator { powerChanges.append($0) }

        policy.sleep(enabled: true, poweredOn: true, canToggle: true)
        policy.wake()
        policy.sleep(enabled: true, poweredOn: false, pendingPower: true, canToggle: true)
        #expect(powerChanges == [false, true, false])

        policy.wake()
        #expect(powerChanges == [false, true, false, true])
    }

    @Test func powerOffRequestedBeforeSleepIsNotReversedOnWake() {
        var powerChanges: [Bool] = []
        let policy = SleepBluetoothCoordinator { powerChanges.append($0) }

        policy.sleep(enabled: true, poweredOn: true, pendingPower: false, canToggle: true)
        policy.wake()

        #expect(powerChanges.isEmpty)
    }
}
