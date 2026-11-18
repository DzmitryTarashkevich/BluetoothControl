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
    /// Temporary settings preview; never changes Bluetooth or persists across launches.
    @Published var trayPreviewEnabled = false {
        didSet { updateTrayPreview() }
    }
    @Published private(set) var trayPreviewState: TrayState = .idle
    private var trayPreviewTask: Task<Void, Never>?

    private func updateTrayPreview() {
        trayPreviewTask?.cancel()
        trayPreviewTask = nil
        guard trayPreviewEnabled else { return }
        trayPreviewState = .idle
        trayPreviewTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.trayPreviewState = self.trayPreviewState.nextPreview
            }
        }
    }
    @Published private(set) var loginItemStatus: LoginItem.Status
    @Published private(set) var loginItemError: String?
    /// Hotkey actions the system refused to register (mirrored from HotKeyCenter).
    @Published var hotkeyFailures: Set<HotKeyAction> = []

    /// Bumped when the menu is opened from the keyboard, so MenuContentView moves keyboard
    /// focus onto the device list. A counter, not a Bool, so repeated opens re-trigger it.
    @Published private(set) var keyboardFocusRequest = 0

    /// Bumped on menu close and at the start of every open to clear the keyboard highlight
    /// in MenuContentView — otherwise the focused-row pill could persist into a mouse-open.
    @Published private(set) var clearHighlightRequest = 0

    enum Command { case openSettings, openBluetoothSettings, openPrivacySettings }

    /// UI-originated requests the app shell (AppDelegate) carries out.
    let commands = PassthroughSubject<Command, Never>()
    /// A connect/disconnect finished: (address, reached the expected state).
    let actionCompleted = PassthroughSubject<(address: String, success: Bool), Never>()
    /// Wake connections use the same status pop-up as device shortcuts.
    let wakeBluetoothPowerRequested = PassthroughSubject<Void, Never>()
    let wakeConnectionStarted = PassthroughSubject<BTDevice, Never>()
    let wakeConnectionsPaused = PassthroughSubject<Void, Never>()
    /// The Bluetooth power state actually changed (settled).
    let bluetoothPowerChanged = PassthroughSubject<Bool, Never>()

    let settings: Settings   // observed directly by the views

    private let controller: BluetoothController
    private let blocklist: Blocklist
    private let coordinator: ConnectEventCoordinator
    private let usage: UsageTracker
    private let power: BluetoothPowerController
    private var cancellables: Set<AnyCancellable> = []
    private var refreshTimer: Timer?
    private let deviceOperations = DeviceOperationRunner()
    private var wakeTask: Task<Void, Never>?
    private var sleepSnapshot: (powered: Bool, connected: Set<String>)?
    @Published private(set) var wakeSelectionNotice: String?
    private var wakeNoticeTask: Task<Void, Never>?


    /// When the last auto-connect was intercepted; drives the transient tray badge.
    private var lastBlockedAt: Date?
    private let blockedBadgeDuration: TimeInterval = 8
    private var blockedBadgeTask: Task<Void, Never>?

    init(controller: BluetoothController, blocklist: Blocklist,
         coordinator: ConnectEventCoordinator, settings: Settings, usage: UsageTracker,
         power: BluetoothPowerController, notifier: Notifier) {
        self.controller = controller
        self.blocklist = blocklist
        self.coordinator = coordinator
        self.settings = settings
        self.usage = usage
        self.power = power
        self.loginItemStatus = LoginItem.status
        self.bluetoothPoweredOn = power.isPoweredOn
        self.bluetoothAuthorized = power.isAuthorized
        self.canTogglePower = power.canTogglePower

        deviceOperations.onChange = { [weak self] in self?.refresh() }
        controller.batteryChanged = { [weak self] in self?.refresh() }

        power.changes
            .sink { [weak self] in self?.powerStateChanged() }
            .store(in: &cancellables)
        coordinator.events
            .sink { [weak self] event in
                guard let self else { return }
                if case .blocked = event { self.noteBlocked() }
                self.refresh()
            }
            .store(in: &cancellables)
        notifier.allowRequests
            .sink { [weak self] address in self?.allowFromNotification(address: address) }
            .store(in: &cancellables)
        notifier.connectOnceRequests
            .sink { [weak self] address in
                guard let self, let device = self.devices.first(where: { $0.address == normalizeAddress(address) }), !device.isConnected else { return }
                self.connect(device)
            }.store(in: &cancellables)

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
        if wasOn && !bluetoothPoweredOn { cancelConnects(); cancelWakeConnections() }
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
                            allowanceRemaining: coordinator.allowanceRemaining(address: $0.address),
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

    /// An auto-connect was intercepted: show the transient tray badge.
    private func noteBlocked() {
        lastBlockedAt = Date()
        updateTrayState()
        blockedBadgeTask?.cancel()
        blockedBadgeTask = Task { [weak self, blockedBadgeDuration] in
            try? await Task.sleep(for: .seconds(blockedBadgeDuration))
            guard !Task.isCancelled else { return }
            self?.updateTrayState()
        }
    }

    private func updateTrayState() {
        let state: TrayState
        if !bluetoothAuthorized {
            state = .unauthorized
        } else if !bluetoothPoweredOn {
            state = .off
        } else if let at = lastBlockedAt, Date().timeIntervalSince(at) < blockedBadgeDuration {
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

    /// Blocking does NOT disconnect a current session — it only affects future
    /// auto-connects. Clearing grace/allowance windows makes the block take effect cleanly.
    private func applyBlock(_ shouldBlock: Bool, to device: BTDevice) {
        blocklist.setBlocked(shouldBlock, address: device.address)
        guard shouldBlock else { return }
        coordinator.clearManualGrace(address: device.address)
        coordinator.clearAllowance(address: device.address)
        if device.isConnected {
            coordinator.permitCurrentSession(address: device.address, reason: "connected when blocked")
        }
    }

    /// Grant a temporary standing allowance without removing the device from the blocklist.
    func allowFor(_ duration: TimeInterval, device: BTDevice) {
        coordinator.allow(address: device.address, for: duration)
        refresh()
    }

    /// "Allow" from the block notification: 1-hour allowance, then a normal manual connect.
    private func allowFromNotification(address: String) {
        coordinator.allow(address: address, for: 3600)
        refresh()
        guard let device = devices.first(where: { $0.address == normalizeAddress(address) }),
              !device.isConnected else { return }
        connect(device)
    }

    /// Clear all active timed-allowance windows (called when the feature is disabled in settings).
    func clearAllTimedPasses() {
        coordinator.clearAllAllowances()
        refresh()
    }

    /// Cancel the timed-allowance window for a single device.
    func clearTimedPass(device: BTDevice) {
        coordinator.clearAllowance(address: device.address)
        refresh()
    }

    /// Header toggle: if everything is already blocked, allow all; otherwise block all.
    func toggleBlockAll() {
        let blockEverything = !settings.manualOnlyForAll
        cancelWakeConnections()
        if blockEverything {
            coordinator.clearAllAllowances()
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
        // A duplicate sleep notification must not replace the pre-sleep snapshot.
        guard sleepSnapshot == nil else { return }
        let connected = power.isPoweredOn ? Set(controller.enumeratePaired().filter(\.isConnected).map(\.address)) : []
        sleepSnapshot = (power.isPoweredOn, connected)
    }

    func connectSelectedAfterWake() {
        guard let snapshot = sleepSnapshot else { return }
        sleepSnapshot = nil
        let targets = wakeTargets(beforeSleep: snapshot.connected)
        guard !targets.isEmpty else { return }
        let finishActivity = Activity.bluetooth.begin("Reconnecting Bluetooth devices after wake")
        wakeTask = Task { [weak self] in
            defer { finishActivity() }
            guard let self else { return }
            // Bring up the adapter once before launching concurrent device requests.
            if !self.power.isPoweredOn {
                self.wakeBluetoothPowerRequested.send()
                guard await self.power.powerOnAndWait(), !Task.isCancelled else { return }
            }
            await WakeConnectionRunner.run(targets) { [weak self] address in
                guard let self, !Task.isCancelled else { return }
                await self.performConnection(address: address, manual: false) {
                    self.wakeTargets(beforeSleep: snapshot.connected).contains(address)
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
        wakeTask?.cancel()
        wakeTask = nil
    }

    /// Transport and adapter readiness are shared; only manual actions grant a policy exception.
    private func performConnection(address: String, manual: Bool,
                                   eligible: () -> Bool = { true }) async {
        guard !Task.isCancelled, eligible(), power.isAuthorized,
              let device = controller.enumeratePaired().first(where: { $0.address == address }),
              !power.isPoweredOn || !device.isConnected else { return }
        var succeeded = false
        if !manual, let displayDevice = devices.first(where: { $0.address == address }) {
            var connectingDevice = displayDevice
            connectingDevice.isConnected = false
            wakeConnectionStarted.send(connectingDevice)
        }
        defer {
            if !manual { actionCompleted.send((address, succeeded)) }
        }
        if !power.isPoweredOn {
            guard await power.powerOnAndWait(), !Task.isCancelled, eligible() else { return }
        }
        guard !Task.isCancelled, eligible(), power.isPoweredOn else { return }
        let policyException = manual || settings.allowManualOnlyAfterWake
        if policyException { coordinator.noteManualConnect(address: address) }
        if await controller.manualConnect(address: address), !Task.isCancelled, eligible() {
            succeeded = true
            usage.markUsed(address)
            if policyException { coordinator.permitCurrentSession(address: address, reason: manual ? "manual" : "wake exception") }
        }
    }

    func connect(_ device: BTDevice) {
        cancelWakeConnections()
        let addr = device.address
        runBusy(addr) {
            await self.performConnection(address: addr, manual: true)
        } completion: {
            let success = self.devices.first(where: { $0.address == addr })?.isConnected == true
            self.actionCompleted.send((addr, success))
        }
    }

    func disconnect(_ device: BTDevice) {
        cancelWakeConnections()
        let addr = device.address
        runBusy(addr) { await self.controller.manualDisconnect(address: addr) } completion: {
            let success = self.devices.first(where: { $0.address == addr })?.isConnected == false
            self.actionCompleted.send((addr, success))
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

    // MARK: - Diagnostics

    func exportDiagnostics() {
        refresh()
        let deviceLines = devices.map { d in
            var line = "  [\(diagnosticDeviceID(d.address))] kind=\(d.kind) connected=\(d.isConnected) manualOnly=\(d.isBlocked)"
            if let b = d.battery { line += " battery=\(b.summary)" }
            if let a = d.allowanceRemaining { line += " allowance=\(Int(a))s" }
            return line
        }
        let state = """
        bluetoothPoweredOn: \(bluetoothPoweredOn)
        bluetoothAuthorized: \(bluetoothAuthorized)
        canTogglePower: \(canTogglePower)
        trayState: \(trayState)
        loginItem: \(loginItemStatus)
        hotkeyFailures: \(hotkeyFailures.count)
        manualOnly: \(blocklist.blocked.sorted().joined(separator: ", "))
        \(coordinator.diagnosticsSummary())
        devices:
        \(deviceLines.joined(separator: "\n"))
        """
        Diagnostics.export(state: state)
    }

    func revealLogs() {
        Diagnostics.revealLogs()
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
