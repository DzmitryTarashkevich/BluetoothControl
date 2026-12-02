import AppKit
import Foundation
import Testing
@testable import BluetoothControl

struct KeyComboTests {
    @Test func modifiersAreMasked() {
        let noisy = KeyCombo(keyCode: 40, modifiers: NSEvent.ModifierFlags([.command, .capsLock, .function, .numericPad]).rawValue)
        let clean = KeyCombo(keyCode: 40, modifiers: NSEvent.ModifierFlags.command.rawValue)
        #expect(noisy == clean)
        #expect(noisy.modifiers == NSEvent.ModifierFlags.command.rawValue)
    }

    @Test func globalShortcutValidity() {
        let shift = NSEvent.ModifierFlags.shift.rawValue
        #expect(KeyCombo(keyCode: 0, modifiers: NSEvent.ModifierFlags.command.rawValue).isValidGlobalShortcut)
        #expect(KeyCombo(keyCode: 0, modifiers: NSEvent.ModifierFlags([.control, .shift]).rawValue).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: 0, modifiers: shift).isValidGlobalShortcut)          // ⇧A
        #expect(KeyCombo(keyCode: 96, modifiers: shift).isValidGlobalShortcut)          // ⇧F5
        #expect(!KeyCombo(keyCode: 96, modifiers: 0).isValidGlobalShortcut)
        #expect(!KeyCombo(keyCode: 0, modifiers: NSEvent.ModifierFlags.capsLock.rawValue).isValidGlobalShortcut)
    }
}

