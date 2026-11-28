import Foundation
import CoreBluetooth
import IOBluetooth

struct BLEConnectionGate {
    private var retiring: Set<UUID> = []
    mutating func retire(_ id: UUID) { retiring.insert(id) }
    func canStart(_ id: UUID) -> Bool { !retiring.contains(id) }
    mutating func settled(_ id: UUID) { retiring.remove(id) }
}

func parseBLEBatteryLevel(_ data: Data) -> Int? {
    guard data.count == 1, let byte = data.first, byte <= 100 else { return nil }
    return Int(byte)
}

/// Values are scoped to both a device identity and a connection generation.
struct BLEBatteryState {
    private struct Entry {
        let address: String
        var generation: UUID
        var value: Int?
        var observedAt: Date?
    }
    private var entries: [UUID: Entry] = [:]

    mutating func begin(address: String, identifier: UUID) -> UUID {
        let key = normalizeAddress(address)
        let previous = entries[identifier].flatMap { $0.address == key ? $0 : nil }
        disconnect(address: address)
        let generation = UUID()
        entries[identifier] = Entry(address: key, generation: generation,
                                    value: previous?.value, observedAt: previous?.observedAt)
        return generation
    }
    mutating func disconnect(address: String) {
        let key = normalizeAddress(address)
        entries = entries.filter { $0.value.address != key }
    }
    mutating func abandon(address: String) {
        let key = normalizeAddress(address)
        for id in Array(entries.keys) where entries[id]?.address == key {
            entries[id]?.generation = UUID()
        }
    }
    mutating func accept(_ data: Data, identifier: UUID, generation: UUID, at now: Date = Date()) -> Bool {
        guard var entry = entries[identifier], entry.generation == generation,
              let value = parseBLEBatteryLevel(data) else { return false }
        entry.value = value
        entry.observedAt = now
        entries[identifier] = entry
        return true
    }
    func level(address: String, identifier: UUID, at now: Date = Date()) -> Int? {
        guard let entry = entries[identifier], entry.address == normalizeAddress(address),
              let observedAt = entry.observedAt, now.timeIntervalSince(observedAt) < 600 else { return nil }
        return entry.value
    }
}

/// A per-read delegate keeps late callbacks tied to the generation that created it.
@MainActor
private final class BLEBatteryPeripheralDelegate: NSObject, @preconcurrency CBPeripheralDelegate {
    weak var owner: BLEBatteryReader?
    let generation: UUID
    init(owner: BLEBatteryReader, generation: UUID) { self.owner = owner; self.generation = generation }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        owner?.servicesDiscovered(peripheral, error: error, generation: generation)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        owner?.characteristicsDiscovered(peripheral, service: service, error: error, generation: generation)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        owner?.valueReceived(peripheral, characteristic: characteristic, error: error, generation: generation)
    }
}

@MainActor
final class BLEBatteryReader: NSObject, @preconcurrency CBCentralManagerDelegate {
    var onChange: (() -> Void)?
    private let serviceID = CBUUID(string: "180F")
    private let levelID = CBUUID(string: "2A19")
    private var central: CBCentralManager!
    private var state = BLEBatteryState()
    private struct Request {
        let address: String
        var generation: UUID
        let peripheral: CBPeripheral
        let device: IOBluetoothDevice
        var deadline: Date
        var completed: Bool
        var characteristic: CBCharacteristic?
        var delegate: BLEBatteryPeripheralDelegate
    }
    private var requests: [UUID: Request] = [:]
    private var lastAttempt: [String: Date] = [:]
    private var connectionGate = BLEConnectionGate()
    // The physical-device watcher lives as long as the cached value, not merely one
    // CoreBluetooth request: a failed read must not hide a later real disconnect.
    private var disconnectWatchers: [String: IOBluetoothUserNotification] = [:]

    private let isAllowed: (String) -> Bool

