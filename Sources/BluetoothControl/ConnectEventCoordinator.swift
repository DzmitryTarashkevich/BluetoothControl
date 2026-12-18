import Combine
import Foundation

/// Decides what to do when a device connects. Owns the manual-vs-auto distinction,
/// debounce, permitted sessions and reconnect rate limiting. The only place that triggers
/// a forced disconnect in normal operation.
///
/// Enforcement never relies on a single connect notification: whenever a check can't be
/// completed now (link not up yet, debounced, rate limited, disconnect failed) a recheck
/// is scheduled, and `sweepBlockedConnected()` (periodic, wake, power-on) catches anything
/// else (e.g. a missed notification). Every sweep respects permitted sessions.
@MainActor
final class ConnectEventCoordinator {
    enum Event {
        case stateChanged
        case blocked(address: String, name: String)
    }

    private let controller: BluetoothControlling
    private let blocklist: Blocklist
    private let settings: Settings
    private let notifier: BlockNotifying
    private let usage: UsageTracker
    private let clock: AppClock

    /// Connection/policy state changed, or a blocked auto-connect was confirmed disconnected.
    let events = PassthroughSubject<Event, Never>()

    // Manual-connect grace: a connect for this address before this instant is
    // treated as user-initiated (allowed). 60s comfortably spans a slow multi-phase
    // classic-audio handshake (A2DP→AVRCP) after a UI Connect.
    private var manualGraceUntil: [String: Date] = [:]
    let manualGraceWindow: TimeInterval = 60

    // Apple's pairing panel reveals its selection only on completion. Defer enforcement
    // for new devices until then, while keeping existing paired devices under policy.
    private var pairedBeforePairing: Set<String>?
    private var deferredPairingConnections: [String: String] = [:]

    // Hold only this wake's selected links until the wake action confirms them or ends.
    private var wakeAllowance: (id: UUID, addresses: Set<String>)?

    // Debounce: duplicate connect callbacks for the same address within this window are
    // not re-evaluated immediately; a recheck runs once the window has passed instead.
    private var lastHandled: [String: Date] = [:]
    let debounceWindow: TimeInterval = 2

    // Keep an independent rolling budget per device. A retry loop uses one slot,
    // even if the native disconnect takes several requests or cannot be confirmed.
    private var disconnectAttempts: [String: [TimeInterval]] = [:]
    private let disconnectLimit = 10
    private let attemptWindow: TimeInterval = 30
    private var stormNotified: [String: Date] = [:]
    private let stormNotifyInterval: TimeInterval = 600

    // In-flight forceDisconnect loops, so overlapping triggers (a connect event + a sweep)
    // don't run duplicate retry loops or use multiple slots for one retry loop.
    private var disconnecting: [String: Task<Void, Never>] = [:]
    // Only event-driven blocks offer Connect once. Carry that intent until the
    // disconnect completes, even if a sweep performs the next attempt.
    private var pendingBlockNotices: Set<String> = []
    private var unconfirmedDisconnects: Set<String> = []

    // Connections that are legitimately up and must not be dropped until they end:
    // connected at launch, connected while not blocked, or connected manually.
    // The value records the reason for logging. Cleared on disconnect.
    private var permittedSessions: [String: String] = [:]

    private var rechecks: [String: (task: AnyCancellable, waitsForBudget: Bool)] = [:]
    private var checkingConnections: [String: Task<Void, Never>] = [:]
    private var activeSweep: Task<Void, Never>?
    let linkSettleDelay: TimeInterval = 1.5
    let failedDisconnectRetryDelay: TimeInterval = 3

    init(controller: BluetoothControlling, blocklist: Blocklist, settings: Settings,
         notifier: BlockNotifying, usage: UsageTracker, clock: AppClock = SystemClock()) {
        self.controller = controller
        self.blocklist = blocklist
        self.settings = settings
        self.notifier = notifier
        self.usage = usage
        self.clock = clock
    }

