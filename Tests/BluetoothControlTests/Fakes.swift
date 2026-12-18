import Combine
import Foundation
@testable import BluetoothControl

@MainActor
final class FakeController: BluetoothDeviceControlling {
    struct Device { var name: String; var connected: Bool }

    var devices: [String: Device] = [:]
    var disconnectSucceeds = true
    var connectSucceeds = true
    var beforeManualConnectResult: (() -> Void)?
    var afterDisconnectRequest: (() async -> Void)?
    var probedConnectionStates: [String: Bool] = [:]
    var connectionProbeUnavailable = false
    private(set) var connectionChecks: [Set<String>] = []
    private(set) var forceDisconnectCalls: [String] = []
    private(set) var observed: Set<String> = []
    var deviceConnected: ((String, String) -> Void)?
    var deviceDisconnected: ((String) -> Void)?
    var deviceNameChanged: (() -> Void)?
    var batteryChanged: (() -> Void)?
    var batteryReadAllowed: (String) -> Bool = { _ in false }

    func add(_ address: String, name: String = "Device", connected: Bool = false) {
        devices[address] = Device(name: name, connected: connected)
    }

    func setConnected(_ address: String, _ connected: Bool) {
        devices[address]?.connected = connected
    }

    func simulateConnection(_ address: String) {
        guard let device = devices[address] else { return }
        setConnected(address, true)
        deviceConnected?(address, device.name)
    }

    func simulateDisconnect(_ address: String) {
        setConnected(address, false)
        deviceDisconnected?(address)
    }

    func enumeratePaired(includeBattery: Bool) -> [PairedDevice] {
        devices.map { PairedDevice(address: $0.key, name: $0.value.name, isConnected: $0.value.connected,
                                   kind: .unknown, battery: nil) }
    }

    func isConnected(_ address: String) -> Bool { devices[address]?.connected ?? false }
    func refreshConnectionStates(addresses: Set<String>) async -> [String: BluetoothConnectionState] {
        connectionChecks.append(addresses)
        guard !connectionProbeUnavailable else { return [:] }
        var states: [String: BluetoothConnectionState] = [:]
        for address in addresses {
            if let connected = probedConnectionStates.removeValue(forKey: address) {
                setConnected(address, connected)
            }
            states[address] = isConnected(address) ? .connected : .disconnected
        }
        return states
    }
    func name(of address: String) -> String { devices[address]?.name ?? address }

    func forceDisconnect(address: String, shouldContinue: () -> Bool) async -> BluetoothDisconnectResult {
        guard !Task.isCancelled, shouldContinue() else { return .cancelled }
        forceDisconnectCalls.append(address)
        await afterDisconnectRequest?()
        if disconnectSucceeds { devices[address]?.connected = false }
        return disconnectSucceeds ? .disconnected : .failed
    }

    func observeDisconnect(address: String) { observed.insert(address) }
    func forgetDisconnectObserver(address: String) { observed.remove(address) }

    func startObservingConnections() {}
    func stopObservingConnections() {}

    func bluetoothPoweredOff() {
        for address in Array(devices.keys) { setConnected(address, false) }
        observed.removeAll()
    }

    func manualConnect(address: String) async -> Bool {
        guard devices[address] != nil else { return false }
        if isConnected(address) { return true }
        beforeManualConnectResult?()
        guard connectSucceeds else { return false }
        simulateConnection(address)
        return true
    }

    func manualDisconnect(address: String) async -> Bool {
        guard devices[address] != nil else { return false }
        if !isConnected(address) { return true }
        guard disconnectSucceeds else { return false }
        simulateDisconnect(address)
        return true
    }
}

@MainActor
final class FakeNotifier: AppNotifying {
    private(set) var blocked: [String] = []
    private(set) var storms: [String] = []
    let connectOnceRequests = PassthroughSubject<String, Never>()
    let access = NotificationAccess(readStatus: { .allowed }, requestAuthorization: {})

    func setUp(isEnabled: @escaping () -> Bool) {}

    func notifyBlocked(address: String, name: String, enabled: Bool) {
        if enabled { blocked.append(address) }
    }

    func notifyStorm(name: String, enabled: Bool) {
        if enabled { storms.append(name) }
    }
}

@MainActor
final class FakePowerController: BluetoothPowerControlling {
    private(set) var isPoweredOn = true
    let isAuthorized = true
    let canTogglePower = true
    let pendingPowerTarget: Bool? = nil
    let changes = PassthroughSubject<Void, Never>()

    func start() {}

    func setPower(_ on: Bool) {
        guard isPoweredOn != on else { return }
        isPoweredOn = on
        changes.send()
    }

    func powerOnAndWait() async -> Bool {
        setPower(true)
        return isPoweredOn
    }
}

/// Manual clock: time only moves via `advance`, which runs due scheduled work in order.
@MainActor
final class TestClock: AppClock {
    private struct Job { let id: Int; let due: Date; let work: @MainActor () -> Void }

    private let start = Date(timeIntervalSince1970: 1_000_000)
    private(set) var now = Date(timeIntervalSince1970: 1_000_000)
    var elapsed: TimeInterval { now.timeIntervalSince(start) }
    private var jobs: [Job] = []
    private var cancelled: Set<Int> = []
    private var nextID = 0

    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> AnyCancellable {
        nextID += 1
        let id = nextID
        jobs.append(Job(id: id, due: now.addingTimeInterval(delay), work: work))
        return AnyCancellable { [weak self] in
            MainActor.assumeIsolated { _ = self?.cancelled.insert(id) }
        }
    }

    func advance(by seconds: TimeInterval) {
        let target = now.addingTimeInterval(seconds)
        while let next = jobs.filter({ $0.due <= target && !cancelled.contains($0.id) })
                .min(by: { $0.due < $1.due }) {
            jobs.removeAll { $0.id == next.id }
            now = next.due
            next.work()
        }
        jobs.removeAll { cancelled.contains($0.id) }
        now = target
    }
}

func makeDefaults() -> UserDefaults {
    let name = "BluetoothControlTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}
