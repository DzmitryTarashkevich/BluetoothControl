import AppKit
import Combine
import Foundation

/// Single source of truth for the UI (menu panel, tray icon, HUDs, Settings). Bridges the
/// controller/blocklist/policy state into published properties, exposes the user actions,
/// and publishes events instead of single-slot callbacks so any number of observers can
/// subscribe.
@MainActor
final class AppState: ObservableObject {
    @Published private(set) var devices: [BTDevice] = [] {
        didSet { updateTrayState() }
    }
    @Published private(set) var bluetoothPoweredOn: Bool {
        didSet { updateTrayState() }
    }
    @Published private(set) var bluetoothAuthorized: Bool {
        didSet { updateTrayState() }
    }
    let canTogglePower: Bool
    @Published private(set) var trayState: TrayState = .idle
    @Published private(set) var recentlyBlockedDevice: BlockedDevice? {
        didSet { updateTrayState() }
    }
    @Published private(set) var loginItemStatus: LoginItem.Status
    @Published private(set) var loginItemError: String?
    @Published private(set) var notificationAccess: NotificationAccess.Status
    /// Hotkey actions the system refused to register (mirrored from HotKeyCenter).
    @Published var hotkeyFailures: Set<HotKeyAction> = []

    /// Bumped when the menu is opened from the keyboard, so MenuContentView moves keyboard
    /// focus onto the device list. A counter, not a Bool, so repeated opens re-trigger it.
    @Published private(set) var keyboardFocusRequest = 0

    /// Bumped on menu close and at the start of every open to clear the keyboard highlight
    /// in MenuContentView — otherwise the focused-row pill could persist into a mouse-open.
    @Published private(set) var clearHighlightRequest = 0

    enum Command { case pairDevice, openSettings, openBluetoothSettings, openPrivacySettings, openNotificationSettings }

    struct BlockedDevice {
        let address: String
        let name: String?
    }

    /// UI-originated requests the app shell (AppDelegate) carries out.
    let commands = PassthroughSubject<Command, Never>()
    /// Requests a panel size refresh after the More disclosure changes.
    let menuLayoutChanged = PassthroughSubject<Void, Never>()
    /// A connect/disconnect finished. Wake operations identify the specific pop-up they started.
    let actionCompleted = PassthroughSubject<(address: String, success: Bool, wakeID: UUID?), Never>()
    /// Wake connections use the same status pop-up as device shortcuts.
    let wakeBluetoothPowerRequested = PassthroughSubject<Void, Never>()
    let wakeConnectionStarted = PassthroughSubject<(device: BTDevice, id: UUID), Never>()
    let wakeConnectionsPaused = PassthroughSubject<Void, Never>()
    /// The Bluetooth power state actually changed (settled).
    let bluetoothPowerChanged = PassthroughSubject<Bool, Never>()

    let settings: Settings   // observed directly by the views

    private let controller: BluetoothDeviceControlling
    private let blocklist: Blocklist
    private let coordinator: ConnectEventCoordinator
    private let usage: UsageTracker
    private let power: BluetoothPowerControlling
    private let notifier: AppNotifying
    private let clock: AppClock
    private var cancellables: Set<AnyCancellable> = []
    private var refreshTimer: Timer?
    private let deviceOperations = DeviceOperationRunner()
    private var wakeTask: Task<Void, Never>?
    private var wakeAllowanceID: UUID?
    private var wakeCycle = WakeConnectionCycle.idle
    @Published private(set) var wakeSelectionNotice: String?
    private var wakeNoticeTask: Task<Void, Never>?


    private var blockedBadgeExpiry: AnyCancellable?