    // MARK: - Manual intent

    /// Give a user-initiated connection time to establish one permitted session.
    func noteManualConnect(address: String) {
        let key = normalizeAddress(address)
        clearPendingBlock(key)
        manualGraceUntil[key] = clock.now.addingTimeInterval(manualGraceWindow)
        logEvent(Log.policy, "MANUAL connect requested [\(key)]; grace \(Int(manualGraceWindow))s")
    }

    /// Stop enforcement retries, then let any close already sent to Bluetooth settle.
    func prepareManualConnection(address: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        let key = normalizeAddress(address)
        noteManualConnect(address: key)
        guard let disconnect = disconnecting[key] else { return true }
        await disconnect.value
        guard !Task.isCancelled, manualGraceUntil[key] != nil else { return false }
        manualGraceUntil[key] = clock.now.addingTimeInterval(manualGraceWindow)
        return true
    }

    /// Drop any open grace window for an address (e.g. on an explicit block).
    func clearManualGrace(address: String) {
        manualGraceUntil[normalizeAddress(address)] = nil
    }

    func beginPairing() {
        pairedBeforePairing = Set(controller.enumeratePaired(includeBattery: false).map(\.address))
    }

    func finishPairing(pairedAddress: String?, systemReportedSuccess: Bool = false) {
        guard let pairedBeforePairing else { return }
        let reportedAddress = normalizeAddress(pairedAddress)
        var selected: String? = reportedAddress.isEmpty ? nil : reportedAddress
        if selected == nil, systemReportedSuccess {
            // The system picker can report success without returning a device.
            let currentPairs = Set(controller.enumeratePaired(includeBattery: false)
                .map(\.address).filter { !$0.isEmpty })
            let newPairs = currentPairs.subtracting(pairedBeforePairing)
            if newPairs.count == 1 { selected = newPairs.first }
            logEvent(Log.policy, "PAIRING result missing device — new pairs=\(newPairs.count) resolved=\(selected != nil)")
        }
        self.pairedBeforePairing = nil
        let deferred = deferredPairingConnections
        deferredPairingConnections.removeAll()
        // A system picker that also lists saved pairs must preserve their blocking rules.
        if let selected, !pairedBeforePairing.contains(selected) {
            noteManualConnect(address: selected)
            if controller.isConnected(selected) {
                connectEventReceived(address: selected, name: controller.name(of: selected))
            }
        }
        for (address, name) in deferred where address != selected {
            connectEventReceived(address: address, name: name)
        }
    }

    private func awaitsPairingResult(_ address: String) -> Bool {
        pairedBeforePairing?.contains(address) == false
    }

    private func isBlocked(_ address: String) -> Bool {
        settings.manualOnlyForAll || blocklist.isBlocked(address)
    }

    /// Battery attaches only to a connection that policy currently permits.
    func permitsBatteryRead(address: String) -> Bool {
        !shouldDisconnect(normalizeAddress(address))
    }

    func beginWakeAllowance(addresses: Set<String>) -> UUID {
        let id = UUID()
        let keys = Set(addresses.map(normalizeAddress))
        wakeAllowance = (id, keys)
        for key in keys { clearPendingBlock(key) }
        return id
    }

    func endWakeAllowance(_ id: UUID) {
        guard let allowance = wakeAllowance, allowance.id == id else { return }
        wakeAllowance = nil
        for address in allowance.addresses { recheckEndedWakeAllowance(address) }
    }

    func connectWithWakeAllowance(address: String, id: UUID, connect: () async -> Bool) async -> Bool {
        let key = normalizeAddress(address)
        guard !Task.isCancelled, hasWakeAllowance(key, id: id) else { return false }
        defer {
            if wakeAllowance?.id == id, wakeAllowance?.addresses.remove(key) != nil {
                recheckEndedWakeAllowance(key)
            }
        }
        // An earlier native close can't be recalled. Let it settle before checking the link.
        await disconnecting[key]?.value
        guard !Task.isCancelled, hasWakeAllowance(key, id: id),
              await connect(), !Task.isCancelled, hasWakeAllowance(key, id: id) else { return false }
        permitCurrentSession(address: key, reason: "wake exception")
        return true
    }

