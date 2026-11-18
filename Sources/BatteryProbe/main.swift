import Foundation
import IOBluetooth

/// Prints one line per connected device that is reporting battery:
/// `address single left right case`, with `-` for a missing part.
/// A fresh process sees the battery snapshot bluetoothd already has. The menu-bar app's
/// own IOBluetooth objects do not: they keep the zero they read at connect time.
let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
for device in devices where device.isConnected() {
    let address = (device.addressString ?? "").lowercased().replacingOccurrences(of: ":", with: "-")
    func part(_ key: String) -> String {
        guard device.responds(to: NSSelectorFromString(key)),
              let value = (device.value(forKey: key) as? NSNumber)?.intValue,
              (1...100).contains(value) else { return "-" }
        return String(value)
    }
    let fields = ["batteryPercentSingle", "batteryPercentLeft", "batteryPercentRight", "batteryPercentCase"]
        .map(part)
    guard fields.contains(where: { $0 != "-" }) else { continue }
    print(([address] + fields).joined(separator: " "))
}