    init(controller: BluetoothDeviceControlling, blocklist: Blocklist,
         coordinator: ConnectEventCoordinator, settings: Settings, usage: UsageTracker,
         power: BluetoothPowerControlling, notifier: AppNotifying, clock: AppClock) {
        self.controller = controller
        self.blocklist = blocklist
        self.coordinator = coordinator
        self.settings = settings
        self.usage = usage
        self.power = power
        self.notifier = notifier
        self.clock = clock
        self.loginItemStatus = LoginItem.status
        self.bluetoothPoweredOn = power.isPoweredOn
        self.bluetoothAuthorized = power.isAuthorized
        self.canTogglePower = power.canTogglePower
        self.notificationAccess = notifier.access.status.value

        deviceOperations.onChange = { [weak self] in self?.refresh() }
        controller.batteryChanged = { [weak self] in self?.refresh() }

        power.changes
            .sink { [weak self] in self?.powerStateChanged() }
            .store(in: &cancellables)
        coordinator.events
            .sink { [weak self] event in
                guard let self else { return }
                self.refresh()
                if case let .blocked(address, name) = event {
                    self.noteBlocked(address: address, name: name == address || name.isEmpty ? nil : name)
                }
            }
            .store(in: &cancellables)
        notifier.connectOnceRequests
            .sink { [weak self] address in
                guard let self,
                      let device = self.devices.first(where: { $0.address == normalizeAddress(address) }) else { return }
                self.connect(device)
            }.store(in: &cancellables)
        notifier.access.status
            .sink { [weak self] status in self?.notificationAccess = status }
            .store(in: &cancellables)

        settings.$restoreConnectionsAfterWake.dropFirst().sink { [weak self] _ in self?.cancelWakeConnections() }.store(in: &cancellables)
        settings.$alwaysConnectAfterWake.dropFirst().sink { [weak self] _ in self?.cancelWakeConnections() }.store(in: &cancellables)
        settings.$wakeDevices.dropFirst().sink { [weak self] _ in self?.cancelWakeConnections() }.store(in: &cancellables)
        settings.$allowManualOnlyAfterWake.dropFirst().sink { [weak self] _ in self?.cancelWakeConnections() }.store(in: &cancellables)
        refresh()
    }

    private func powerStateChanged() {
        let wasOn = bluetoothPoweredOn
        bluetoothAuthorized = power.isAuthorized
        bluetoothPoweredOn = power.isPoweredOn
        // When Bluetooth actually goes off, abort in-flight connects so they don't hang on
        // IOBluetooth's internal timeout. Transient/unauthorized states don't count.
        if wasOn && !bluetoothPoweredOn {
            cancelConnects()
            // A delayed sleep power-off can arrive after wake requested power on.
            // Keep the wake plan while that restoration is still pending.
            if power.pendingPowerTarget != true { cancelWakeConnections() }
        }
        refresh()
        if wasOn != bluetoothPoweredOn { bluetoothPowerChanged.send(bluetoothPoweredOn) }
    }

    func requestKeyboardFocus() {
        keyboardFocusRequest &+= 1
    }

    func clearKeyboardHighlight() {
        clearHighlightRequest &+= 1
    }

    func openSettings() { commands.send(.openSettings) }
    var canPairDevice: Bool { bluetoothAuthorized && bluetoothPoweredOn }

    func pairDevice() {
        if canPairDevice { commands.send(.pairDevice) }
    }
    func openBluetoothSettings() { commands.send(.openBluetoothSettings) }
    func openPrivacySettings() { commands.send(.openPrivacySettings) }

    /// Toggle the Bluetooth controller power. The displayed state updates when the
    /// resulting CoreBluetooth event lands (single source of truth).
    func setBluetoothPower(_ on: Bool) {
        if !on { cancelConnects(); cancelWakeConnections() }
        power.setPower(on)
    }

    /// Flip Bluetooth power. Returns the target state we're switching to (true = turning on),
    /// so the caller can phrase HUD feedback before the async power event lands.
    @discardableResult
    func toggleBluetoothPower() -> Bool {
        let target = !bluetoothPoweredOn
        // Abort in-flight connects NOW, synchronously with the keypress: the CoreBluetooth
        // poweredOff event can lag the toggle by seconds.
        setBluetoothPower(target)
        return target
    }

    /// Re-read paired devices and their live connection/block state.
    /// Sort: connected first, then most-recently-used, then by name.
    func refresh() {
        // A device can't be connected while the controller is off, but IOBluetooth's
        // `isConnected()` keeps reporting the last-known `true` for a while after a power-off.
        // Force it false so connect-vs-disconnect decisions don't act on a stale value.
        let poweredOn = power.isPoweredOn
        let snapshot = controller.enumeratePaired(includeBattery: poweredOn)
            .map { BTDevice(address: $0.address, name: $0.name,
                            isConnected: poweredOn && $0.isConnected,
                            isBlocked: blocklist.isBlocked($0.address),
                            isBusy: deviceOperations.isBusy($0.address),
                            kind: $0.kind,
                            battery: poweredOn ? $0.battery : nil) }
            .sorted {
                if $0.isConnected != $1.isConnected { return $0.isConnected }
                let lhs = usage.lastUsed($0.address), rhs = usage.lastUsed($1.address)
                if lhs != rhs { return lhs > rhs }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        if snapshot != devices { devices = snapshot }
        scheduleBatteryRetryIfNeeded(snapshot)
    }

    /// IOBluetooth's own battery value stays 0 after a connect in this process. The fresh
    /// read can also miss for a few seconds, and the 30s housekeeping timer may be napping,
    /// so keep asking briefly until a level appears.
    private var batteryRetryTask: Task<Void, Never>?
    private var batteryRetries: [String: Int] = [:]

    private func scheduleBatteryRetryIfNeeded(_ devices: [BTDevice]) {
        let connected = Set(devices.filter(\.isConnected).map(\.address))
        batteryRetries = batteryRetries.filter { connected.contains($0.key) }
        let waiting = devices.filter { $0.isConnected && $0.battery == nil && (batteryRetries[$0.address] ?? 0) < 5 }
        guard batteryRetryTask == nil, !waiting.isEmpty else { return }
        for device in waiting { batteryRetries[device.address, default: 0] += 1 }
        batteryRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.batteryRetryTask = nil
            self?.refresh()
        }
    }