    private func hasWakeAllowance(_ key: String, id: UUID) -> Bool {
        wakeAllowance?.id == id && wakeAllowance?.addresses.contains(key) == true
    }

    private func recheckEndedWakeAllowance(_ key: String) {
        if shouldDisconnect(key) {
            scheduleRecheck(key, after: linkSettleDelay, reason: "wake allowance ended")
        }
    }

    // MARK: - Permitted sessions

    /// Mark the device's current connection as permitted until it disconnects (registers
    /// a disconnect watch). Used at launch, and when a connected device becomes blocked —
    /// blocking never drops an existing session. Confirmation consumes any grace
    /// even if the connect notification was missed.
    func permitCurrentSession(address: String, reason: String) {
        let key = normalizeAddress(address)
        clearPendingBlock(key)
        manualGraceUntil[key] = nil
        if permittedSessions[key] == nil {
            logEvent(Log.policy, "PERMIT session (\(reason)) — [\(key)]")
        }
        permittedSessions[key] = reason
        controller.observeDisconnect(address: key)
    }

    func isPermitted(_ address: String) -> Bool {
        permittedSessions[normalizeAddress(address)] != nil
    }

    /// A late result cannot grant a new session after the request's allowance was consumed or revoked.
    func completeManualConnection(address: String) -> Bool {
        let key = normalizeAddress(address)
        return confirmManualSession(key, now: clock.now) || permittedSessions[key] != nil || !isBlocked(key)
    }

    /// Promote a confirmed connection from temporary manual grace to a one-link session.
    private func confirmManualSession(_ key: String, now: Date) -> Bool {
        // A native close may still be settling on the previous link.
        guard disconnecting[key] == nil, let until = manualGraceUntil[key], until > now else { return false }
        lastHandled[key] = now
        usage.markUsed(key, at: now)
        permitCurrentSession(address: key, reason: "manual")
        return true
    }

    /// A watched device disconnected — end its permitted session so its next auto-connect
    /// is enforced normally.
    func deviceDisconnected(address: String) {
        let key = normalizeAddress(address)
        if disconnecting[key] == nil && !unconfirmedDisconnects.contains(key) {
            clearPendingBlock(key)
        }
        if let reason = permittedSessions.removeValue(forKey: key) {
            logEvent(Log.policy, "SESSION ended (\(reason)) — [\(key)]")
        }
        lastHandled[key] = nil
        events.send(.stateChanged)
    }

    // MARK: - Event handling

    func connectEventReceived(address: String, name: String) {
        let key = normalizeAddress(address)
        let now = clock.now
        pruneStaleState(now: now)
        defer { events.send(.stateChanged) }

        if isBlocked(key), awaitsPairingResult(key) {
            deferredPairingConnections[key] = name
            return
        }

        // The notification can precede the link reporting connected (or be spurious).
        // For a blocked device, look again shortly instead of trusting this one sample.
        guard controller.isConnected(key) else {
            if shouldDisconnect(key) {
                logEvent(Log.policy, "DEFER (not connected yet) — [\(diagnosticDeviceID(key))]; recheck in \(linkSettleDelay)s")
                pendingBlockNotices.insert(key)
                scheduleRecheck(key, after: linkSettleDelay, reason: "link settle")
            }
            return
        }
        controller.observeDisconnect(address: key)

        // Manual intent wins, even against the debounce: a connect inside an open
        // grace window (UI Connect) is user-initiated — allow it and consume the window.
        if confirmManualSession(key, now: now) { return }

        guard isBlocked(key) else {
            usage.markUsed(key, at: now)
            permitCurrentSession(address: key, reason: "not blocked")
            return
        }

        if let reason = permittedSessions[key] {
            log.info("Connect event for permitted session (\(reason, privacy: .public)) \(diagnosticDeviceID(key), privacy: .public)")
            return
        }

        guard shouldDisconnect(key) else { return }
        pendingBlockNotices.insert(key)

        // Debounce duplicate callbacks, but never drop them: re-evaluate once the window ends.
        if let last = lastHandled[key], now.timeIntervalSince(last) < debounceWindow {
            let wait = debounceWindow - now.timeIntervalSince(last)
            logEvent(Log.policy, "DEBOUNCE — [\(diagnosticDeviceID(key))]; recheck in \(String(format: "%.1f", wait))s")
            scheduleRecheck(key, after: wait, reason: "debounce")
            return
        }
        lastHandled[key] = now

        evaluateBlocked(key, name: name, trigger: "connect event")
    }

