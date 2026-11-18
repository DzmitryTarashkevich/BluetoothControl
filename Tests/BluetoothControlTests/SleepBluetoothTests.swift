import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct SleepBluetoothTests {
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
}
