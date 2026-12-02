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

/// Manual device actions and observation used by the app and its menu.
@MainActor
protocol BluetoothDeviceControlling: BluetoothControlling {
    var deviceConnected: ((String, String) -> Void)? { get set }
    var deviceDisconnected: ((String) -> Void)? { get set }
    var deviceNameChanged: (() -> Void)? { get set }
    var batteryChanged: (() -> Void)? { get set }
    var batteryReadAllowed: (String) -> Bool { get set }
    func startObservingConnections()
    func stopObservingConnections()
    func bluetoothPoweredOff()
    func manualConnect(address: String) async -> Bool
    func manualDisconnect(address: String) async -> Bool
}

@MainActor
protocol BluetoothPowerControlling: AnyObject {
    var isPoweredOn: Bool { get }
    var isAuthorized: Bool { get }
    var canTogglePower: Bool { get }
    var pendingPowerTarget: Bool? { get }
    var changes: PassthroughSubject<Void, Never> { get }
    func start()
    func setPower(_ on: Bool)
    func powerOnAndWait() async -> Bool
}

/// User-facing block/storm notifications (real: `Notifier`).
@MainActor
protocol BlockNotifying: AnyObject {
    func notifyBlocked(address: String, name: String, enabled: Bool)
    func notifyStorm(name: String, enabled: Bool)
}

@MainActor
protocol AppNotifying: BlockNotifying {
    var connectOnceRequests: PassthroughSubject<String, Never> { get }
    var access: NotificationAccess { get }
    func setUp(isEnabled: @escaping () -> Bool)
}

/// Time source + delayed work, injectable so policy timing is testable.
@MainActor
protocol AppClock {
    var now: Date { get }
    var elapsed: TimeInterval { get }
    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> AnyCancellable
}

struct SystemClock: AppClock {
    private let start = ContinuousClock.now
    var now: Date { Date() }
    var elapsed: TimeInterval {
        let duration = start.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }

    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> AnyCancellable {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled else { return }
            work()
        }
        return AnyCancellable { task.cancel() }
    }
}
