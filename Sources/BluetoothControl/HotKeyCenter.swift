import AppKit
import Carbon.HIToolbox
import Combine

/// A key combo (keyCode + modifier flags) stored for UserDefaults persistence.
/// Modifiers are always masked to ⌘⌥⌃⇧, so stray bits (Caps Lock, fn, numeric pad) never
/// make two equal shortcuts compare different.
struct KeyCombo: Equatable {
    let keyCode: UInt32
    let modifiers: UInt   // NSEvent.ModifierFlags.rawValue, masked to `relevantModifiers`

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// kVK_F1…kVK_F20.
    static let functionKeyCodes: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
                                                103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    init(keyCode: UInt32, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = NSEvent.ModifierFlags(rawValue: modifiers)
            .intersection(Self.relevantModifiers).rawValue
    }

    /// A usable global shortcut needs ⌘, ⌥ or ⌃; Shift alone is accepted only on F-keys
    /// (⇧+letter would hijack normal typing).
    var isValidGlobalShortcut: Bool {
        let f = NSEvent.ModifierFlags(rawValue: modifiers)
        if !f.intersection([.command, .option, .control]).isEmpty { return true }
        return f == .shift && Self.functionKeyCodes.contains(keyCode)
    }

    var displayString: String {
        let f = NSEvent.ModifierFlags(rawValue: modifiers)
        // Hyper key: all four modifiers at once. Karabiner-Elements (and similar) map a
        // single physical key to ⌃⌥⇧⌘; by the time the event reaches us it's just those
        // four flags — there is no distinct "hyper" code. So, like Raycast, we treat all
        // four together as hyper and collapse them to one glyph. Pure display heuristic.
        let hyper: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        if f.isSuperset(of: hyper) {
            return "✦" + Self.keyName(keyCode)
        }
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option)  { s += "⌥" }
        if f.contains(.shift)   { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        s += Self.keyName(keyCode)
        return s
    }

    private static func keyName(_ code: UInt32) -> String {
        let map: [UInt32: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc",
            123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        if let s = map[code] { return s }
        // Translate via TIS
        let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        if let src,
           let dataRef = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(dataRef).takeUnretainedValue() as Data
            var deadState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var count = 0
            data.withUnsafeBytes { ptr in
                let layout = ptr.bindMemory(to: UCKeyboardLayout.self).baseAddress!
                UCKeyTranslate(layout, UInt16(code),
                               UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysMask),
                               &deadState, 4, &count, &chars)
            }
            let str = String(utf16CodeUnits: Array(chars.prefix(count)), count: count)
                .trimmingCharacters(in: .controlCharacters)
                .uppercased()
            if !str.isEmpty { return str }
        }
        return "Key\(code)"
    }
}

/// Actions that can be bound to a global hotkey.
enum HotKeyAction: Hashable {
    case toggleConnectMRU          // connect/disconnect most-recently-used device
    case toggleBlockAll            // block-all / allow-all toggle
    case openMenu                  // show/hide the popover
    case openSettingsFromMenu      // temporary while the panel is visible
    case toggleBluetooth           // turn the Bluetooth controller on/off
    case connectDevice(String)     // connect/disconnect a specific address

    var stableID: UInt32 {
        switch self {
        case .toggleConnectMRU:    return 1
        case .toggleBlockAll:      return 2
        case .openMenu:            return 3
        case .openSettingsFromMenu: return 5
        case .toggleBluetooth:     return 4
        case .connectDevice:       return 0   // per-device IDs are assigned dynamically
        }
    }
}

/// Manages global Carbon hotkeys. Uses RegisterEventHotKey (no TCC/Accessibility needed).
/// All methods must be called on the main actor.
@MainActor
final class HotKeyCenter: ObservableObject {
    /// Emits on the main actor when a hotkey fires.
    let fired = PassthroughSubject<HotKeyAction, Never>()

    /// Actions whose combo the system refused (e.g. taken by another app), for the UI.
    @Published private(set) var failedActions: Set<HotKeyAction> = []

    private var eventHandlerRef: EventHandlerRef?
    // Registered hotkeys: stable UInt32 id → (ref, action)
    private var registrations: [UInt32: (ref: EventHotKeyRef, action: HotKeyAction)] = [:]
    // Per-device id pool: address → id starting from 100
    private var deviceIDs: [String: UInt32] = [:]
    private var nextDeviceID: UInt32 = 100

    init() {
        installEventHandler()
    }

    // MARK: - Apply bindings

    /// Unregister all current hotkeys and register from the given map.
    func apply(_ bindings: [HotKeyAction: KeyCombo]) {
        unregisterAll()
        var failed: Set<HotKeyAction> = []
        for (action, combo) in bindings where !register(action: action, combo: combo) {
            failed.insert(action)
        }
        if failed != failedActions { failedActions = failed }
        fileLog("HOTKEY apply — \(registrations.count)/\(bindings.count) registered")
    }

    func unregisterAll() {
        for (_, entry) in registrations {
            UnregisterEventHotKey(entry.ref)
        }
        registrations.removeAll()
    }

    func setMenuSettingsShortcutEnabled(_ enabled: Bool) {
        let id = HotKeyAction.openSettingsFromMenu.stableID
        if let old = registrations.removeValue(forKey: id) { UnregisterEventHotKey(old.ref) }
        if enabled {
            _ = register(action: .openSettingsFromMenu,
                         combo: KeyCombo(keyCode: 0x2B, modifiers: NSEvent.ModifierFlags.command.rawValue))
        }
    }

    // MARK: - Private

    private func register(action: HotKeyAction, combo: KeyCombo) -> Bool {
        let id: UInt32
        if case .connectDevice(let address) = action {
            if let existing = deviceIDs[address] {
                id = existing
            } else {
                id = nextDeviceID
                deviceIDs[address] = id
                nextDeviceID += 1
            }
        } else {
            id = action.stableID
        }

        // Unregister any previous binding for this id.
        if let old = registrations[id] {
            UnregisterEventHotKey(old.ref)
            registrations[id] = nil
        }

        let hkID = EventHotKeyID(signature: OSType(0x42544D31), id: id)  // 'BTM1'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            carbonModifiers(from: NSEvent.ModifierFlags(rawValue: combo.modifiers)),
            hkID,
            GetApplicationEventTarget(),
            0,
            &ref)

        if status == noErr, let ref {
            registrations[id] = (ref: ref, action: action)
            return true
        }
        log.error("HotKeyCenter: RegisterEventHotKey failed for \(id) status=\(status)")
        fileLog("HOTKEY FAILED id=\(id) keyCode=\(combo.keyCode) status=\(status) -> \(action)")
        return false
    }

    private func installEventHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        // The C callback cannot capture self; pass via userData.
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(event,
                                            EventParamName(kEventParamDirectObject),
                                            EventParamType(typeEventHotKeyID),
                                            nil,
                                            MemoryLayout<EventHotKeyID>.size,
                                            nil,
                                            &hkID)
                guard err == noErr else { return OSStatus(eventNotHandledErr) }
                let center = Unmanaged<HotKeyCenter>.fromOpaque(userData)
                    .takeUnretainedValue()
                let firedID = hkID.id
                Task { @MainActor in center.handleFired(id: firedID) }
                return noErr
            },
            1, &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef)
        if status != noErr {
            log.error("HotKeyCenter: InstallEventHandler failed status=\(status)")
        }
    }

    private func handleFired(id: UInt32) {
        guard let entry = registrations[id] else { return }
        log.notice("HotKey fired: \(id)")
        fired.send(entry.action)
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option)  { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift)   { carbon |= UInt32(shiftKey) }
        return carbon
    }
}