    /// A blocked auto-connect was disconnected: show the transient tray badge.
    private func noteBlocked(address: String, name: String?) {
        recentlyBlockedDevice = BlockedDevice(address: address, name: name)
        blockedBadgeExpiry = clock.schedule(after: 8) { [weak self] in
            self?.clearBlockedBadge()
        }
    }

    private func clearBlockedBadge() {
        blockedBadgeExpiry = nil
        recentlyBlockedDevice = nil
    }

    private func updateTrayState() {
        let state: TrayState
        if !bluetoothAuthorized {
            state = .unauthorized
        } else if !bluetoothPoweredOn {
            state = .off
        } else if recentlyBlockedDevice != nil {
            state = .blockedRecently
        } else if devices.contains(where: { $0.isConnected && $0.battery?.isLow == true }) {
            state = .lowBattery
        } else if devices.contains(where: \.isConnected) {
            state = .connected
        } else {
            state = .idle
        }
        if state != trayState { trayState = state }
    }

    /// Refresh connection dots on a slow timer while the menu is open.
    func startUIRefresh() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    func stopUIRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - User actions

    /// Overall block state across all paired devices, for the header toggle.
    enum BlockAllState { case allBlocked, allAllowed, mixed, empty }

    var blockAllState: BlockAllState {
        if devices.isEmpty { return .empty }
        let blocked = devices.filter(\.isBlocked).count
        if blocked == 0 { return .allAllowed }
        if blocked == devices.count { return .allBlocked }
        return .mixed
    }

    func setBlocked(_ shouldBlock: Bool, device: BTDevice) {
        applyBlock(shouldBlock, to: device)
        logEvent(Log.policy, "\(shouldBlock ? "SET manual-only" : "SET auto-connect allowed") — [\(diagnosticDeviceID(device.address))]")
        refresh()
    }

    /// Blocking applies to future auto-connects and permits the current session.
    private func applyBlock(_ shouldBlock: Bool, to device: BTDevice) {
        blocklist.setBlocked(shouldBlock, address: device.address)
        guard shouldBlock else { return }
        coordinator.clearManualGrace(address: device.address)
        if device.isConnected {
            coordinator.permitCurrentSession(address: device.address, reason: "connected when blocked")
        }
    }

    /// Header toggle: if everything is already blocked, allow all; otherwise block all.
    func toggleBlockAll() {
        let blockEverything = !settings.manualOnlyForAll
        cancelWakeConnections()
        if blockEverything {
            for device in devices where device.isConnected {
                coordinator.permitCurrentSession(address: device.address, reason: "connected when global manual-only enabled")
            }
        }
        settings.manualOnlyForAll = blockEverything
        if blockEverything && !settings.allowManualOnlyAfterWake &&
            (settings.restoreConnectionsAfterWake || (settings.alwaysConnectAfterWake && !settings.wakeDevices.isEmpty)) {
            wakeConnectionsPaused.send()
        }
        logEvent(Log.policy, blockEverything ? "SET manual-only for all" : "CLEAR manual-only for all")
        refresh()
    }

    func captureSleepConnections() {
        cancelWakeConnections()
        wakeCycle.sleep(connected: power.isPoweredOn
            ? Set(controller.enumeratePaired(includeBattery: false).filter(\.isConnected).map(\.address))
            : [])
    }

    func prepareWakeConnections() {
        guard let beforeSleep = wakeCycle.wake(), settings.allowManualOnlyAfterWake else { return }
        let targets = wakeTargets(beforeSleep: beforeSleep)
        if !targets.isEmpty {
            wakeAllowanceID = coordinator.beginWakeAllowance(addresses: targets)
        }
    }

