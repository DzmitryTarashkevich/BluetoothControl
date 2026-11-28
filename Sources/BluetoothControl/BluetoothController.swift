import Foundation
import IOBluetooth
import os

struct DisconnectNotificationIdentity: @unchecked Sendable {
    // Retain the object across the actor hop for identity comparison only.
    let notification: IOBluetoothUserNotification
}

/// Thin wrapper around IOBluetooth: enumerate paired devices, observe connections,
/// and force-disconnect with a retry loop.
///
/// This whole class is `@MainActor`-isolated, which satisfies Swift 6 strict
/// concurrency without locks. The disconnect retry loop uses non-blocking
/// `Task.sleep`, never `Thread.sleep`, so it never stalls the main actor.
///
/// IMPORTANT: IOBluetooth does NOT deliver its connect/disconnect notifications on
/// the main thread — on current macOS they arrive on a private dispatch queue
/// (`com.apple.bluetooth.iobluetooth.coordinatorQueue`). The `@objc` selector
/// targets below are therefore `nonisolated`: they extract the Sendable bits off
/// IOBluetooth's queue and then hop to the main actor. Running the `@MainActor`
/// body directly on that queue trips Swift's executor check and crashes with
/// SIGTRAP, so the hop is mandatory, not cosmetic.
@MainActor
final class BluetoothController: NSObject, BluetoothControlling {

    /// Receives connect events. Set by the owner before observing starts.
    weak var coordinator: ConnectEventCoordinator?
    var batteryReadAllowed: (String) -> Bool = { _ in false } {
        didSet { batteryReader.isBLEAllowed = batteryReadAllowed }
    }
    var deviceNameChanged: (() -> Void)?
    var batteryChanged: (() -> Void)? {
        didSet { batteryReader.onChange = batteryChanged }
    }

    /// Phase-0 spike disconnected in 2 attempts on macOS 26.5; 8 gives margin
    /// against the OS re-paging a device between our attempts.
    let maxDisconnectAttempts = 8
    // A profile can reconnect almost immediately while the local object still says
    // disconnected. Give the link time to settle before confirming each close.
    private let disconnectSettleDelay: Duration = .milliseconds(300)

    private var connectNotification: IOBluetoothUserNotification?
    private var nameChangeObserver: NSObjectProtocol?
    private let batteryReader = BatteryReader()
    private let hidKindReader = HIDDeviceKindReader()
    private let connectionProbeRunner = BatteryProbeRunner()
    private var connectionProbe: Task<[String: BluetoothConnectionState], Never>?
    private var pendingConnectionChecks: Set<String> = []
    private var changesDuringProbe: Set<String> = []
    private var connectionOverrides: [String: BluetoothConnectionState] = [:]

    // MARK: - Enumeration

