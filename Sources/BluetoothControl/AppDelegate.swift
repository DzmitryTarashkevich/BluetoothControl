import AppKit
import BluetoothPairingUI
import Combine
import IOBluetoothUI
import SwiftUI

/// App shell: builds the object graph, owns the status item / dropdown panel / Settings
/// window / hotkeys, and subscribes to `AppState` (the single source of truth) for
/// everything it renders. Single-instance enforcement happens in main.swift, before this
/// object exists.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let wakeObserver: WakeObserver
    private let blocklist: Blocklist
    private let settings: Settings
    private let notifier: AppNotifying
    private let controller: BluetoothDeviceControlling
    private let power: BluetoothPowerControlling
    private let audioOutputRestoration: AudioOutputRestoration
    private lazy var sleepBluetooth = SleepBluetoothCoordinator { [weak self] on in
        guard let self else { return }
        if on && !self.power.isPoweredOn { self.hud.showBluetoothHUD(currentlyOn: false) }
        self.power.setPower(on)
    }
    let coordinator: ConnectEventCoordinator
    let appState: AppState
    private let hud: HUDCoordinator
    private lazy var hotKeyCenter = HotKeyCenter()
    private let updates = UpdateController()
    private let settingsWindow: SettingsWindowController
    private let host: NSHostingView<MenuContentView>
    private let panel: DropdownPanel

    private var statusItem: NSStatusItem?
    private var pairingPanelOpen = false
    private var clickMonitor: Any?
    /// True only while a recorder field is actively capturing a keystroke; global hotkeys
    /// are suspended during this window so the recorder can capture any combo.
    private var hotkeyRecording = false
    /// Screen point the panel's top-left is pinned to (just under the status item). The
    /// panel resizes itself to fit SwiftUI content; we re-pin to this on every resize so
    /// the top edge stays put instead of the window growing/centering downward.
    private var panelTopLeft: NSPoint = .zero
    private var cancellables: Set<AnyCancellable> = []
    private var wakeSubscriptions: Set<AnyCancellable> = []

    override convenience init() {
        self.init(controller: BluetoothController(), power: BluetoothPowerController(),
                  notifier: Notifier(), defaults: .standard, clock: SystemClock())
    }

    /// Assembles the same app and views with either macOS services or test substitutes.
    init(controller: BluetoothDeviceControlling, power: BluetoothPowerControlling,
         notifier: AppNotifying, defaults: UserDefaults, clock: AppClock,
         wakeNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         audioRouting: AudioOutputRouting = CoreAudioOutput()) {
        self.controller = controller
        self.power = power
        audioOutputRestoration = AudioOutputRestoration(routing: audioRouting, clock: clock)
        self.notifier = notifier
        wakeObserver = WakeObserver(notificationCenter: wakeNotifications, clock: clock)
        blocklist = Blocklist(defaults: defaults)
        settings = Settings(defaults: defaults)
        let usage = UsageTracker(defaults: defaults)
        let coordinator = ConnectEventCoordinator(controller: controller, blocklist: blocklist,
                                                  settings: settings, notifier: notifier, usage: usage, clock: clock)
        self.coordinator = coordinator
        controller.batteryReadAllowed = { [weak coordinator] in coordinator?.permitsBatteryRead(address: $0) ?? false }
        let appState = AppState(controller: controller, blocklist: blocklist,
                                coordinator: coordinator, settings: settings, usage: usage,
                                power: power, notifier: notifier, clock: clock)
        self.appState = appState
        hud = HUDCoordinator(settings: settings)
        settingsWindow = SettingsWindowController(appState: appState, updates: updates)
        host = Self.makeHost(appState: appState, updates: updates)
        panel = Self.makePanel(content: host)
        super.init()
        host.rootView.showUpdate = { [weak self] in
            self?.closePanel()
            self?.updates.checkForUpdates()
        }
        hud.menuFrame = { [weak self] in
            guard let panel = self?.panel, panel.isVisible else { return nil }
            return panel.frame
        }
        controller.deviceConnected = { [weak coordinator] address, name in
            coordinator?.connectEventReceived(address: address, name: name)
        }
        controller.deviceDisconnected = { [weak coordinator] address in
            coordinator?.deviceDisconnected(address: address)
        }
        controller.deviceNameChanged = { [weak appState] in appState?.refresh() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // A Settings window can remain key while another app is active.
        appState.refreshNotificationAccess()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        power.start()
        notifier.setUp(isEnabled: { [weak settings] in settings?.notifyWhenBlocked ?? false })
        installMainMenu()

        // Don't disconnect devices that are already connected at launch (e.g. when we
        // start at login while headphones are in use). Their sessions are permitted until
        // they drop once; only then does the block apply to their next auto-connect.
        for d in controller.enumeratePaired(includeBattery: false) where d.isConnected {
            coordinator.permitCurrentSession(
                address: d.address,
                reason: blocklist.isBlocked(d.address) ? "connected at launch" : "not blocked")
        }
        controller.startObservingConnections()

        startObservingSleepAndWake()
        startHousekeeping()

        subscribeToAppState()
        setUpHotKeys()
        setUpStatusItem()
        panel.delegate = self
        panel.onPairDevice = { [weak self] in self?.appState.pairDevice() }
        panel.onOpenSettings = { [weak self] in self?.appState.openSettings() }
        panel.onOpenBluetoothSettings = { [weak self] in self?.appState.openBluetoothSettings() }
        panel.onCancel = { [weak self] in self?.closePanel() }

        appState.refresh()
        updates.start()
        if ProcessInfo.processInfo.environment["BTGATE_OPEN_SETTINGS_ON_LAUNCH"] == "1" {
            settingsWindow.show()
        }
        // Opt-in for visual verification of this otherwise windowless menu-bar app.
        if ProcessInfo.processInfo.environment["BTGATE_OPEN_MENU_ON_LAUNCH"] == "1" {
            DispatchQueue.main.async { [weak self] in self?.openMenuWhenReady(attempts: 5) }
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        logEvent(Log.core, "LAUNCH v\(version) — \(appState.devices.count) paired devices; "
            + "connected=\(appState.devices.filter(\.isConnected).map(\.address)); "
            + "blocked=\(blocklist.blocked.sorted())")
    }

    func applicationWillTerminate(_ notification: Notification) {
        logEvent(Log.core, "QUIT")
        housekeepingTimer?.invalidate()
        hotKeyCenter.unregisterAll()
        controller.stopObservingConnections()
        audioOutputRestoration.setEnabled(false)
        appState.cancelWakeConnections()
        stopObservingSleepAndWake()
        EventLog.flush()
    }

    func startObservingSleepAndWake() {
        guard wakeSubscriptions.isEmpty else { return }
        wakeObserver.sleeps
            .sink { [weak self] in
                guard let self else { return }
                logEvent(Log.core, "SLEEP notification — start, enabled=\(self.settings.disableBluetoothDuringSleep), powered=\(self.power.isPoweredOn)")
                self.audioOutputRestoration.reset()
                self.appState.captureSleepConnections()
                logEvent(Log.core, "SLEEP notification — connection snapshot captured")
                self.sleepBluetooth.sleep(enabled: self.settings.disableBluetoothDuringSleep,
                                          poweredOn: self.power.isPoweredOn,
                                          pendingPower: self.power.pendingPowerTarget,
                                          canToggle: self.power.canTogglePower)
                logEvent(Log.core, "SLEEP notification — power request finished")
            }
            .store(in: &wakeSubscriptions)
        wakeObserver.immediateWakes
            .sink { [weak self] in
                guard let self else { return }
                logEvent(Log.core, "WAKE notification — restore request started")
                self.appState.prepareWakeConnections()
                self.sleepBluetooth.wake()
                logEvent(Log.core, "WAKE notification — restore request finished")
            }
            .store(in: &wakeSubscriptions)

        wakeObserver.settledWakes
            .sink { [weak self] in
                guard let self else { return }
                logEvent(Log.core, "WAKE — re-arming notifications and sweeping")
                self.controller.stopObservingConnections()
                self.controller.startObservingConnections()
                if self.power.isPoweredOn { self.coordinator.sweepBlockedConnected(reason: "wake") }
                self.appState.refresh()
                self.appState.connectAfterWake()
            }
            .store(in: &wakeSubscriptions)
        wakeObserver.start()
    }

    func stopObservingSleepAndWake() {
        wakeObserver.stop()
        wakeSubscriptions.removeAll()
    }

    // MARK: - AppState subscriptions

    private func subscribeToAppState() {
        settings.$restorePreviousAudioOutput.removeDuplicates()
            .sink { [weak self] enabled in self?.audioOutputRestoration.setEnabled(enabled) }
            .store(in: &cancellables)
        coordinator.events
            .sink { [weak self] event in
                if case let .blocked(address, _) = event {
                    self?.audioOutputRestoration.confirmedBlock(address: address)
                }
            }
            .store(in: &cancellables)

        appState.commands
            .sink { [weak self] command in
                guard let self else { return }
                self.closePanel()
                switch command {
                case .pairDevice:
                    self.requestPairingPanel()
                case .openSettings:
                    self.settingsWindow.show()
                case .openBluetoothSettings:
                    self.openSystemSettings("x-apple.systempreferences:com.apple.BluetoothSettings")
                case .openPrivacySettings:
                    self.openSystemSettings(
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
                case .openNotificationSettings:
                    let identifier = Bundle.main.bundleIdentifier ?? "io.github.dzmitrytarashkevich.bluetoothcontrol"
                    self.openSystemSettings("x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(identifier)")
                }
            }
            .store(in: &cancellables)

        appState.wakeBluetoothPowerRequested
            .sink { [weak self] in self?.hud.showBluetoothHUD(currentlyOn: false) }
            .store(in: &cancellables)
        appState.wakeConnectionStarted
            .sink { [weak self] start in self?.hud.showDeviceHUD(for: start.device, wakeID: start.id) }
            .store(in: &cancellables)
        appState.wakeConnectionsPaused
            .sink { [weak self] in self?.hud.showWakePaused() }
            .store(in: &cancellables)

        appState.actionCompleted
            .sink { [weak self] result in self?.hud.deviceActionCompleted(address: result.address,
                                                                          success: result.success,
                                                                          wakeID: result.wakeID) }
            .store(in: &cancellables)

        appState.bluetoothPowerChanged
            .sink { [weak self] poweredOn in
                guard let self else { return }
                self.hud.bluetoothPowerSettled()
                logEvent(Log.core, "POWER \(poweredOn ? "on" : "off")")
                if poweredOn {
                    self.scheduleSweep(after: .seconds(3), reason: "power on")
                } else {
                    self.sweepTask?.cancel()
                    self.audioOutputRestoration.reset()
                    self.coordinator.bluetoothPoweredOff()
                    self.controller.bluetoothPoweredOff()
                }
            }
            .store(in: &cancellables)

        // Re-measure the open panel when its height may change (list shown/hidden, device
        // count, permission state). Hop to the next runloop tick: the sink fires during the
        // @Published write, so laying out synchronously would be re-entrant. The zero-duration
        // animation group makes layout + resize paint atomically.
        appState.$bluetoothPoweredOn
            .combineLatest(appState.$bluetoothAuthorized, appState.$devices.map(\.count))
            .map { "\($0)-\($1)-\($2)" }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.panel.isVisible else { return }
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0
                        self.host.layoutSubtreeIfNeeded()
                        self.resizePanelToContent()
                    }
                }
            }
            .store(in: &cancellables)

        appState.menuLayoutChanged
            .sink { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.panel.isVisible else { return }
                    self.host.layoutSubtreeIfNeeded()
                    self.resizePanelToContent(animated: true)
                }
            }
            .store(in: &cancellables)
    }

    private func requestPairingPanel() {
        guard !pairingPanelOpen, power.isAuthorized, power.isPoweredOn else { return }
        pairingPanelOpen = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] app, error in
            let reopened = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier && error == nil
            // The system picker's discovery callbacks need a modal loop outside the main dispatch queue.
            RunLoop.main.perform { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    defer { self.pairingPanelOpen = false }
                    guard reopened else {
                        self.showPairingUnavailable()
                        return
                    }
                    guard self.power.isAuthorized, self.power.isPoweredOn else { return }
                    self.showPairingPanel()
                }
            }
        }
    }

    private func showPairingPanel() {
        coordinator.beginPairing()
        let outcome = runPairingPanel()
        coordinator.finishPairing(pairedAddress: outcome.address, systemReportedSuccess: outcome.succeeded)
        appState.refresh()
        if !outcome.succeeded && !outcome.cancelled {
            showPairingUnavailable()
        }
    }

    private func runPairingPanel(restartOnActivation: Bool = true) -> (succeeded: Bool, cancelled: Bool, address: String?) {
        guard let pairing = CreateBluetoothPairingPanel() else {
            logEvent(Log.core, "PAIRING controller unavailable")
            return (false, false, nil)
        }
        let window = pairing.window
        if let window { PairingDeviceList.giveDeviceListMoreRoom(in: window) }
        let deviceList = PairingDeviceList.hidePairedDevices(in: window?.contentView)
        NSApp.activate()
        // macOS may grant an accessory app focus after its window appears. Apple's picker
        // can skip discovery if it receives the adapter state before that activation.
        var activatedWhileOpen = false
        let activation = restartOnActivation && !NSApp.isActive
            ? NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification, object: NSApp)
                .prefix(1).sink { [weak pairing] _ in
                    guard let window = pairing?.window, NSApp.modalWindow === window else { return }
                    activatedWhileOpen = true
                    NSApp.stopModal(withCode: .abort)
                }
            : nil
        logEvent(Log.core, "PAIRING opened — active=\(NSApp.isActive) filtered=\(deviceList != nil)")
        let result = withExtendedLifetime((deviceList, activation)) { pairing.runModal() }
        let succeeded = result == kIOBluetoothUISuccess
        let device = succeeded ? pairing.getResults()?.first as? IOBluetoothDevice : nil
        // The controller may return success even when we stopped the modal for activation.
        if activatedWhileOpen, device == nil {
            logEvent(Log.core, "PAIRING restarting after activation")
            pairing.window?.orderOut(nil)
            return runPairingPanel(restartOnActivation: false)
        }
        logEvent(Log.core, "PAIRING closed — result=\(result) success=\(succeeded) returnedDevice=\(device != nil)")
        return (succeeded, result == kIOBluetoothUIUserCanceledErr, device?.addressString)
    }

    private func showPairingUnavailable() {
        let alert = NSAlert()
        alert.messageText = "Couldn’t open Bluetooth pairing"
        alert.addButton(withTitle: "Bluetooth Settings…")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { appState.openBluetoothSettings() }
    }

    private func openSystemSettings(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Hotkeys

    private func setUpHotKeys() {
        hotKeyCenter.fired
            .sink { [weak self] action in self?.handleHotKey(action) }
            .store(in: &cancellables)
        hotKeyCenter.$failedActions
            .sink { [weak self] failed in self?.appState.hotkeyFailures = failed }
            .store(in: &cancellables)
        settings.bindingsChanged
            .sink { [weak self] in
                guard let self else { return }
                // A recorder field is capturing right now (global hotkeys suspended); don't
                // re-register mid-capture or the next keypress would fire instead of record.
                guard !self.hotkeyRecording else { return }
                self.hotKeyCenter.apply(self.settings.allBindings)
            }
            .store(in: &cancellables)
        // Suspend global hotkeys ONLY while a recorder field is actively capturing, so an
        // already-bound combo reaches the field instead of firing at the system level.
        HotKeyRecordingCoordinator.shared.$isRecording
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] recording in
                guard let self else { return }
                self.hotkeyRecording = recording
                if recording {
                    self.hotKeyCenter.unregisterAll()
                } else {
                    self.hotKeyCenter.apply(self.settings.allBindings)
                }
            }
            .store(in: &cancellables)
        hotKeyCenter.apply(settings.allBindings)
    }

    private func handleHotKey(_ action: HotKeyAction) {
        // The menu may have been closed for a while: act on live connection state.
        appState.refresh()
        switch action {
        case .toggleConnectMRU:
            // Show the HUD for the device the toggle actually acted on (it returns it),
            // so the HUD and the action can't disagree.
            hud.showDeviceHUD(for: appState.toggleConnectMostRecentDevice())
        case .toggleBlockAll:
            appState.toggleBlockAll()
        case .openMenu:
            togglePanel(focusForKeyboard: true)
        case .openSettingsFromMenu:
            guard panel.isVisible else { return }
            appState.openSettings()
        case .toggleBluetooth:
            guard appState.canTogglePower else { return }
            hud.showBluetoothHUD(currentlyOn: appState.bluetoothPoweredOn)
            appState.toggleBluetoothPower()
        case .connectDevice(let addr):
            hud.showDeviceHUD(for: appState.devices.first { $0.address == normalizeAddress(addr) })
            appState.toggleConnect(address: addr)
        }
    }

    // MARK: - Main menu

    /// Agent apps get no menu bar, but key equivalents still route through `mainMenu`
    /// while the app is active — this gives the Settings window ⌘W / ⌘Q / ⌘,.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings(_:)),
                                      keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Bluetooth Control",
                                   action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)),
                                      keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)),
                                      keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    @objc private func showSettings(_ sender: Any?) {
        appState.openSettings()
    }

    // MARK: - Housekeeping

    private var housekeepingTimer: Timer?
    private var sweepTask: Task<Void, Never>?
    /// Safety net for enforcement (missed notifications) and the source of battery /
    /// low-battery updates while the panel is closed. Optional battery work has its own
    /// cache/backoff and cannot keep the fast UI timer running.
    private let housekeepingInterval: TimeInterval = 30

    private func startHousekeeping() {
        let timer = Timer(timeInterval: housekeepingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.housekeep() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        housekeepingTimer = timer
    }

    private func housekeep() {
        guard power.isPoweredOn else { return }
        controller.startObservingConnections()
        coordinator.sweepBlockedConnected(reason: "periodic")
        appState.refresh()
    }

    private func scheduleSweep(after delay: Duration, reason: String) {
        sweepTask?.cancel()
        sweepTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.coordinator.sweepBlockedConnected(reason: reason)
            self.appState.refresh()
        }
    }

    // MARK: - Status item + panel

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
            bindTray(to: button).store(in: &cancellables)
        }
    }

    func bindTray(to button: NSButton) -> AnyCancellable {
        let inputs = Publishers.CombineLatest4(
            appState.$trayState, appState.$devices, settings.$dynamicTrayIcon, appState.$recentlyBlockedDevice)
        return inputs.combineLatest(updates.$updateAvailable)
            .map { input, updateAvailable -> TrayPresentation in
                let (state, devices, dynamic, blockedDevice) = input
                let connected: [BTDevice] = devices.filter { $0.isConnected }
                return TrayPresentation(state: state, connectedCount: connected.count, dynamic: dynamic,
                                        names: state.affectedDevices(in: connected, lastBlockedName: blockedDevice?.name),
                                        updateAvailable: updateAvailable)
            }
            .removeDuplicates()
            .sink { [weak button] presentation in
                guard let button else { return }
                Self.updateTrayIcon(on: button, state: presentation.state, connectedCount: presentation.connectedCount,
                                    dynamic: presentation.dynamic, affectedDevices: presentation.names,
                                    updateAvailable: presentation.updateAvailable)
            }
    }

    private struct TrayPresentation: Equatable {
        let state: TrayState
        let connectedCount: Int
        let dynamic: Bool
        let names: [String]
        let updateAvailable: Bool
    }

    /// The SwiftUI menu hosted via NSHostingView — not NSPopover. Flush, arrow-less look;
    /// re-renders live on @Published changes. Its intrinsic size drives the panel size.
    private static func makeHost(appState: AppState, updates: UpdateController) -> NSHostingView<MenuContentView> {
        let host = NSHostingView(
            rootView: MenuContentView(state: appState, updates: updates, quit: { NSApp.terminate(nil) }))
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        return host
    }

    /// A borderless, non-activating panel with a system material.
    private static func makePanel(content host: NSView) -> DropdownPanel {
        let background: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 12
            // The glass shape does not clip its rectangular content view. Clip both
            // layers so neither the hosted content nor the backdrop paints the corners.
            glass.wantsLayer = true
            glass.layer?.cornerRadius = 12
            glass.layer?.cornerCurve = .continuous
            glass.layer?.masksToBounds = true
            host.layer?.cornerRadius = 12
            host.layer?.cornerCurve = .continuous
            host.layer?.masksToBounds = true
            glass.contentView = host
            background = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.maskImage = NSImage.roundedMask(radius: 12)
            effect.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
                host.topAnchor.constraint(equalTo: effect.topAnchor),
                host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            ])
            background = effect
        }

        let panel = DropdownPanel(
            contentRect: NSRect(x: 0, y: 0, width: MenuLayout.panelWidth, height: 200),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear                 // the system material paints it
        panel.hasShadow = true
        panel.contentView = background
        if ProcessInfo.processInfo.environment["BTGATE_VISUAL_DARK"] == "1" {
            panel.appearance = NSAppearance(named: .darkAqua)
        }
        panel.animationBehavior = .utilityWindow
        return panel
    }

    /// Menu-bar icon for the current state (see `TrayIcon`); template-rendered so it
    /// adapts to light/dark menu bars.
    private static func updateTrayIcon(on button: NSButton, state: TrayState, connectedCount: Int,
                                       dynamic: Bool, affectedDevices: [String], updateAvailable: Bool) {
        let label = dynamic
            ? state.accessibilityDescription(connectedCount: connectedCount, affectedDevices: affectedDevices)
            : "Bluetooth Control"
        let updateHint = updateAvailable ? " — Update available" : ""
        let image = TrayIcon.image(for: state, connectedCount: connectedCount, dynamic: dynamic,
                                   updateAvailable: updateAvailable)
        image?.accessibilityDescription = label + updateHint
        button.image = image
        let tooltip = dynamic
            ? state.toolTip(connectedCount: connectedCount, affectedDevices: affectedDevices)
            : "Bluetooth Control"
        button.toolTip = tooltip + updateHint
        button.setAccessibilityLabel(label + updateHint)
        if dynamic { log.info("Tray state \(String(describing: state), privacy: .public)") }
    }

    // Both mouse buttons open the same panel. We deliberately do NOT show a separate
    // right-click NSMenu: everything it offered lives in the panel footer instead.
    @objc private func statusItemClicked(_ sender: Any?) {
        togglePanel(focusForKeyboard: false)
    }

    /// Open/close the panel. `focusForKeyboard` (true when opened via the hotkey) moves
    /// keyboard focus onto the device list so it can be driven with ↑/↓/Return right away.
    /// The panel is non-activating: it becomes key without activating the app, so the
    /// frontmost app keeps its active state (like the system menu-bar extras).
    private func togglePanel(focusForKeyboard: Bool) {
        if panel.isVisible { closePanel(); return }

        appState.refresh()
        // Always start with no keyboard highlight; a keyboard-open re-adds one below.
        appState.clearKeyboardHighlight()

        if let button = statusItem?.button, let buttonWindow = button.window,
           NSScreen.screens.contains(where: { $0.frame.intersects(buttonWindow.frame) }) {
            // Position underneath the actual status item whenever it is on screen.
            let buttonOnScreen = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            panelTopLeft = NSPoint(x: buttonOnScreen.maxX - MenuLayout.panelWidth, y: buttonWindow.frame.minY)
        } else if ProcessInfo.processInfo.environment["BTGATE_OPEN_MENU_ON_LAUNCH"] == "1",
                  let screen = NSScreen.main {
            // A hidden menu-bar item has no usable on-screen frame. Place the visual
            // verification panel within the visible screen without changing normal behavior.
            panelTopLeft = NSPoint(x: screen.visibleFrame.maxX - MenuLayout.panelWidth - 16,
                                   y: screen.visibleFrame.maxY)
        } else { return }
        host.layoutSubtreeIfNeeded()
        resizePanelToContent()
        panel.makeKeyAndOrderFront(nil)
        if panel.isVisible { appState.startUIRefresh() }
        if ProcessInfo.processInfo.environment["BTGATE_OPEN_MENU_ON_LAUNCH"] == "1" {
            fileLog("VISUAL CHECK panel=\(panel.frame) host=\(host.frame) visible=\(panel.isVisible)")
        }
        hotKeyCenter.setMenuSettingsShortcutEnabled(true)

        // SwiftUI focus only takes once the hosting view is in a key window: defer a tick.
        if focusForKeyboard {
            DispatchQueue.main.async { [weak self] in self?.appState.requestKeyboardFocus() }
        }

        // Dismiss when the user clicks anywhere outside the panel.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closePanel() }
        }
    }

    private func openMenuWhenReady(attempts: Int) {
        guard !panel.isVisible else { return }
        if attempts <= 0 {
            togglePanel(focusForKeyboard: false)
            return
        }
        guard let window = statusItem?.button?.window,
              window.frame.width > 0, window.frame.height > 0,
              NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.openMenuWhenReady(attempts: attempts - 1)
            }
            return
        }
        togglePanel(focusForKeyboard: false)
    }

    private func closePanel() {
        hotKeyCenter.setMenuSettingsShortcutEnabled(false)
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        guard panel.isVisible else { return }
        // Drop the first responder before ordering out so AppKit has nothing to restore on
        // the next open; the visible highlight itself is reset by clearKeyboardHighlight().
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        appState.stopUIRefresh()
        appState.clearKeyboardHighlight()
    }

    /// Size the panel to the hosting view's current content height and pin its top-left
    /// under the status item (atomic setFrame so the top edge stays put).
    private func resizePanelToContent(animated: Bool = false) {
        guard panelTopLeft != .zero else { return }
        var size = host.intrinsicContentSize
        if size.width < 1 { size.width = MenuLayout.panelWidth }
        if size.height < 1 { size.height = 200 }
        // Cap the height here (not in SwiftUI): a longer list overflows into its ScrollView.
        size.height = min(size.height, MenuLayout.maxPanelHeight)
        let current = panel.frame
        guard abs(current.height - size.height) > 0.5 || abs(current.width - size.width) > 0.5
              || current.origin.x != panelTopLeft.x else { return }
        let frame = NSRect(x: panelTopLeft.x, y: panelTopLeft.y - size.height,
                           width: size.width, height: size.height)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    // Dismiss when the panel loses key (e.g. switching apps), matching transient behavior.
    func windowDidResignKey(_ notification: Notification) {
        closePanel()
    }
}

/// Borderless panels can't become key by default, which would block toggles/buttons from
/// taking clicks; allow it so the SwiftUI controls stay interactive.
final class DropdownPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// Open the app's settings — wired by AppDelegate, mirrors the footer gear button.
    var onOpenSettings: (() -> Void)?
    var onOpenBluetoothSettings: (() -> Void)?
    var onPairDevice: (() -> Void)?

    /// Close the panel — wired by AppDelegate, invoked on Esc.
    var onCancel: (() -> Void)?

    /// Esc closes the panel (like a menu); `cancelOperation` fires whether or not a SwiftUI
    /// control inside has focus.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    /// The panel is key without the app being active, so the main menu's key equivalents
    /// don't reach it. Match the shortcuts by physical key code so they work in any layout.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(KeyCombo.relevantModifiers)
        if modifiers == [.command, .option], event.keyCode == 0x2B {
            onOpenBluetoothSettings?()
            return true
        }
        if modifiers == .command {
            switch event.keyCode {
            case 0x0C: NSApp.terminate(nil); return true
            case 0x2B: onOpenSettings?(); return true
            case 0x2D: onPairDevice?(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}