    /// Policy for a blocked + connected device that isn't a manual grace connect.
    private func evaluateBlocked(_ key: String, name: String, trigger: String) {
        guard disconnecting[key] == nil else { return }

        disconnecting[key] = Task {
            defer {
                disconnecting[key] = nil
                events.send(.stateChanged)
            }
            guard !Task.isCancelled, shouldDisconnect(key) else {
                clearPendingBlock(key)
                return
            }
            guard startDisconnectAttempt(key, name: name, trigger: trigger) else { return }
            logEvent(Log.policy, "BLOCK (\(trigger)) — [\(diagnosticDeviceID(key))]; disconnecting")
            let canNotify = !inStormQuietPeriod(key, now: clock.now)
            let finishActivity = Activity.bluetooth.begin("Disconnecting a blocked Bluetooth device")
            defer { finishActivity() }
            let result = await controller.forceDisconnect(address: key) { self.shouldDisconnect(key) }
            switch result {
            case .disconnected:
                logEvent(Log.policy, "DISCONNECT ok — [\(diagnosticDeviceID(key))]")
                guard !Task.isCancelled, shouldDisconnect(key) else { clearPendingBlock(key); return }
                reportConfirmedBlock(key, name: name, canNotify: canNotify)
            case .failed:
                logEvent(Log.policy, "DISCONNECT FAILED — [\(diagnosticDeviceID(key))]")
                if !Task.isCancelled, shouldDisconnect(key) {
                    unconfirmedDisconnects.insert(key)
                    scheduleRecheck(key, after: failedDisconnectRetryDelay, reason: "disconnect failed")
                } else {
                    clearPendingBlock(key)
                }
            case .cancelled:
                clearPendingBlock(key)
                logEvent(Log.policy, "DISCONNECT cancelled — [\(diagnosticDeviceID(key))]")
            }
        }
    }

    private func clearPendingBlock(_ key: String) {
        pendingBlockNotices.remove(key)
        unconfirmedDisconnects.remove(key)
    }

    private func reportConfirmedBlock(_ key: String, name: String, canNotify: Bool) {
        let wantsNotice = pendingBlockNotices.contains(key)
        clearPendingBlock(key)
        events.send(.blocked(address: key, name: name))
        if wantsNotice && canNotify {
            notifier.notifyBlocked(address: key, name: name, enabled: settings.notifyWhenBlocked)
        }
    }

    private func confirmedDisconnectedOnRecheck(_ key: String) {
        guard disconnecting[key] == nil else { return }
        if unconfirmedDisconnects.contains(key) && shouldDisconnect(key) {
            reportConfirmedBlock(key, name: controller.name(of: key),
                                 canNotify: !inStormQuietPeriod(key, now: clock.now))
        } else if rechecks[key] == nil {
            clearPendingBlock(key)
        }
    }

