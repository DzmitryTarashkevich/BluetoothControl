import Foundation
import Combine

/// Persisted user settings for the menu.
@MainActor
final class Settings: ObservableObject {
    /// Show a banner when a blocked device is auto-disconnected. On by default.
    @Published var notifyWhenBlocked: Bool {
        didSet { defaults.set(notifyWhenBlocked, forKey: notifyKey) }
    }

    /// Show keyboard shortcut labels in the menu. On by default.
    @Published var showShortcutsInMenu: Bool {
        didSet { defaults.set(showShortcutsInMenu, forKey: "showShortcutsInMenu") }
    }

    /// Show the on-screen HUD overlay when a hotkey fires. On by default.
    @Published var showHotkeyHUD: Bool {
        didSet { defaults.set(showHotkeyHUD, forKey: hudKey) }
    }

    /// Show the "allow auto-connect for 1 hour" button on blocked devices. Off by default.
    @Published var allowTimedPass: Bool {
        didSet { defaults.set(allowTimedPass, forKey: allowTimedPassKey) }
    }

    /// Vary the menu-bar icon with Bluetooth state (off, connected, low battery, …). On by default.
    @Published var dynamicTrayIcon: Bool {
        didSet { defaults.set(dynamicTrayIcon, forKey: dynamicTrayIconKey) }
    }

    /// Turn the adapter off during system sleep and restore it on wake.
    @Published var disableBluetoothDuringSleep: Bool {
        didSet { defaults.set(disableBluetoothDuringSleep, forKey: "disableBluetoothDuringSleep") }
    }

    @Published var restoreConnectionsAfterWake: Bool {
        didSet { defaults.set(restoreConnectionsAfterWake, forKey: "restoreConnectionsAfterWake") }
    }
    @Published var alwaysConnectAfterWake: Bool {
        didSet { defaults.set(alwaysConnectAfterWake, forKey: "alwaysConnectAfterWake") }
    }
    @Published var manualOnlyForAll: Bool {
        didSet { defaults.set(manualOnlyForAll, forKey: "manualOnlyForAll") }
    }
    @Published var allowManualOnlyAfterWake: Bool {
        didSet { defaults.set(allowManualOnlyAfterWake, forKey: "allowManualOnlyAfterWake") }
    }
    @Published var wakeDevices: Set<String> {
        didSet { defaults.set(Array(wakeDevices), forKey: "wakeDevices") }
    }

    // MARK: - Hotkey bindings

    @Published var hotkeyToggleMRU: KeyCombo? {
        didSet { saveCombo(hotkeyToggleMRU, prefix: "hotkey.toggleMRU") }
    }
    @Published var hotkeyToggleBlockAll: KeyCombo? {
        didSet { saveCombo(hotkeyToggleBlockAll, prefix: "hotkey.toggleBlockAll") }
    }
    @Published var hotkeyOpenMenu: KeyCombo? {
        didSet { saveCombo(hotkeyOpenMenu, prefix: "hotkey.openMenu") }
    }
    @Published var hotkeyToggleBluetooth: KeyCombo? {
        didSet { saveCombo(hotkeyToggleBluetooth, prefix: "hotkey.toggleBluetooth") }
    }
    /// Per-device combos keyed by normalized address.
    @Published var hotkeyPerDevice: [String: KeyCombo] = [:] {
        didSet { savePerDevice() }
    }
    /// Last-known display names for devices that may no longer be paired.
    @Published var hotkeyPerDeviceNames: [String: String] = [:] {
        didSet { defaults.set(hotkeyPerDeviceNames, forKey: "hotkey.perDeviceNames") }
    }

    /// Emits when any binding changes so the hotkey center can re-apply.
    let bindingsChanged = PassthroughSubject<Void, Never>()

    /// All bindings as a [HotKeyAction: KeyCombo] map for HotKeyCenter.apply.
    var allBindings: [HotKeyAction: KeyCombo] {
        var result: [HotKeyAction: KeyCombo] = [:]
        if let c = hotkeyToggleMRU       { result[.toggleConnectMRU] = c }
        if let c = hotkeyToggleBlockAll  { result[.toggleBlockAll]   = c }
        if let c = hotkeyOpenMenu        { result[.openMenu]         = c }
        if let c = hotkeyToggleBluetooth { result[.toggleBluetooth]  = c }
        for (addr, combo) in hotkeyPerDevice { result[.connectDevice(addr)] = combo }
        return result
    }