@MainActor
struct SettingsTests {
    @Test func menuSettingsShortcutsWorkWithCapsLockAndFn() throws {
        let panel = DropdownPanel()
        var opened: [String] = []
        panel.onOpenSettings = { opened.append("app") }
        panel.onOpenBluetoothSettings = { opened.append("bluetooth") }

        for modifiers: NSEvent.ModifierFlags in [[.command], [.command, .option]] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: modifiers.union([.capsLock, .function]), timestamp: 0,
                windowNumber: 0, context: nil, characters: ",", charactersIgnoringModifiers: ",",
                isARepeat: false, keyCode: 0x2B))
            #expect(panel.performKeyEquivalent(with: event))
        }
        #expect(opened == ["app", "bluetooth"])
    }

    @Test func pairDeviceShortcutUsesPhysicalCommandN() throws {
        let panel = DropdownPanel()
        var requests = 0
        panel.onPairDevice = { requests += 1 }
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.command, .capsLock, .function], timestamp: 0,
            windowNumber: 0, context: nil, characters: "Т", charactersIgnoringModifiers: "т",
            isARepeat: false, keyCode: 0x2D))
        #expect(panel.performKeyEquivalent(with: event))
        #expect(requests == 1)
    }

    @Test func pairingListHidesStoredPairsButKeepsNewAndInProgressDevices() {
        let rows: [[String: Any]] = [
            ["groupTitle": "Devices"],
            ["paired": true],
            ["paired": false],
            ["paired": true, "pairing": true],
            ["paired": true, "connected": true]
        ]
        #expect(PairingDeviceList.rowsToHide(in: rows) == IndexSet([1, 4]))
    }

    @Test func globalManualAndWakeExceptionDefaultOffAndPersist() {
        let defaults = makeDefaults()
        let settings = Settings(defaults: defaults)
        #expect(!settings.manualOnlyForAll && !settings.allowManualOnlyAfterWake)
        settings.manualOnlyForAll = true
        settings.allowManualOnlyAfterWake = true
        let reloaded = Settings(defaults: defaults)
        #expect(reloaded.manualOnlyForAll && reloaded.allowManualOnlyAfterWake)
    }
    @Test func previousAudioOutputRestorationDefaultsOffAndPersists() {
        let defaults = makeDefaults()
        let settings = Settings(defaults: defaults)
        #expect(!settings.restorePreviousAudioOutput)
        settings.restorePreviousAudioOutput = true
        #expect(Settings(defaults: defaults).restorePreviousAudioOutput)
    }

    @Test func persistsTogglesAndCombos() {
        let defaults = makeDefaults()
        let s = Settings(defaults: defaults)
        #expect(s.notifyWhenBlocked)
        #expect(s.dynamicTrayIcon)
        s.notifyWhenBlocked = false
        s.hotkeyOpenMenu = KeyCombo(keyCode: 40, modifiers: NSEvent.ModifierFlags.command.rawValue)
        s.hotkeyPerDevice["aa-bb-cc-dd-ee-ff"] = KeyCombo(keyCode: 18, modifiers: NSEvent.ModifierFlags.option.rawValue)

        let reloaded = Settings(defaults: defaults)
        #expect(!reloaded.notifyWhenBlocked)
        #expect(reloaded.hotkeyOpenMenu == s.hotkeyOpenMenu)
        #expect(reloaded.hotkeyPerDevice["aa-bb-cc-dd-ee-ff"] == s.hotkeyPerDevice["aa-bb-cc-dd-ee-ff"])
        #expect(reloaded.allBindings.count == 2)
    }

    @Test func shortcutMenuVisibilityDefaultsOnAndPersists() {
        let defaults = makeDefaults()
        let settings = Settings(defaults: defaults)
        #expect(settings.showShortcutsInMenu)
        settings.showShortcutsInMenu = false
        #expect(!Settings(defaults: defaults).showShortcutsInMenu)
    }

    @Test func conflictCheckIgnoresStrayModifierBits() {
        let s = Settings(defaults: makeDefaults())
        s.hotkeyOpenMenu = KeyCombo(keyCode: 40, modifiers: NSEvent.ModifierFlags.command.rawValue)
        let candidate = KeyCombo(keyCode: 40, modifiers: NSEvent.ModifierFlags([.command, .capsLock]).rawValue)
        #expect(s.conflictingActionName(for: candidate, excluding: .toggleBluetooth) == "Toggle menu")
        #expect(s.conflictingActionName(for: candidate, excluding: .openMenu) == nil)
    }

    @Test func conflictUsesTheDeviceNameShownInShortcuts() {
        let s = Settings(defaults: makeDefaults())
        let address = "aa-bb-cc-dd-ee-ff"
        let combo = KeyCombo(keyCode: 18, modifiers: NSEvent.ModifierFlags.command.rawValue)
        s.hotkeyPerDevice[address] = combo
        let currentName: (String) -> String? = { $0 == address ? "Space 2" : nil }

        #expect(s.conflictingActionName(for: combo, excluding: .toggleConnectMRU, deviceName: currentName) == "Space 2")
        s.hotkeyPerDeviceNames[address] = "Former name"
        #expect(s.conflictingActionName(for: combo, excluding: .toggleConnectMRU, deviceName: currentName) == "Space 2")
        #expect(s.conflictingActionName(for: combo, excluding: .toggleConnectMRU) == "Former name")
    }

    @Test func bindingChangesArePublished() {
        let s = Settings(defaults: makeDefaults())
        var fired = 0
        let sub = s.bindingsChanged.sink { fired += 1 }
        s.hotkeyToggleMRU = KeyCombo(keyCode: 1, modifiers: NSEvent.ModifierFlags.control.rawValue)
        s.hotkeyToggleMRU = nil
        #expect(fired == 2)
        sub.cancel()
    }
}

@MainActor
struct BlocklistTests {
    @Test func normalizesAndPersists() {
        let defaults = makeDefaults()
        let list = Blocklist(defaults: defaults)
        list.setBlocked(true, address: "84:D3:52:8B:DC:CB")
        #expect(list.isBlocked("84-d3-52-8b-dc-cb"))
        #expect(Blocklist(defaults: defaults).isBlocked("84:d3:52:8b:dc:cb"))

        list.setBlocked(false, address: "84-d3-52-8b-dc-cb")
        #expect(!Blocklist(defaults: defaults).isBlocked("84-d3-52-8b-dc-cb"))
    }
}

struct BatteryInfoTests {
    @Test func summaryAndLowState() {
        #expect(BatteryInfo(single: 80).summary == "80%")
        #expect(BatteryInfo(left: 90, right: 15, case: 5).summary == "L 90% · R 15% · Case 5%")
        #expect(BatteryInfo(left: 90, right: 15, case: 5).isLow)
        #expect(!BatteryInfo(left: 90, right: 85, case: 5).isLow)
        #expect(BatteryInfo().isEmpty)
    }
}