    /// Awaits the current checks and any disconnects they initiate.
    func waitForPendingDisconnects() async {
        while let task = activeSweep ?? checkingConnections.values.first ?? disconnecting.values.first {
            await task.value
        }
    }

    /// Disconnect every blocked device that is connected without a permitted session
    /// or manual grace. Run periodically, after wake and after
    /// Bluetooth powers on.
    func sweepBlockedConnected(reason: String) {
        guard activeSweep == nil else { return }
        pruneStaleState(now: clock.now)
        let devices = controller.enumeratePaired(includeBattery: false)
        let blockedDevices = devices.filter { isBlocked($0.address) }
        let blockedAddresses = Set(blockedDevices.map(\.address))
        pendingBlockNotices.formIntersection(blockedAddresses)
        unconfirmedDisconnects.formIntersection(blockedAddresses)
        for device in devices where !device.isConnected && !isBlocked(device.address) {
            endDisconnectedSession(address: device.address, reason: "seen disconnected by sweep")
        }
        guard !blockedDevices.isEmpty else { return }

        activeSweep = Task {
            defer {
                activeSweep = nil
                events.send(.stateChanged)
            }
            let states = await controller.refreshConnectionStates(addresses: blockedAddresses)
            guard !Task.isCancelled else { return }
            for device in blockedDevices {
                let address = device.address
                switch states[address] ?? .unknown {
                case .connected:
                    if awaitsPairingResult(address) {
                        deferredPairingConnections[address] = device.name
                        continue
                    }
                    if confirmManualSession(address, now: clock.now) { continue }
                    guard needsRecheck(address) else { continue }
                    evaluateBlocked(address, name: device.name,
                                    trigger: "sweep: \(reason)")
                case .disconnected:
                    confirmedDisconnectedOnRecheck(address)
                    endDisconnectedSession(address: address, reason: "seen disconnected by sweep")
                case .unknown:
                    break
                }
            }
        }
    }

    /// A confirmed adapter shutdown ends links even if their disconnect notifications are missed.
    func bluetoothPoweredOff() {
        activeSweep?.cancel()
        for task in checkingConnections.values { task.cancel() }
        for task in disconnecting.values { task.cancel() }
        rechecks.removeAll()
        pendingBlockNotices.removeAll()
        unconfirmedDisconnects.removeAll()
        wakeAllowance = nil
        manualGraceUntil.removeAll()
        pairedBeforePairing = nil
        deferredPairingConnections.removeAll()
        lastHandled.removeAll()
        for address in Array(permittedSessions.keys) {
            endDisconnectedSession(address: address, reason: "Bluetooth powered off")
        }
    }

    private func endDisconnectedSession(address: String, reason: String) {
        guard permittedSessions.removeValue(forKey: address) != nil else { return }
        logEvent(Log.policy, "SESSION ended (\(reason)) — [\(address)]")
        controller.forgetDisconnectObserver(address: address)
    }

    // MARK: - Rechecks

    private func scheduleRecheck(_ key: String, after delay: TimeInterval, reason: String,
                                 waitsForBudget: Bool = false) {
        // Duplicate callbacks must not push an already scheduled budget recheck back.
        guard rechecks[key]?.waitsForBudget != true else { return }
        let task = clock.schedule(after: delay + 0.05) { [weak self] in
            guard let self else { return }
            self.rechecks[key] = nil
            self.recheck(key, reason: reason)
        }
        rechecks[key] = (task, waitsForBudget)
    }

    var pendingRecheckCount: Int { rechecks.count }

    private func recheck(_ key: String, reason: String) {
        guard checkingConnections[key] == nil, needsRecheck(key) else { return }
        checkingConnections[key] = Task {
            defer {
                checkingConnections[key] = nil
                events.send(.stateChanged)
            }
            let states = await controller.refreshConnectionStates(addresses: [key])
            if states[key] == .disconnected && !Task.isCancelled {
                confirmedDisconnectedOnRecheck(key)
            }
            guard !Task.isCancelled, states[key] == .connected, needsRecheck(key) else { return }
            controller.observeDisconnect(address: key)
            lastHandled[key] = clock.now
            evaluateBlocked(key, name: controller.name(of: key),
                            trigger: "recheck: \(reason)")
        }
    }

