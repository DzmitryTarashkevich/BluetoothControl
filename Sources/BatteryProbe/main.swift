import Foundation
import IOBluetooth

/// Prints one line per connected device that is reporting battery:
/// `address single left right case`, with `-` for a missing part.
/// A fresh process sees the battery snapshot bluetoothd already has. The menu-bar app's
/// own IOBluetooth objects do not: they keep the zero they read at connect time.
let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]
func address(of device: IOBluetoothDevice) -> String {
    (device.addressString ?? "").lowercased().replacingOccurrences(of: ":", with: "-")
}

// Connection status can also lag in a long-running process after a quick reconnect.
if CommandLine.arguments.dropFirst().first == "--connection-states" {
    guard let devices else { exit(EXIT_FAILURE) }
    for device in devices {
        let key = address(of: device)
        guard !key.isEmpty else { continue }
        print("\(key) \(device.isConnected() ? "connected" : "disconnected")")
    }
    exit(EXIT_SUCCESS)
}

for device in devices ?? [] where device.isConnected() {
    func part(_ key: String) -> String {
        guard device.responds(to: NSSelectorFromString(key)),
              let value = (device.value(forKey: key) as? NSNumber)?.intValue,
              (1...100).contains(value) else { return "-" }
        return String(value)
    }
    let fields = ["batteryPercentSingle", "batteryPercentLeft", "batteryPercentRight", "batteryPercentCase"]
        .map(part)
    guard fields.contains(where: { $0 != "-" }) else { continue }
    print(([address(of: device)] + fields).joined(separator: " "))
}