    init(isAllowed: @escaping (String) -> Bool) {
        self.isAllowed = isAllowed
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    private func eligible(_ device: IOBluetoothDevice, address: String) -> Bool {
        device.isConnected() && isAllowed(address)
    }

    func cachedLevel(for device: IOBluetoothDevice, address: String) -> Int? {
        guard eligible(device, address: address),
              let id = peripheralIdentifier(device) else { return nil }
        return state.level(address: address, identifier: id)
    }

    private func peripheralIdentifier(_ device: IOBluetoothDevice) -> UUID? {
        let selector = NSSelectorFromString("peripheral")
        guard device.responds(to: selector),
              let peripheral = device.perform(selector)?.takeUnretainedValue() as? CBPeripheral else { return nil }
        return peripheral.identifier
    }

    func level(for device: IOBluetoothDevice, address rawAddress: String) -> Int? {
        let address = normalizeAddress(rawAddress)
        guard eligible(device, address: address) else { invalidate(address); return nil }
        guard let id = peripheralIdentifier(device) else { return nil }
        let cached = state.level(address: address, identifier: id)
        if var request = requests[id] {
            guard request.address == address else { return nil }
            if Date() < request.deadline { return cached }
            if request.completed, request.peripheral.state == .connected,
               let characteristic = request.characteristic {
                let generation = state.begin(address: address, identifier: id)
                request.generation = generation
                request.completed = false
                request.deadline = Date().addingTimeInterval(8)
                let delegate = BLEBatteryPeripheralDelegate(owner: self, generation: generation)
                request.delegate = delegate
                request.peripheral.delegate = delegate
                requests[id] = request
                lastAttempt[address] = Date()
                request.peripheral.readValue(for: characteristic)
                scheduleTimeout(id: id, generation: generation, address: address)
                return cached
            }
            finishAttempt(address)
        }
        guard central.state == .poweredOn,
              connectionGate.canStart(id),
              Date().timeIntervalSince(lastAttempt[address] ?? .distantPast) >= 30 else { return cached }
        // Match the exact system device's identifier. On macOS the Battery Service need not
        // appear in retrieveConnectedPeripherals until it has been discovered by this client.
        guard let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first,
              eligible(device, address: address) else { return cached }
        lastAttempt[address] = Date()
        let generation = state.begin(address: address, identifier: id)
        if disconnectWatchers[address] == nil {
            guard let notification = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:))) else {
                state.disconnect(address: address)
                return nil
            }
            disconnectWatchers[address] = notification
        }
        let delegate = BLEBatteryPeripheralDelegate(owner: self, generation: generation)
        requests[id] = Request(address: address, generation: generation, peripheral: peripheral,
                               device: device, deadline: Date().addingTimeInterval(8), completed: false, characteristic: nil, delegate: delegate)
        peripheral.delegate = delegate
        central.connect(peripheral, options: nil)
        scheduleTimeout(id: id, generation: generation, address: address)
        return cached
    }

    private func scheduleTimeout(id: UUID, generation: UUID, address: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, let request = self.requests[id], request.generation == generation, !request.completed else { return }
            logEvent(Log.battery, "BLE battery read timed out [\(address)]")
            self.finishAttempt(address)
        }
    }

    func invalidate(_ address: String) {
        state.disconnect(address: address)
        lastAttempt.removeValue(forKey: address)
        disconnectWatchers.removeValue(forKey: address)?.unregister()
        finishAttempt(address)
    }
    private func finishAttempt(_ address: String) {
        state.abandon(address: address)
        let ids = requests.filter { $0.value.address == address }.map(\.key)
        for id in ids {
            guard let request = requests.removeValue(forKey: id) else { continue }
            request.peripheral.delegate = nil
            // Cancel only this central manager's connection or pending request.
            if request.peripheral.state != .disconnected {
                connectionGate.retire(id)
                central.cancelPeripheralConnection(request.peripheral)
            }
        }
    }
    func reconcile(connected: Set<String>) {
        for address in Array(disconnectWatchers.keys) where !connected.contains(address) || !isAllowed(address) {
            invalidate(address)
        }
    }
    @objc private nonisolated func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = normalizeAddress(device.addressString)
        let fired = DisconnectNotificationIdentity(notification: notification)
        Task { @MainActor [weak self] in
            guard let self, self.disconnectWatchers[address] === fired.notification else { return }
            self.invalidate(address)
            self.onChange?()
        }
    }
    private func active(_ peripheral: CBPeripheral, generation: UUID? = nil) -> Request? {
        guard let request = requests[peripheral.identifier] else { return nil }
        guard request.peripheral === peripheral,
              generation == nil || request.generation == generation else { return nil }
        guard eligible(request.device, address: request.address) else { invalidate(request.address); return nil }
        // Ignore duplicate/late callbacks after a successful read; they must not erase it.
        guard !request.completed else { return nil }
        guard Date() < request.deadline else { finishAttempt(request.address); return nil }
        return request
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            for address in Set(requests.values.map(\.address)).union(disconnectWatchers.keys) { invalidate(address) }
            // A powered-off or unavailable manager has no live connections to retire.
            connectionGate = BLEConnectionGate()
        }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if !connectionGate.canStart(peripheral.identifier) {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        guard let request = requests[peripheral.identifier] else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        if request.completed { return }
        guard active(peripheral) != nil else { return }
        peripheral.discoverServices([serviceID])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if !connectionGate.canStart(peripheral.identifier) {
            connectionGate.settled(peripheral.identifier)
            onChange?()
            return
        }
        if let request = requests[peripheral.identifier], !request.completed {
            logEvent(Log.battery, "BLE battery connection failed [\(request.address)]")
            finishAttempt(request.address)
        }
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if !connectionGate.canStart(peripheral.identifier) {
            connectionGate.settled(peripheral.identifier)
            onChange?()
            return
        }
        if let request = requests[peripheral.identifier] {
            logEvent(Log.battery, "BLE battery session ended [\(request.address)]; device connected=\(request.device.isConnected())")
            if eligible(request.device, address: request.address) { finishAttempt(request.address) }
            else { invalidate(request.address) }
        }
    }
    fileprivate func servicesDiscovered(_ peripheral: CBPeripheral, error: Error?, generation: UUID) {
        guard let request = active(peripheral, generation: generation) else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else { finishAttempt(request.address); return }
        peripheral.discoverCharacteristics([levelID], for: service)
    }
    fileprivate func characteristicsDiscovered(_ peripheral: CBPeripheral, service: CBService, error: Error?, generation: UUID) {
        guard var request = active(peripheral, generation: generation) else { return }
        guard error == nil, let characteristic = service.characteristics?.first(where: { $0.uuid == levelID }), characteristic.properties.contains(.read) else { finishAttempt(request.address); return }
        request.characteristic = characteristic
        requests[peripheral.identifier] = request
        peripheral.readValue(for: characteristic)
    }
    fileprivate func valueReceived(_ peripheral: CBPeripheral, characteristic: CBCharacteristic, error: Error?, generation: UUID) {
        guard var request = active(peripheral, generation: generation) else { return }
        guard error == nil, characteristic.uuid == levelID, let data = characteristic.value,
              state.accept(data, identifier: peripheral.identifier, generation: request.generation) else { finishAttempt(request.address); return }
        request.completed = true
        request.deadline = Date().addingTimeInterval(30)
        requests[peripheral.identifier] = request
        onChange?()
    }
}