    /// All paired devices. `isBlocked` is filled in by the caller (the controller doesn't
    /// own the blocklist). Battery is read only when `includeBattery` and connected.
    func enumeratePaired(includeBattery: Bool = false) -> [PairedDevice] {
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            log.error("pairedDevices() returned nil — entitlement/TCC not applied?")
            return []
        }
        let snapshots = devices.map { device in
            let address = normalizeAddress(device.addressString)
            let local = device.isConnected()
            let connected = connectionState(address: address, local: local)
            return (device: device, address: address, connected: connected, local: local)
        }
        let connected = snapshots.lazy.filter(\.connected)
        // BLE must also see a local live link before attaching its own reader.
        batteryReader.reconcile(connected: Set(connected.map(\.address)),
                                bleConnected: Set(connected.filter(\.local).map(\.address)))
        return snapshots.map { snapshot in
            let (device, address, connected, _) = snapshot
            let classicKind = DeviceKind.from(major: Int(device.deviceClassMajor), minor: Int(device.deviceClassMinor))
            let kind = classicKind == .unknown ? hidKindReader.kind(for: address) : classicKind
            return PairedDevice(
                address: address,
                name: visibleName(of: device),
                isConnected: connected,
                kind: kind,
                battery: includeBattery && connected ? batteryReader.battery(for: device, address: address) : nil)
        }
    }

    func name(of address: String) -> String {
        guard let device = device(forAddress: address) else { return address }
        return visibleName(of: device)
    }

    private func device(forAddress address: String) -> IOBluetoothDevice? {
        let target = normalizeAddress(address)
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return nil }
        return devices.first { normalizeAddress($0.addressString) == target }
    }

    func isConnected(_ address: String) -> Bool {
        guard let device = device(forAddress: address) else { return false }
        return connectionState(address: normalizeAddress(address), local: device.isConnected())
    }

    private func connectionState(address: String, local: Bool) -> Bool {
        guard let verified = connectionOverrides[address] else { return local }
        let verifiedConnected = verified == .connected
        if local == verifiedConnected { connectionOverrides[address] = nil }
        return verifiedConnected
    }

    /// Apply one fresh read for all waiting checks. The local IOBluetooth object may
    /// lag behind the system, so only a fresh reading can confirm a disconnect.
    func refreshConnectionStates(addresses: Set<String>) async -> [String: BluetoothConnectionState] {
        guard !addresses.isEmpty else { return [:] }
        pendingConnectionChecks.formUnion(addresses)
        if let connectionProbe { return await connectionProbe.value }

        let probe = Task {
            defer {
                pendingConnectionChecks.removeAll()
                changesDuringProbe.removeAll()
                connectionProbe = nil
            }
            let snapshot = await readConnectionStates()
            guard !Task.isCancelled else { return [String: BluetoothConnectionState]() }
            let results = snapshot.filter { pendingConnectionChecks.contains($0.key) && !changesDuringProbe.contains($0.key) }
            for (address, state) in results {
                connectionOverrides[address] = state
                if state == .connected { observeDisconnect(address: address) }
                if state == .disconnected { batteryReader.disconnected(address) }
            }
            return results
        }
        connectionProbe = probe
        return await probe.value
    }

    func bluetoothPoweredOff() {
        connectionOverrides.removeAll()
        connectionProbe?.cancel()
        batteryReader.bluetoothPoweredOff()
    }

    private func readConnectionStates() async -> [String: BluetoothConnectionState] {
        let url = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("BatteryProbe")
        let runner = connectionProbeRunner
        return await Task.detached(priority: .utility) { () -> [String: BluetoothConnectionState] in
            let result = runner.read(url, arguments: ["--connection-states"])
            guard case .success(let output) = result else {
                logEvent(Log.connect, "Connection helper read: \(result)")
                return [:]
            }
            var states: [String: BluetoothConnectionState] = [:]
            for line in output.split(whereSeparator: \.isNewline) {
                let fields = line.split(separator: " ")
                guard fields.count == 2, let state = BluetoothConnectionState(rawValue: String(fields[1])),
                      state != .unknown else { continue }
                states[String(fields[0])] = state
            }
            return states
        }.value
    }

    private func freshConnectionState(address: String) async -> BluetoothConnectionState {
        // An outstanding read may have sampled before the close request.
        if let connectionProbe { _ = await connectionProbe.value }
        return await refreshConnectionStates(addresses: [address])[address] ?? .unknown
    }

    // MARK: - Observation

    /// Register for connect notifications for ANY device (class method). Idempotent.
    func startObservingConnections() {
        if connectNotification == nil {
            connectNotification = IOBluetoothDevice.register(
                forConnectNotifications: self,
                selector: #selector(handleAnyConnect(_:device:)))
            logEvent(Log.connect, "OBSERVE connect notifications \(connectNotification == nil ? "FAILED" : "armed")")
        }
        if nameChangeObserver == nil {
            nameChangeObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name("IOBluetoothDeviceNameChanged"),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let device = notification.object as? IOBluetoothDevice else { return }
                let address = normalizeAddress(device.addressString)
                let name = visibleName(of: device)
                Task { @MainActor in self?.handleDeviceNameChanged(address: address, name: name) }
            }
            logEvent(Log.core, "OBSERVE device-name notifications armed")
        }
    }

    func stopObservingConnections() {
        connectNotification?.unregister()
        connectNotification = nil
        if let nameChangeObserver {
            NotificationCenter.default.removeObserver(nameChangeObserver)
            self.nameChangeObserver = nil
        }
    }

    private func handleDeviceNameChanged(address: String, name: String) {
        logEvent(Log.core, "NAME changed — [\(diagnosticDeviceID(address))]")
        deviceNameChanged?()
    }

    /// Selector target for `registerForConnectNotifications`. IOBluetooth invokes
    /// this on its own dispatch queue, NOT the main thread, so the method is
    /// `nonisolated`: we read the Sendable values off the IOBluetoothDevice here
    /// (it isn't Sendable, so it must not cross the hop) and then jump to the main
    /// actor to touch the coordinator.
    @objc private nonisolated func handleAnyConnect(_ notification: IOBluetoothUserNotification,
                                                    device: IOBluetoothDevice) {
        let address = normalizeAddress(device.addressString)
        let name = visibleName(of: device)
        let connectedAtCallback = device.isConnected()
        let le = device.responds(to: NSSelectorFromString("isLowEnergyConnection"))
            && (device.value(forKey: "isLowEnergyConnection") as? Bool ?? false)
        Task { @MainActor in
            if connectedAtCallback { connectionOverrides[address] = nil }
            if connectionProbe != nil { changesDuringProbe.insert(address) }
            logEvent(Log.connect, "CONNECT event — [\(diagnosticDeviceID(address))] "
                + "connectedAtCallback=\(connectedAtCallback) transport=\(le ? "LE" : "classic")")
            coordinator?.connectEventReceived(address: address, name: name)
        }
    }

    // MARK: - Disconnect notifications (end a permitted session)

    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    /// Watch a specific device for its next disconnect (one-shot). Used to know when a
    /// permitted session ends, so the block applies to the device's next auto-connect.
    func observeDisconnect(address: String) {
        let key = normalizeAddress(address)
        guard disconnectNotifications[key] == nil, let dev = device(forAddress: key) else { return }
        disconnectNotifications[key] = dev.register(
            forDisconnectNotification: self,
            selector: #selector(handleDisconnect(_:device:)))
    }

    /// Like `handleAnyConnect`, IOBluetooth invokes this off the main thread, so it
    /// is `nonisolated` and hops to the main actor before touching our state.
    @objc private nonisolated func handleDisconnect(_ notification: IOBluetoothUserNotification,
                                                    device: IOBluetoothDevice) {
        let address = normalizeAddress(device.addressString)
        let fired = DisconnectNotificationIdentity(notification: notification)
        Task { @MainActor in
            guard disconnectNotifications[address] === fired.notification else { return }
            forgetDisconnectObserver(address: address)
            connectionOverrides[address] = nil
            if connectionProbe != nil { changesDuringProbe.insert(address) }
            logEvent(Log.connect, "DISCONNECT event — [\(diagnosticDeviceID(address))]")
            coordinator?.deviceDisconnected(address: address)
        }
    }

    /// Clear the ended link's observer and battery snapshot, including when its disconnect
    /// notification was missed. The next connection can register a fresh observer.
    func forgetDisconnectObserver(address: String) {
        let key = normalizeAddress(address)
        disconnectNotifications.removeValue(forKey: key)?.unregister()
        batteryReader.disconnected(key)
    }

    // MARK: - Disconnect (with retry)

    /// Force-disconnect, retrying because a single `closeConnection()` often returns
    /// success without dropping the link (observed on macOS 26.5). Recheck permission
    /// before each native close so an earlier request cannot override a later choice.
    func forceDisconnect(address: String, shouldContinue: () -> Bool = { true }) async -> BluetoothDisconnectResult {
        guard !Task.isCancelled, shouldContinue() else { return .cancelled }
        guard let dev = device(forAddress: address) else {
            log.error("forceDisconnect: device \(diagnosticDeviceID(address), privacy: .public) not found")
            return .failed
        }
        let key = normalizeAddress(address)
        if !isConnected(key) {
            let state = await freshConnectionState(address: key)
            guard !Task.isCancelled else { return .cancelled }
            switch state {
            case .disconnected: return .disconnected
            case .unknown: return .failed
            case .connected: break
            }
        }
        let started = ContinuousClock.now
        return await retryDisconnect(attempts: maxDisconnectAttempts, shouldContinue: shouldContinue) { attempt in
            let rc = dev.closeConnection()
            do { try await Task.sleep(for: disconnectSettleDelay) } catch { return .unknown }
            let state = await freshConnectionState(address: key)
            switch state {
            case .disconnected:
                logEvent(Log.connect, "closeConnection [\(key)] dropped after \(attempt) attempt(s), "
                    + "\(Self.ms(ContinuousClock.now - started))ms")
            case .unknown:
                break
            case .connected:
                log.debug("closeConnection attempt \(attempt) rc=\(rc) still connected")
                if attempt == maxDisconnectAttempts {
                    logEvent(Log.connect, "closeConnection [\(key)] FAILED after \(attempt) attempts, "
                        + "\(Self.ms(ContinuousClock.now - started))ms")
                }
            }
            return state
        }
    }

    // MARK: - Manual ops

    /// User tapped Connect (or "Allow" in a notification). Returns whether it ended
    /// up connected.
    ///
    /// Uses IOBluetooth's native async `openConnection:` (callback) form, awaited via
    /// a continuation, so the main actor (and the menu UI) stays responsive while the
    /// connection is in flight. No retry loop: `openConnection:` itself waits for the
    /// full page timeout (~17s observed) before reporting failure, so a second attempt
    /// would only double the wait without improving the odds.
    @discardableResult
    func manualConnect(address: String) async -> Bool {
        guard let dev = device(forAddress: address) else { return false }
        // The coordinator must already have a grace window for this address (set by
        // the caller) so the resulting connect event isn't treated as auto-connect.
        if isConnected(address) { return true }
        let rc = await btOpenConnection(dev)
        // The success callback can precede isConnected() becoming true by hundreds of ms.
        // Wait briefly for the link state rather than reporting an immediate false failure.
        let connected: Bool
        if rc == kIOReturnSuccess {
            connected = await waitForConnectionState(interval: .milliseconds(100), attempts: 20) {
                dev.isConnected()
            }
        } else {
            connected = !Task.isCancelled && dev.isConnected()
        }
        logEvent(Log.connect, "MANUAL connect [\(normalizeAddress(address))] rc=\(rc) connected=\(connected)")
        return connected
    }

    /// Hard ceiling on a single connect attempt. IOBluetooth's own page timeout is ~17s,
    /// but if the controller powers off mid-attempt the `connectionComplete:` callback can
    /// simply never fire (verified: the continuation would await forever). This timeout is
    /// the backstop that guarantees `manualConnect` always returns.
    private let connectTimeout: Duration = .seconds(20)

    /// Async wrapper around IOBluetooth's native `openConnection:` callback-based API.
    /// On completion IOBluetooth calls `-connectionComplete:status:` on the target
    /// (off the main thread); the target hops the status back to this continuation.
    /// IOBluetooth retains the target for the duration of the call (verified on macOS 26.5).
    ///
    /// Two backstops guarantee `manualConnect` always returns promptly:
    ///   1. A `connectTimeout` `Task.sleep` — caps a silently-dropped callback (e.g. the
    ///      controller powers off mid-attempt and `connectionComplete:` never fires).
    ///   2. `withTaskCancellationHandler` — when the enclosing Task is cancelled (see
    ///      `AppState.cancelConnects`, fired the instant Bluetooth is toggled off), resume
    ///      the continuation NOW instead of waiting out the timeout. This is what turns a
    ///      switch-off into an immediate failure. NOTE: an unstructured `Task {}` does NOT
    ///      inherit cancellation, so the cancellation handler — not a child task — is the
    ///      mechanism that propagates it here.
    /// `ConnectionTarget` guarantees resume-once, so the callback, a synchronous failure,
    /// the timeout, and the cancellation can all race to resume safely.
    private func btOpenConnection(_ dev: IOBluetoothDevice) async -> IOReturn {
        let target = ConnectionTarget()
        let timeout = Task { [connectTimeout] in
            try? await Task.sleep(for: connectTimeout)
            target.resume(with: kIOReturnTimeout)
        }
        defer { timeout.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Already resolved (cancelled before we got here): don't start a connect.
                guard target.attach(continuation) else { return }
                let rc = dev.openConnection(target)
                // A non-success return means the async request was never issued, so the
                // callback will not fire — resume now or we'd await forever.
                if rc != kIOReturnSuccess { target.resume(with: rc) }
            }
        } onCancel: {
            // Fires on the cancelling task's thread; resume-once makes this safe.
            target.resume(with: kIOReturnAborted)
        }
    }

    /// User tapped Disconnect in our UI.
    @discardableResult
    func manualDisconnect(address: String) async -> Bool {
        logEvent(Log.connect, "MANUAL disconnect [\(normalizeAddress(address))]")
        return await forceDisconnect(address: address) == .disconnected
    }

    private static func ms(_ d: Duration) -> Int {
        Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Target object for IOBluetooth's async `openConnection:` callback. Implements the
/// informal `IOBluetoothDeviceAsyncCallbacks` protocol: receives `-connectionComplete:status:`
/// when the connection attempt finishes (on IOBluetooth's queue, off the main thread).
/// Hops the result back to the awaiting continuation exactly once — whether the result
/// comes from the callback, a synchronous failure at the call site, or a timeout.
/// `@unchecked Sendable`: its only mutable state is guarded by `OSAllocatedUnfairLock`,
/// so it is safe to share across the timeout Task and IOBluetooth's callback queue.
private final class ConnectionTarget: NSObject, @unchecked Sendable {
    // OSAllocatedUnfairLock owns its storage at a stable address, unlike a bare
    // os_unfair_lock stored property (whose `&` address is not guaranteed stable).
    // `result` remembers a resume that raced ahead of `attach` (e.g. the task was
    // cancelled before the continuation existed), so the late attach resolves at once.
    private struct State {
        var continuation: CheckedContinuation<IOReturn, Never>?
        var result: IOReturn?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Store the continuation to resume. Called once, before `openConnection:`. Returns
    /// false if the attempt was already resolved — the continuation is resumed immediately.
    func attach(_ continuation: CheckedContinuation<IOReturn, Never>) -> Bool {
        let early = state.withLock { s -> IOReturn? in
            if let r = s.result { return r }
            s.continuation = continuation
            return nil
        }
        if let early {
            continuation.resume(returning: early)
            return false
        }
        return true
    }

    /// Resume the awaiting continuation with `status`, at most once.
    func resume(with status: IOReturn) {
        let continuation = state.withLock { s -> CheckedContinuation<IOReturn, Never>? in
            guard s.result == nil else { return nil }
            s.result = status
            defer { s.continuation = nil }
            return s.continuation
        }
        continuation?.resume(returning: status)
    }

    @objc func connectionComplete(_ notification: IOBluetoothUserNotification, status: IOReturn) {
        resume(with: status)
    }
}

/// System Settings name when macOS has one, otherwise the name the device advertises.
/// `getDisplayName` is not in the public header; a missing method falls back safely.
func visibleName(of device: IOBluetoothDevice) -> String {
    let address = normalizeAddress(device.addressString)
    let advertised = device.nameOrAddress ?? device.addressString ?? address
    return preferredDeviceName(advertised: advertised, display: bluetoothDisplayName(device), address: address)
}

private func bluetoothDisplayName(_ device: IOBluetoothDevice) -> String? {
    let selector = Selector(("getDisplayName"))
    guard device.responds(to: selector) else { return nil }
    return device.perform(selector)?.takeUnretainedValue() as? String
}