    func connectAfterWake() {
        guard let beforeSleep = wakeCycle.takePending() else { return }
        let targets = wakeTargets(beforeSleep: beforeSleep)
        let allowance = wakeAllowanceID
        guard !targets.isEmpty else {
            releaseWakeAllowance(allowance)
            return
        }
        let finishActivity = Activity.bluetooth.begin("Reconnecting Bluetooth devices after wake")
        wakeTask = Task { [weak self] in
            defer { finishActivity() }
            guard let self else { return }
            defer { self.releaseWakeAllowance(allowance) }
            // Bring up the adapter once before launching concurrent device requests.
            if !self.power.isPoweredOn || self.power.pendingPowerTarget == true {
                if !self.power.isPoweredOn { self.wakeBluetoothPowerRequested.send() }
                guard await self.power.powerOnAndWait(), !Task.isCancelled else { return }
            }
            await WakeConnectionRunner.run(targets) { [weak self] address in
                guard let self, !Task.isCancelled else { return }
                await self.performConnection(address: address, manual: false, wakeAllowance: allowance) {
                    self.wakeTargets(beforeSleep: beforeSleep).contains(address)
                }
                self.refresh()
            }
        }
    }

    private func wakeTargets(beforeSleep: Set<String>) -> Set<String> {
        WakeConnectionPolicy.targets(selected: settings.wakeDevices, beforeSleep: beforeSleep,
            blocked: blocklist.blocked, restore: settings.restoreConnectionsAfterWake,
            always: settings.alwaysConnectAfterWake, globalManualOnly: settings.manualOnlyForAll,
            allowManualOnly: settings.allowManualOnlyAfterWake)
    }

    func cancelWakeConnections() {
        wakeCycle.cancelPending()
        wakeTask?.cancel()
        wakeTask = nil
        releaseWakeAllowance(wakeAllowanceID)
    }

    private func releaseWakeAllowance(_ id: UUID?) {
        guard let id else { return }
        coordinator.endWakeAllowance(id)
        if wakeAllowanceID == id { wakeAllowanceID = nil }
    }

    @discardableResult
    private func performConnection(address: String, manual: Bool, wakeAllowance: UUID? = nil,
                                   eligible: () -> Bool = { true }) async -> Bool {
        guard !Task.isCancelled, eligible(), power.isAuthorized,
              let device = controller.enumeratePaired(includeBattery: false).first(where: { $0.address == address }) else { return false }
        let alreadyConnected = power.isPoweredOn && device.isConnected
        if !manual, alreadyConnected, wakeAllowance == nil { return true }
        var wakeProgressID: UUID?
        var succeeded = false
        if !manual, !alreadyConnected, var connectingDevice = devices.first(where: { $0.address == address }) {
            let id = UUID()
            wakeProgressID = id
            connectingDevice.isConnected = false
            wakeConnectionStarted.send((connectingDevice, id))
        }
        defer {
            if let id = wakeProgressID { actionCompleted.send((address, succeeded, id)) }
        }
        if !power.isPoweredOn {
            guard await power.powerOnAndWait(), !Task.isCancelled, eligible() else { return false }
        }
        guard !Task.isCancelled, eligible(), power.isPoweredOn else { return false }

        func connectDevice() async -> Bool {
            guard !Task.isCancelled, eligible(), power.isPoweredOn else { return false }
            var connected = await controller.manualConnect(address: address)
            if manual, !connected, !Task.isCancelled, power.isPoweredOn {
                // The native attempt can time out while macOS already has a live link.
                let states = await controller.refreshConnectionStates(addresses: [address])
                let state = states[address] ?? .unknown
                logEvent(Log.connect, "MANUAL connect fresh state [\(diagnosticDeviceID(address))] \(state.rawValue)")
                connected = state == .connected
            }
            return connected && !Task.isCancelled && eligible() && power.isPoweredOn
        }

        if let wakeAllowance {
            succeeded = await coordinator.connectWithWakeAllowance(address: address, id: wakeAllowance, connect: connectDevice)
        } else {
            if manual {
                guard await coordinator.prepareManualConnection(address: address) else { return false }
            }
            succeeded = await connectDevice()
            if succeeded && manual { succeeded = coordinator.completeManualConnection(address: address) }
        }
        if succeeded {
            usage.markUsed(address)
            if recentlyBlockedDevice?.address == address {
                refresh()
                clearBlockedBadge()
            }
        }
        return succeeded
    }

