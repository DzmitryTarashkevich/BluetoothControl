import Combine
import CoreBluetooth
import Foundation

/// Private IOBluetooth power API, resolved at runtime. No public API exists for toggling the
/// Bluetooth controller's power on macOS; this is the same entry point blueutil and similar
/// tools use. Looked up with dlsym so a macOS release that drops it degrades to "no power
/// toggle" instead of failing to launch. Only exercise it from the installed, signed .app
/// (a loose binary crashed in TCC).
private enum PrivatePowerAPI {
    typealias Getter = @convention(c) () -> Int32
    typealias Setter = @convention(c) (Int32) -> Void

    nonisolated(unsafe) static let handle = dlopen(
        "/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY)
    static let get: Getter? = dlsym(handle, "IOBluetoothPreferenceGetControllerPowerState")
        .map { unsafeBitCast($0, to: Getter.self) }
    static let set: Setter? = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState")
        .map { unsafeBitCast($0, to: Setter.self) }
}

/// Tracks and toggles the Bluetooth controller's power state and the app's Bluetooth
/// authorization.
///
/// Reading/observing is event-driven via CoreBluetooth's `CBCentralManager`: its delegate
/// fires whenever power or authorization changes — including changes made outside our app.
/// `.unknown`/`.resetting` are transient and ignored; `.unauthorized` updates authorization
/// only and leaves the last known power state alone.
@MainActor
final class BluetoothPowerController: NSObject, CBCentralManagerDelegate {
    private(set) var isPoweredOn: Bool
    private(set) var authorization: CBManagerAuthorization = CBManager.authorization

    /// False when the user denied (or policy restricts) Bluetooth access for the app.
    var isAuthorized: Bool { authorization != .denied && authorization != .restricted }

    /// Whether the private power toggle is available on this macOS.
    let canTogglePower = PrivatePowerAPI.get != nil && PrivatePowerAPI.set != nil

    /// Emits on the main actor whenever power or authorization changes.
    let changes = PassthroughSubject<Void, Never>()

    private var central: CBCentralManager?
    private var powerChange: (target: Bool, timeout: Task<Void, Never>, finish: () -> Void)?

    /// The app's outstanding request until CoreBluetooth reports that state or it times out.
    var pendingPowerTarget: Bool? { powerChange?.target }

    override init() {
        isPoweredOn = (PrivatePowerAPI.get?() ?? 1) == 1
        super.init()
        if !canTogglePower { logEvent(Log.core, "Power API unavailable; Bluetooth toggle hidden") }
    }

    /// Begin observing. CoreBluetooth delivers the current state asynchronously right
    /// after creation, then on every subsequent change.
    func start() {
        central = CBCentralManager(delegate: self, queue: nil)
    }

    /// Flip the controller power. The UI updates when the resulting CoreBluetooth event
    /// arrives, keeping a single source of truth for the displayed state.
    func setPower(_ on: Bool) {
        guard let set = PrivatePowerAPI.set else { return }
        if powerChange?.target != on, powerChange != nil || on != isPoweredOn {
            let finish = Activity.bluetooth.begin("Changing Bluetooth power")
            finishPowerChange()
            let timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) }
                catch { return }
                if let self { self.finishPowerChange() } else { finish() }
            }
            powerChange = (on, timeout, finish)
        }
        set(on ? 1 : 0)
    }

    private func finishPowerChange() {
        guard let change = powerChange else { return }
        powerChange = nil
        change.timeout.cancel()
        change.finish()
    }

    /// Continuations awaiting the controller to come up (for connect-while-off → auto-on).
    private let powerOnWaiters = PowerOnWaiters()

    /// Each caller keeps its own cancellation and deadline while the adapter starts.
    func powerOnAndWait(timeout: Duration = .seconds(8)) async -> Bool {
        guard !Task.isCancelled else { return false }
        if isPoweredOn { return true }
        guard canTogglePower else { return false }
        setPower(true)
        return await powerOnWaiters.wait(timeout: timeout)
    }

    // CoreBluetooth invokes its delegate off the main thread; hop to the main actor
    // before touching state (touching @MainActor state off-main traps under Swift 6).
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        let authorization = CBManager.authorization
        Task { @MainActor in
            logEvent(Log.core, "CB state=\(state.rawValue) authorization=\(authorization.rawValue)")
            var poweredOn = self.isPoweredOn
            switch state {
            case .poweredOn: poweredOn = true
            case .poweredOff, .unsupported: poweredOn = false
            case .unauthorized, .unknown, .resetting: break
            @unknown default: break
            }
            if let change = self.powerChange, state == (change.target ? .poweredOn : .poweredOff) {
                self.finishPowerChange()
            }
            guard poweredOn != self.isPoweredOn || authorization != self.authorization else { return }
            self.isPoweredOn = poweredOn
            self.authorization = authorization
            if poweredOn { self.powerOnWaiters.resolveAll(poweredOn: true) }
            self.changes.send()
        }
    }
}