    /// Whether `combo` is already assigned to a DIFFERENT action than `action`. Used by the
    /// recorder to reject duplicates (a combo can only drive one action). Returns the
    /// conflicting action's display name if taken, else nil.
    func conflictingActionName(for combo: KeyCombo, excluding action: HotKeyAction) -> String? {
        for (boundAction, boundCombo) in allBindings where boundAction != action && boundCombo == combo {
            return displayName(for: boundAction)
        }
        return nil
    }

    private func displayName(for action: HotKeyAction) -> String {
        switch action {
        case .toggleConnectMRU: return "Toggle last device"
        case .toggleBlockAll:   return "Toggle auto-connect blocking for all devices"
        case .openMenu:         return "Open menu"
        case .openSettingsFromMenu: return "Open settings"
        case .toggleBluetooth:  return "Toggle Bluetooth"
        case .connectDevice(let addr):
            return hotkeyPerDeviceNames[addr] ?? "a device shortcut"
        }
    }

    private let defaults: UserDefaults
    private let notifyKey = "notifyWhenBlocked"
    private let hudKey = "showHotkeyHUD"
    private let allowTimedPassKey = "allowTimedPass"
    private let dynamicTrayIconKey = "dynamicTrayIcon"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [notifyKey: true, hudKey: true, "allowTimedPass": false,
                                     dynamicTrayIconKey: true, "showShortcutsInMenu": true])
        self.restoreConnectionsAfterWake = defaults.bool(forKey: "restoreConnectionsAfterWake")
        self.alwaysConnectAfterWake = defaults.bool(forKey: "alwaysConnectAfterWake")
        self.manualOnlyForAll = defaults.bool(forKey: "manualOnlyForAll")
        self.allowManualOnlyAfterWake = defaults.bool(forKey: "allowManualOnlyAfterWake")
        self.wakeDevices = Set((defaults.stringArray(forKey: "wakeDevices") ?? []).map(normalizeAddress))
        self.disableBluetoothDuringSleep = defaults.bool(forKey: "disableBluetoothDuringSleep")
        self.notifyWhenBlocked = defaults.bool(forKey: notifyKey)
        self.showShortcutsInMenu = defaults.bool(forKey: "showShortcutsInMenu")
        self.showHotkeyHUD = defaults.bool(forKey: hudKey)
        self.allowTimedPass = defaults.bool(forKey: "allowTimedPass")
        self.dynamicTrayIcon = defaults.bool(forKey: dynamicTrayIconKey)
        self.hotkeyToggleMRU      = loadCombo(prefix: "hotkey.toggleMRU", defaults: defaults)
        self.hotkeyToggleBlockAll = loadCombo(prefix: "hotkey.toggleBlockAll", defaults: defaults)
        self.hotkeyOpenMenu       = loadCombo(prefix: "hotkey.openMenu", defaults: defaults)
        self.hotkeyToggleBluetooth = loadCombo(prefix: "hotkey.toggleBluetooth", defaults: defaults)
        self.hotkeyPerDevice      = loadPerDevice(defaults: defaults)
        self.hotkeyPerDeviceNames = (defaults.dictionary(forKey: "hotkey.perDeviceNames") as? [String: String]) ?? [:]
    }

    // MARK: - Private persistence helpers

    private func saveCombo(_ combo: KeyCombo?, prefix: String) {
        if let c = combo {
            defaults.set(Int(c.keyCode), forKey: "\(prefix).keyCode")
            defaults.set(Int(c.modifiers), forKey: "\(prefix).modifiers")
        } else {
            defaults.removeObject(forKey: "\(prefix).keyCode")
            defaults.removeObject(forKey: "\(prefix).modifiers")
        }
        bindingsChanged.send()
    }

    private func savePerDevice() {
        let encoded = hotkeyPerDevice.mapValues { ["k": Int($0.keyCode), "m": Int($0.modifiers)] }
        defaults.set(encoded, forKey: "hotkey.perDevice")
        bindingsChanged.send()
    }
}

private func loadCombo(prefix: String, defaults: UserDefaults) -> KeyCombo? {
    guard defaults.object(forKey: "\(prefix).keyCode") != nil else { return nil }
    let kc = defaults.integer(forKey: "\(prefix).keyCode")
    let mod = defaults.integer(forKey: "\(prefix).modifiers")
    return KeyCombo(keyCode: UInt32(kc), modifiers: UInt(mod))
}

private func loadPerDevice(defaults: UserDefaults) -> [String: KeyCombo] {
    guard let dict = defaults.dictionary(forKey: "hotkey.perDevice") as? [String: [String: Int]]
    else { return [:] }
    return dict.compactMapValues { entry in
        guard let k = entry["k"], let m = entry["m"] else { return nil }
        return KeyCombo(keyCode: UInt32(k), modifiers: UInt(m))
    }
}
