import AppKit

/// Decides what the hotkey HUD shows and routes completion to the right toast.
///
/// Pulls the HUD wiring out of AppDelegate: AppDelegate owns the hotkey center and panel;
/// this owns the `HUDManager`, the Bluetooth-power fallback timer, and the small amount of
/// "which intent, is the HUD enabled, which key" logic. Depends only on `Settings` (for the
/// on/off toggle) — callers hand it the device / current power state it needs.
@MainActor
final class HUDCoordinator {
    private let settings: Settings
    private let manager = HUDManager()
    var menuFrame: (() -> NSRect?)? {
        get { manager.menuFrame }
        set { manager.menuFrame = newValue }
    }
    /// Fallback to mark the Bluetooth HUD failed if the power-state event never lands.
    private var bluetoothTimeout: Timer?

    init(settings: Settings) {
        self.settings = settings
    }

    // MARK: - Show (called from the hotkey switch)

    func showWakePaused() {
        guard settings.showHotkeyHUD else { return }
        let key = "__wake_paused__"
        manager.begin(key: key, symbolName: "hand.raised.fill", deviceName: "Wake connections are paused while auto-connect is blocked for all devices.", intent: .wakePaused)
        manager.complete(key: key, success: true)
    }

    /// Show a connect/disconnect toast for `device`. Intent is derived from its current
    /// state: connected → disconnect, otherwise connect (a connect auto-powers Bluetooth on
    /// first, but it's still a "connect"). No-op when the device is nil or the HUD is off.
    func showDeviceHUD(for device: BTDevice?, wakeID: UUID? = nil) {
        guard settings.showHotkeyHUD, let device else { return }
        manager.begin(key: device.address,
                      symbolName: device.symbolName,
                      deviceName: device.name,
                      intent: device.isConnected ? .disconnect : .connect,
                      operationID: wakeID)
    }

    /// Show the Bluetooth power toast. `currentlyOn` is the state we're toggling away from.
    /// Arms a fallback timer because the power change settles via an async CoreBluetooth
    /// event — if it never arrives, the toast resolves to failure rather than spinning.
    func showBluetoothHUD(currentlyOn: Bool) {
        guard settings.showHotkeyHUD else { return }
        manager.begin(key: HUDManager.bluetoothKey,
                      symbolName: "antenna.radiowaves.left.and.right",
                      deviceName: "Bluetooth",
                      intent: currentlyOn ? .bluetoothOff : .bluetoothOn)
        bluetoothTimeout?.invalidate()
        bluetoothTimeout = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.manager.hasHUD(key: HUDManager.bluetoothKey) else { return }
                self.manager.complete(key: HUDManager.bluetoothKey, success: false)
            }
        }
    }

    // MARK: - Complete (called from AppState's hooks)

    /// Route a finished device action to the pop-up for the same manual or wake request.
    func deviceActionCompleted(address: String, success: Bool, wakeID: UUID?) {
        manager.complete(key: address, success: success, operationID: wakeID)
    }

    /// The Bluetooth power state settled; complete its toast (success) and cancel the
    /// fallback timer. No-op if no Bluetooth toast is showing (e.g. HUD disabled, or the
    /// change came from elsewhere).
    func bluetoothPowerSettled() {
        guard manager.hasHUD(key: HUDManager.bluetoothKey) else { return }
        bluetoothTimeout?.invalidate()
        bluetoothTimeout = nil
        manager.complete(key: HUDManager.bluetoothKey, success: true)
    }
}
