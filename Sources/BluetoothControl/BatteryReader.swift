import Foundation
import IOBluetooth
import IOKit

/// Reads battery levels for connected devices.
///
/// Sources, in order:
///   1. IOBluetoothDevice's undocumented `batteryPercent*` properties — the values bluetoothd
///      publishes for the system Bluetooth menu (HFP/AAP battery reports, AirPods L/R/case).
///      Read via KVC behind `responds(to:)`, so a future macOS that drops them yields nil.
///   2. IORegistry `BatteryPercent` on HID services (Magic Keyboard/Mouse/Trackpad and BLE
///      HID devices exposing the Battery Service), matched by `DeviceAddress`. Cached briefly
///      because it walks the registry.
///   3. A short-lived BatteryProbe process. IOBluetooth copies battery into a device object
///      once, when that object is created. A connect that happens later stays at 0 in this
///      process (verified: a new process reads 70 while this one still reads 0), which is
///      why the level used to appear only after a restart. The probe is a new process, so
///      it sees the snapshot bluetoothd already has.
@MainActor
final class BatteryReader {
    var onChange: (() -> Void)?
    private var ble: BLEBatteryReader?
    var isBLEAllowed: (String) -> Bool = { _ in false }
    private var probeCache = BatteryProbeCache()
    private let probeRunner = BatteryProbeRunner()
    func reconcile(connected: Set<String>, bleConnected: Set<String>) {
        probeCache.reconcile(connected: connected)
        ble?.reconcile(connected: bleConnected)
    }

    func disconnected(_ address: String) {
        probeCache.disconnect(address)
        ble?.invalidate(address)
        if hidCache.removeValue(forKey: address) != nil { hidCacheAt = .distantPast }
    }

    func bluetoothPoweredOff() {
        reconcile(connected: [], bleConnected: [])
        hidCache.removeAll()
        hidCacheAt = .distantPast
    }
    private var hidCache: [String: Int] = [:]
    private var hidCacheAt: Date = .distantPast
    private let hidCacheTTL: TimeInterval = 30
    private var lastLogged: [String: BatteryInfo] = [:]
    private var lastProbe: [String: String] = [:]

    func battery(for device: IOBluetoothDevice, address: String) -> BatteryInfo? {
        logProbe(device, address: address)
        var info = BatteryInfo(single: percent(device, "batteryPercentSingle"),
                               left: percent(device, "batteryPercentLeft"),
                               right: percent(device, "batteryPercentRight"),
                               case: percent(device, "batteryPercentCase"))
        if info.isEmpty, let hid = hidBatteries()[address] {
            info.single = hid
        }
        // A working BLE source wins before launching an unrelated fresh-process fallback.
        if info.isEmpty, let level = ble?.cachedLevel(for: device, address: address) {
            info.single = level
            _ = ble?.level(for: device, address: address)
        }
        if info.isEmpty, let fresh = freshBattery(address) {
            info = fresh
        }
        if info.isEmpty {
            if ble == nil {
                let reader = BLEBatteryReader(isAllowed: { [weak self] in self?.isBLEAllowed($0) ?? false })
                reader.onChange = { [weak self] in self?.onChange?() }
                ble = reader
            }
        }
        if info.isEmpty, let level = ble?.level(for: device, address: address) {
            info.single = level
        }
        let result = info.isEmpty ? nil : info
        if let result, lastLogged[address] != result {
            lastLogged[address] = result
            logEvent(Log.battery, "\(address) battery \(result.summary)")
        }
        return result
    }

    private func logProbe(_ device: IOBluetoothDevice, address: String) {
        let keys = ["batteryPercentSingle", "batteryPercentLeft", "batteryPercentRight", "batteryPercentCase"]
        let values = keys.map { key -> String in
            guard device.responds(to: NSSelectorFromString(key)) else { return "\(key)=unavailable" }
            return "\(key)=\(String(describing: device.value(forKey: key)))"
        }.joined(separator: ", ")
        guard lastProbe[address] != values else { return }
        lastProbe[address] = values
        logEvent(Log.battery, "BATTERY probe [\(address)] \(values)")
    }

    /// UI refreshes consult the cache; misses use connection-scoped increasing backoff.
    private func freshBattery(_ address: String) -> BatteryInfo? {
        let now = Date()
        let cached = probeCache.level(for: address, at: now)
        guard probeCache.beginIfNeeded(address: address, at: now) else { return cached }
        let url = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("BatteryProbe")
        let runner = probeRunner
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) { runner.read(url) }.value
            guard let self else { return }
            let levels: [String: BatteryInfo]?
            if case .success(let output) = result {
                levels = parseBatteryProbe(output)
            } else {
                levels = nil
                logEvent(Log.battery, "Battery helper read: \(result)")
            }
            self.probeCache.finish(levels: levels, at: Date())
            self.onChange?()
        }
        return cached
    }

    private func percent(_ device: IOBluetoothDevice, _ key: String) -> Int? {
        guard device.responds(to: NSSelectorFromString(key)),
              let value = (device.value(forKey: key) as? NSNumber)?.intValue,
              (1...100).contains(value) else { return nil }
        return value
    }

    private func hidBatteries() -> [String: Int] {
        let now = Date()
        if now.timeIntervalSince(hidCacheAt) < hidCacheTTL { return hidCache }
        hidCacheAt = now
        var result: [String: Int] = [:]
        let matching = IOServiceMatching("IOService") as NSMutableDictionary
        matching["IOPropertyExistsMatch"] = ["BatteryPercent"]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            hidCache = [:]
            return [:]
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let address = property(service, "DeviceAddress") as? String,
                  let level = (property(service, "BatteryPercent") as? NSNumber)?.intValue,
                  (1...100).contains(level) else { continue }
            result[normalizeAddress(address)] = level
        }
        hidCache = result
        return result
    }

    private func property(_ service: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}

/// `address single left right case`, `-` where a part was not reported.
func parseBatteryProbe(_ output: String) -> [String: BatteryInfo] {
    var result: [String: BatteryInfo] = [:]
    for line in output.split(separator: "\n") {
        let parts = line.split(separator: " ").map(String.init)
        guard parts.count == 5 else { continue }
        func number(_ field: String) -> Int? {
            guard let value = Int(field), (1...100).contains(value) else { return nil }
            return value
        }
        let info = BatteryInfo(single: number(parts[1]), left: number(parts[2]),
                               right: number(parts[3]), case: number(parts[4]))
        if !info.isEmpty { result[normalizeAddress(parts[0])] = info }
    }
    return result
}
