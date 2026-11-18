import Combine
import Foundation

/// Decides what to do when a device connects. Owns the manual-vs-auto distinction,
/// debounce, permitted sessions and reconnect-storm backoff. The only place that triggers
/// a forced disconnect in normal operation.
///
/// Enforcement never relies on a single connect notification: whenever a check can't be
/// completed now (link not up yet, debounced, storm cooldown, disconnect failed) a recheck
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

    /// Connection/policy state changed (refresh the UI) or an auto-connect was intercepted.
    let events = PassthroughSubject<Event, Never>()

    // Manual-connect grace: a connect for this address before this instant is
    // treated as user-initiated (allowed). 60s comfortably spans a slow multi-phase
    // classic-audio handshake (A2DP→AVRCP) after a UI Connect.
    private var manualGraceUntil: [String: Date] = [:]
    let manualGraceWindow: TimeInterval = 60

    // Standing allowance: a per-device "don't enforce blocking until T" window. Unlike
    // manualGraceUntil this is read but NOT consumed — every connect within the window
    // is allowed. The device stays in the blocklist; enforcement is merely suspended.
    private var allowUntil: [String: Date] = [:]

    // Debounce: duplicate connect callbacks for the same address within this window are
    // not re-evaluated immediately; a recheck runs once the window has passed instead.
    private var lastHandled: [String: Date] = [:]
    let debounceWindow: TimeInterval = 2

    // Reconnect-storm backoff: if a device keeps coming back, pause for a while (and warn
    // once), then disconnect it again if it is still connected. The pause only delays
    // enforcement; it never leaves a blocked device connected.
    private var disconnectAttempts: [String: [Date]] = [:]
    let stormThreshold = 3
    let stormWindow: TimeInterval = 30
    private var stormCooldownUntil: [String: Date] = [:]
    let stormCooldown: TimeInterval = 15
    private var stormNotified: [String: Date] = [:]
    private let stormNotifyInterval: TimeInterval = 600

    // In-flight forceDisconnect loops, so overlapping triggers (a connect event + a sweep)
    // don't run duplicate retry loops or double-count toward the storm threshold.
    private var disconnecting: [String: Task<Void, Never>] = [:]

    // Connections that are legitimately up and must not be dropped until they end:
    // connected at launch, connected while not blocked, manual connects and connects
    // inside an allowance. Value = reason, for logs. Cleared on disconnect.
    private var permittedSessions: [String: String] = [:]

    private var rechecks: [String: AnyCancellable] = [:]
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

    /// Open a manual-connect grace window for an address. Called right before a
    /// manual `openConnection()` so the resulting connect isn't treated as auto.
    func noteManualConnect(address: String) {
        let key = normalizeAddress(address)
        manualGraceUntil[key] = clock.now.addingTimeInterval(manualGraceWindow)
        logEvent(Log.policy, "MANUAL connect requested [\(key)]; grace \(Int(manualGraceWindow))s")
    }

    /// Drop any open grace window for an address (e.g. on an explicit block).
    func clearManualGrace(address: String) {
        manualGraceUntil[normalizeAddress(address)] = nil
    }

    // MARK: - Standing allowance

    /// Suspend auto-connect enforcement for `duration` seconds without removing the
    /// device from the blocklist.
    func allow(address: String, for duration: TimeInterval) {
        let key = normalizeAddress(address)
        allowUntil[key] = clock.now.addingTimeInterval(duration)
        logEvent(Log.policy, "ALLOW window \(Int(duration))s — [\(key)]")
        events.send(.stateChanged)
    }

    /// Remaining allowance in seconds, or nil if none / expired.
    func allowanceRemaining(address: String) -> TimeInterval? {
        guard let until = allowUntil[normalizeAddress(address)] else { return nil }
        let remaining = until.timeIntervalSince(clock.now)
        return remaining > 0 ? remaining : nil
    }

    /// Drop any standing allowance (e.g. when the user explicitly re-blocks).
    func clearAllowance(address: String) {
        allowUntil[normalizeAddress(address)] = nil
    }

    func clearAllAllowances() { allowUntil.removeAll() }

    private func isBlocked(_ address: String) -> Bool {
        settings.manualOnlyForAll || blocklist.isBlocked(address)
    }

    /// Battery attaches only to a connection that policy currently permits.
    func permitsBatteryRead(address: String) -> Bool {
        let key = normalizeAddress(address)
        return !isBlocked(key) || isPermitted(key)
            || (manualGraceUntil[key] ?? .distantPast) > clock.now
            || allowanceRemaining(address: key) != nil
    }

    // MARK: - Permitted sessions

    /// Mark the device's current connection as permitted until it disconnects (registers
    /// a disconnect watch). Used at launch, and when a connected device becomes blocked —
    /// blocking never drops an existing session.
    func permitCurrentSession(address: String, reason: String) {
        let key = normalizeAddress(address)
        if permittedSessions[key] == nil {
            logEvent(Log.policy, "PERMIT session (\(reason)) — [\(key)]")
        }
        permittedSessions[key] = reason
        controller.observeDisconnect(address: key)
    }

    func isPermitted(_ address: String) -> Bool {
        permittedSessions[normalizeAddress(address)] != nil
    }

    /// A watched device disconnected — end its permitted session so its next auto-connect
    /// is enforced normally.
    func deviceDisconnected(address: String) {
        let key = normalizeAddress(address)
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

        // The notification can precede the link reporting connected (or be spurious).
        // For a blocked device, look again shortly instead of trusting this one sample.
        guard controller.isConnected(key) else {
            if isBlocked(key) {
                logEvent(Log.policy, "DEFER (not connected yet) — [\(diagnosticDeviceID(key))]; recheck in \(linkSettleDelay)s")
                scheduleRecheck(key, after: linkSettleDelay, reason: "link settle")
            }
            return
        }
        controller.observeDisconnect(address: key)

        // Manual intent wins, even against the debounce: a connect inside an open
        // grace window (UI Connect) is user-initiated — allow it and consume the window.
        if let until = manualGraceUntil[key], until > now {
            manualGraceUntil[key] = nil
            lastHandled[key] = now
            usage.markUsed(key, at: now)
            if isBlocked(key) {
                logEvent(Log.policy, "ALLOW (manual grace) — [\(diagnosticDeviceID(key))]")
            }
            permitCurrentSession(address: key, reason: "manual")
            return
        }

        guard isBlocked(key) else {
            usage.markUsed(key, at: now)
            permitCurrentSession(address: key, reason: "not blocked")
            return
        }

        if let reason = permittedSessions[key] {
            log.info("Connect event for permitted session (\(reason, privacy: .public)) \(diagnosticDeviceID(key), privacy: .public)")
            return
        }

        // Debounce duplicate callbacks, but never drop them: re-evaluate once the window ends.
        if let last = lastHandled[key], now.timeIntervalSince(last) < debounceWindow {
            let wait = debounceWindow - now.timeIntervalSince(last)
            logEvent(Log.policy, "DEBOUNCE — [\(diagnosticDeviceID(key))]; recheck in \(String(format: "%.1f", wait))s")
            scheduleRecheck(key, after: wait, reason: "debounce")
            return
        }
        lastHandled[key] = now

        evaluateBlocked(key, name: name, now: now, trigger: "connect event", notify: true)
    }

    /// Policy for a blocked + connected device that isn't a manual grace connect.
    private func evaluateBlocked(_ key: String, name: String, now: Date, trigger: String, notify: Bool) {
        // Standing allowance: the session stays permitted until it ends, so expiry never
        // yanks a device mid-use.
        if let until = allowUntil[key], until > now {
            usage.markUsed(key, at: now)
            logEvent(Log.policy, "ALLOW (standing window, \(Int(until.timeIntervalSince(now)))s left) — [\(diagnosticDeviceID(key))]")
            permitCurrentSession(address: key, reason: "allowance")
            return
        }

        if let cooldown = stormCooldownUntil[key], cooldown > now {
            let wait = cooldown.timeIntervalSince(now)
            logEvent(Log.policy, "STORM cooldown — [\(diagnosticDeviceID(key))]; disconnect deferred \(Int(wait.rounded(.up)))s (\(trigger))")
            scheduleRecheck(key, after: wait, reason: "storm cooldown end")
            return
        }

        logEvent(Log.policy, "BLOCK (\(trigger)) — [\(diagnosticDeviceID(key))]; disconnecting")
        if notify {
            notifier.notifyBlocked(address: key, name: name,
                                   enabled: settings.notifyWhenBlocked && !inStormQuietPeriod(key, now: now))
        }
        events.send(.blocked(address: key, name: name))
        enforceDisconnect(address: key, name: name)
    }

    /// Force-disconnect a now-connected blocked device.
    func enforceDisconnect(address: String, name: String) {
        let key = normalizeAddress(address)
        guard disconnecting[key] == nil else {
            log.info("Disconnect already in flight for \(diagnosticDeviceID(key), privacy: .public)")
            return
        }
        // Count the attempt (not just successes) so a device that refuses to stay
        // disconnected still trips the storm backoff instead of looping forever.
        recordAttempt(key, name: name)
        let finishActivity = Activity.bluetooth.begin("Disconnecting a blocked Bluetooth device")
        disconnecting[key] = Task {
            defer { finishActivity() }
            let ok = await controller.forceDisconnect(address: key)
            disconnecting[key] = nil
            logEvent(Log.policy, "DISCONNECT \(ok ? "ok" : "FAILED") — [\(diagnosticDeviceID(key))]")
            if !ok { scheduleRecheck(key, after: failedDisconnectRetryDelay, reason: "disconnect failed") }
            events.send(.stateChanged)
        }
    }

    /// Awaits every in-flight forced disconnect (tests, diagnostics).
    func waitForPendingDisconnects() async {
        while let task = disconnecting.values.first {
            await task.value
        }
    }

    /// Disconnect every blocked device that is connected without a permitted session
    /// (and isn't within a grace/allowance window). Run periodically, after wake and after
    /// Bluetooth powers on.
    func sweepBlockedConnected(reason: String) {
        let now = clock.now
        pruneStaleState(now: now)
        for d in controller.enumeratePaired(includeBattery: false) {
            if !d.isConnected {
                if permittedSessions.removeValue(forKey: d.address) != nil {
                    logEvent(Log.policy, "SESSION ended (seen disconnected by sweep) — [\(d.address)]")
                    controller.forgetDisconnectObserver(address: d.address)
                }
                continue
            }
            guard isBlocked(d.address), disconnecting[d.address] == nil,
                  permittedSessions[d.address] == nil else { continue }
            if let until = manualGraceUntil[d.address], until > now { continue }
            evaluateBlocked(d.address, name: d.name, now: now, trigger: "sweep: \(reason)", notify: false)
        }
    }

    // MARK: - Rechecks

    private func scheduleRecheck(_ key: String, after delay: TimeInterval, reason: String) {
        rechecks[key] = clock.schedule(after: delay + 0.05) { [weak self] in
            guard let self else { return }
            self.rechecks[key] = nil
            self.recheck(key, reason: reason)
        }
    }

    var pendingRecheckCount: Int { rechecks.count }

    private func recheck(_ key: String, reason: String) {
        let now = clock.now
        guard isBlocked(key), controller.isConnected(key),
              disconnecting[key] == nil, permittedSessions[key] == nil else { return }
        if let until = manualGraceUntil[key], until > now { return }
        lastHandled[key] = now
        evaluateBlocked(key, name: controller.name(of: key), now: now,
                        trigger: "recheck: \(reason)", notify: false)
    }

    // MARK: - Storm detection

    private func recordAttempt(_ address: String, name: String) {
        let now = clock.now
        var times = (disconnectAttempts[address] ?? []).filter { now.timeIntervalSince($0) < stormWindow }
        times.append(now)
        disconnectAttempts[address] = times
        if times.count >= stormThreshold {
            stormCooldownUntil[address] = now.addingTimeInterval(stormCooldown)
            disconnectAttempts[address] = []
            logEvent(Log.policy, "STORM backoff \(Int(stormCooldown))s — [\(diagnosticDeviceID(address))]: "
                + "\(times.count) disconnects in \(Int(stormWindow))s")
            if !inStormQuietPeriod(address, now: now) {
                stormNotified[address] = now
                notifier.notifyStorm(name: name, enabled: settings.notifyWhenBlocked)
            }
        }
    }

    private func inStormQuietPeriod(_ address: String, now: Date) -> Bool {
        guard let last = stormNotified[address] else { return false }
        return now.timeIntervalSince(last) < stormNotifyInterval
    }

    /// Drop stale bookkeeping so the per-address dictionaries don't grow unbounded
    /// over a long-running session.
    private func pruneStaleState(now: Date) {
        manualGraceUntil = manualGraceUntil.filter { $0.value > now }
        allowUntil = allowUntil.filter { $0.value > now }
        lastHandled = lastHandled.filter { now.timeIntervalSince($0.value) < stormWindow }
        stormCooldownUntil = stormCooldownUntil.filter { $0.value > now }
        stormNotified = stormNotified.filter { now.timeIntervalSince($0.value) < stormNotifyInterval }
        disconnectAttempts = disconnectAttempts.filter { entry in
            entry.value.contains { now.timeIntervalSince($0) < stormWindow }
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
        return """
        permittedSessions: \(permittedSessions.map { "\($0.key) (\($0.value))" }.sorted().joined(separator: ", "))
        manualGrace: \(fmt(manualGraceUntil))
        allowances: \(fmt(allowUntil))
        stormCooldown: \(fmt(stormCooldownUntil))
        disconnecting: \(disconnecting.keys.sorted().joined(separator: ", "))
        pendingRechecks: \(rechecks.keys.sorted().joined(separator: ", "))
        """
    }
}