    private func needsRecheck(_ key: String) -> Bool {
        disconnecting[key] == nil && shouldDisconnect(key)
    }

    private func shouldDisconnect(_ key: String) -> Bool {
        isBlocked(key) && permittedSessions[key] == nil
            && !awaitsPairingResult(key)
            && wakeAllowance?.addresses.contains(key) != true
            && (manualGraceUntil[key] ?? .distantPast) <= clock.now
    }

    // MARK: - Storm detection

    private func startDisconnectAttempt(_ address: String, name: String, trigger: String) -> Bool {
        let now = clock.elapsed
        var attempts = disconnectAttempts[address, default: []].filter { now - $0 < attemptWindow }
        if attempts.count == disconnectLimit, let oldest = attempts.first {
            let wait = oldest + attemptWindow - now
            logEvent(Log.policy, "STORM limit \(disconnectLimit) in \(Int(attemptWindow))s — [\(diagnosticDeviceID(address))]; disconnect deferred \(Int(wait.rounded(.up)))s (\(trigger))")
            scheduleRecheck(address, after: wait, reason: "disconnect budget available", waitsForBudget: true)
            if !inStormQuietPeriod(address, now: clock.now) {
                stormNotified[address] = clock.now
                notifier.notifyStorm(name: name, enabled: settings.notifyWhenBlocked)
            }
            return false
        }
        attempts.append(now)
        disconnectAttempts[address] = attempts
        return true
    }

    private func inStormQuietPeriod(_ address: String, now: Date) -> Bool {
        guard let last = stormNotified[address] else { return false }
        return now.timeIntervalSince(last) < stormNotifyInterval
    }

    /// Drop stale bookkeeping so the per-address dictionaries don't grow unbounded
    /// over a long-running session.
    private func pruneStaleState(now: Date) {
        manualGraceUntil = manualGraceUntil.filter { $0.value > now }
        lastHandled = lastHandled.filter { now.timeIntervalSince($0.value) < attemptWindow }
        stormNotified = stormNotified.filter { now.timeIntervalSince($0.value) < stormNotifyInterval }
        let elapsed = clock.elapsed
        disconnectAttempts = disconnectAttempts.filter { entry in
            entry.value.contains { elapsed - $0 < attemptWindow }
        }
    }

    /// Snapshot of in-memory policy state for diagnostics export.
    func diagnosticsSummary() -> String {
        let now = clock.now
        func fmt(_ d: [String: Date]) -> String {
            d.filter { $0.value > now }
                .map { "\($0.key) (\(Int($0.value.timeIntervalSince(now)))s)" }
                .sorted().joined(separator: ", ")
        }
        let elapsed = clock.elapsed
        let recentAttempts = disconnectAttempts.compactMap { address, times -> String? in
            let count = times.count { elapsed - $0 < attemptWindow }
            return count > 0 ? "\(diagnosticDeviceID(address)) (\(count)/\(disconnectLimit))" : nil
        }.sorted().joined(separator: ", ")
        return """
        permittedSessions: \(permittedSessions.map { "\($0.key) (\($0.value))" }.sorted().joined(separator: ", "))
        wakeAllowance: \(wakeAllowance?.addresses.map(diagnosticDeviceID).sorted().joined(separator: ", ") ?? "")
        manualGrace: \(fmt(manualGraceUntil))
        recentDisconnectAttempts: \(recentAttempts)
        disconnecting: \(disconnecting.keys.sorted().joined(separator: ", "))
        pendingRechecks: \(rechecks.keys.sorted().joined(separator: ", "))
        """
    }
}
