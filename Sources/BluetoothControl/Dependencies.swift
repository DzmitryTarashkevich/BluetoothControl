import Combine
import Foundation

/// A paired device as seen by the controller.
struct PairedDevice: Equatable {
    let address: String
    let name: String
    let isConnected: Bool
    let kind: DeviceKind
    let battery: BatteryInfo?
}

enum BluetoothConnectionState: String {
    case connected, disconnected, unknown
}

/// The Bluetooth operations the enforcement policy depends on (real: `BluetoothController`).
@MainActor
protocol BluetoothControlling: AnyObject {
    func enumeratePaired(includeBattery: Bool) -> [PairedDevice]
    func isConnected(_ address: String) -> Bool
    /// A missing or inconclusive reading is unknown. The display can retain its last observation.
    func refreshConnectionStates(addresses: Set<String>) async -> [String: BluetoothConnectionState]
    func name(of address: String) -> String
    func forceDisconnect(address: String, shouldContinue: () -> Bool) async -> BluetoothDisconnectResult
    /// One-shot watch for the device's next disconnect.
    func observeDisconnect(address: String)
    func forgetDisconnectObserver(address: String)
}

/// User-facing block/storm notifications (real: `Notifier`).
@MainActor
protocol BlockNotifying: AnyObject {
    func notifyBlocked(address: String, name: String, enabled: Bool)
    func notifyStorm(name: String, enabled: Bool)
}

/// Time source + delayed work, injectable so policy timing is testable.
@MainActor
protocol AppClock {
    var now: Date { get }
    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> AnyCancellable
}

struct SystemClock: AppClock {
    var now: Date { Date() }

    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> AnyCancellable {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled else { return }
            work()
        }
        return AnyCancellable { task.cancel() }
    }
}