    func connect(_ device: BTDevice) {
        cancelWakeConnections()
        let addr = device.address
        var succeeded = false
        runBusy(addr) {
            succeeded = await self.performConnection(address: addr, manual: true)
        } completion: {
            let success = succeeded && self.devices.first(where: { $0.address == addr })?.isConnected == true
            self.actionCompleted.send((addr, success, nil))
        }
    }

    func disconnect(_ device: BTDevice) {
        cancelWakeConnections()
        let addr = device.address
        coordinator.clearManualGrace(address: addr)
        runBusy(addr) { _ = await self.controller.manualDisconnect(address: addr) } completion: {
            let success = self.devices.first(where: { $0.address == addr })?.isConnected == false
            self.actionCompleted.send((addr, success, nil))
        }
    }

    func toggle(_ device: BTDevice) {
        device.isConnected ? disconnect(device) : connect(device)
    }

    /// Mark an address busy (drives the row spinner), run the op, then clear + refresh.
    /// The op's Task is tracked by address so `cancelConnects()` can abort it.
    private func runBusy(_ address: String, _ op: @escaping @MainActor () async -> Void,
                         completion: (@MainActor () -> Void)? = nil) {
        deviceOperations.run(address, operation: op, completion: completion)
    }

    /// Cancel current manual operations; replaced operations cannot settle newer UI state.
    func cancelConnects() { deviceOperations.cancelAll() }

    // MARK: - Login item

    func refreshLoginItem() {
        loginItemStatus = LoginItem.status
    }

    func setLoginAtStart(_ enabled: Bool) {
        loginItemError = LoginItem.setEnabled(enabled)
        loginItemStatus = LoginItem.status
    }

    func openLoginItemsSettings() {
        LoginItem.openSystemSettings()
    }

    func refreshNotificationAccess() {
        Task { await notifier.access.refresh() }
    }

    func requestNotificationAccess() {
        Task { _ = await notifier.access.requestIfNeeded() }
    }

    func setNotifyWhenBlocked(_ enabled: Bool) {
        settings.notifyWhenBlocked = enabled
        if enabled { requestNotificationAccess() }
    }

    func openNotificationSettings() {
        commands.send(.openNotificationSettings)
    }

    // MARK: - Diagnostics

    func exportDiagnostics() {
        Diagnostics.export { diagnosticsState() }
    }

    private func diagnosticsState() -> String {
        refresh()
        let deviceLines = devices.map { d in
            var line = "  [\(diagnosticDeviceID(d.address))] kind=\(d.kind) connected=\(d.isConnected) manualOnly=\(d.isBlocked)"
            if let b = d.battery { line += " battery=\(b.summary)" }
            return line
        }
        return """
        bluetoothPoweredOn: \(bluetoothPoweredOn)
        bluetoothAuthorized: \(bluetoothAuthorized)
        canTogglePower: \(canTogglePower)
        trayState: \(trayState)
        loginItem: \(loginItemStatus)
        hotkeyFailures: \(hotkeyFailures.count)
        restorePreviousAudioOutput: \(settings.restorePreviousAudioOutput)
        manualOnlyForAll: \(settings.manualOnlyForAll)
        manualOnly: \(blocklist.blocked.map(diagnosticDeviceID).sorted().joined(separator: ", "))
        disableBluetoothDuringSleep: \(settings.disableBluetoothDuringSleep)
        restoreConnectionsAfterWake: \(settings.restoreConnectionsAfterWake)
        alwaysConnectAfterWake: \(settings.alwaysConnectAfterWake)
        allowManualOnlyAfterWake: \(settings.allowManualOnlyAfterWake)
        wakeDevices: \(settings.wakeDevices.map(diagnosticDeviceID).sorted().joined(separator: ", "))
        \(coordinator.diagnosticsSummary())
        devices:
        \(deviceLines.joined(separator: "\n"))
        """
    }

    // MARK: - Hotkey actions

    /// Toggle connect/disconnect for the most-recently-used device. Returns the device it
    /// acted on (nil if there are none) so the caller can show a HUD for the same device.
    @discardableResult
    func toggleConnectMostRecentDevice() -> BTDevice? {
        guard let device = devices.max(by: { usage.lastUsed($0.address) < usage.lastUsed($1.address) })
        else { return nil }
        toggle(device)
        return device
    }

    /// Toggle connect/disconnect for a specific device by address.
    func toggleConnect(address: String) {
        guard let device = devices.first(where: { $0.address == normalizeAddress(address) })
        else { return }
        toggle(device)
    }
}
