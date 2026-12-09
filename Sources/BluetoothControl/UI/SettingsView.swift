import SwiftUI
import AppKit

// MARK: - General tab

struct GeneralTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: Settings
    @ObservedObject var updates: UpdateController

    // A Toggle(.switch) hosted in NSHostingController is first laid out before the window
    // is key/active, so it paints the track without the knob. Flipping this once after the
    // view appears (window now active) forces SwiftUI to rebuild the toggles with the
    // correct control-active state, so the knob shows.
    @State private var renderPass = 0

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var build: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    private var loginHint: String? {
        if let error = state.loginItemError { return "Couldn’t change Launch at login: \(error)" }
        switch state.loginItemStatus {
        case .requiresApproval: return "Approve Bluetooth Control to launch at login."
        case .enabled, .disabled, .unavailable: return nil
        }
    }

    var body: some View {
        Form {
            // App identity header folded into General.
            Section {
                HStack(spacing: 14) {
                    AppIconView()
                        .frame(width: 56, height: 56)
                        .scaleEffect(1.4)
                        .offset(x: 4)
                    Text("Bluetooth Control").font(.title3.bold())
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }

            Section {
                SettingsRow(title: "Launch at login", symbol: "power") {
                    Toggle("Launch at login", isOn: Binding(
                        get: { state.loginItemStatus == .enabled || state.loginItemStatus == .requiresApproval },
                        set: { state.setLoginAtStart($0) }))
                        .labelsHidden()
                }
                if let hint = loginHint {
                    HStack(alignment: .firstTextBaseline) {
                        Text(hint)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if state.loginItemStatus == .requiresApproval || state.loginItemError != nil {
                            Button("Open Login Items…") { state.openLoginItemsSettings() }
                                .controlSize(.small)
                        }
                    }
                }
                SettingsRow(title: "Show Bluetooth status in menu bar", symbol: "menubar.rectangle",
                            trayPreview: (settings.dynamicTrayIcon, state.trayState,
                                          state.devices.filter(\.isConnected).count, updates.updateAvailable)) {
                    Toggle("Show Bluetooth status in menu bar", isOn: $settings.dynamicTrayIcon).labelsHidden()
                }
                SettingsRow(title: "Show action pop-ups", symbol: "rectangle.on.rectangle",
                            help: "For device and Bluetooth power shortcuts, wake connections, and Bluetooth power restoration after sleep.") {
                    Toggle("Show action pop-ups", isOn: $settings.showHotkeyHUD).labelsHidden()
                }
            }

            Section("Auto-connect blocking") {
                SettingsRow(title: "Notify when blocked", symbol: "bell",
                            help: "Use Connect once in the notification to reconnect.") {
                    Toggle("Notify when blocked", isOn: Binding(
                        get: { settings.notifyWhenBlocked },
                        set: { state.setNotifyWhenBlocked($0) })).labelsHidden()
                }
                if settings.notifyWhenBlocked && state.notificationAccess == .notDetermined {
                    HStack {
                        Text("Allow notifications to use Connect once.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow Notifications…") { state.requestNotificationAccess() }
                            .controlSize(.small)
                    }
                } else if settings.notifyWhenBlocked && state.notificationAccess == .denied {
                    HStack {
                        Text("Notifications are off in macOS.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Notifications…") { state.openNotificationSettings() }
                            .controlSize(.small)
                    }
                }
                SettingsRow(title: "Check audio output after a block", symbol: "speaker.wave.2",
                            help: "If macOS leaves audio on a different output after the block, Bluetooth Control tries once to switch back.") {
                    Toggle("Check audio output after a block", isOn: $settings.restorePreviousAudioOutput).labelsHidden()
                }
            }

            Section("Updates") {
                HStack {
                    Text("Version")
                    Spacer()
                    if let build {
                        Text("\(version) (build \(build))")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(version).foregroundStyle(.secondary)
                    }
                }
                if let preferences = updates.preferences {
                    SettingsRow(title: "Automatically check for updates", symbol: "arrow.clockwise") {
                        Toggle("Automatically check for updates", isOn: Binding(
                            get: { updates.preferences?.automaticallyChecks ?? false },
                            set: { updates.setAutomaticChecks($0) }))
                            .labelsHidden()
                    }
                    SettingsRow(title: "Automatically install updates", symbol: "arrow.down.circle") {
                        Toggle("Automatically install updates", isOn: Binding(
                            get: { updates.preferences?.automaticallyInstalls ?? false },
                            set: { updates.setAutomaticInstallation($0) }))
                            .labelsHidden()
                            .disabled(!preferences.allowsAutomaticInstallation)
                    }
                    HStack {
                        Spacer()
                        Button("Check for Updates…") { updates.checkForUpdates() }
                            .disabled(!preferences.canCheck)
                    }
                } else {
                    Text("Updates aren’t available in this build.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Troubleshooting") {
                Text("Includes app and system details, device status, and event logs.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Export Diagnostics…") { state.exportDiagnostics() }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .textBackgroundColor))
        .frame(minWidth: 420, minHeight: 260)
        .id(renderPass)
        .onAppear {
            // Defer one runloop tick so the window is active before the rebuild.
            DispatchQueue.main.async { renderPass = 1 }
        }
    }
}

// MARK: - Sleep & Wake tab

struct SleepWakeTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section {
                SettingsRow(title: "Turn Bluetooth off during sleep", symbol: "moon.zzz",
                            help: "Bluetooth turns back on after wake only if it was on before sleep. Apple Watch unlock may be unavailable.") {
                    Toggle("Turn Bluetooth off during sleep", isOn: $settings.disableBluetoothDuringSleep)
                        .labelsHidden().disabled(!state.canTogglePower)
                }
                SettingsRow(title: "Restore connections after wake", symbol: "arrow.clockwise",
                            help: "Turns on Bluetooth if needed. Skips devices with auto-connect blocked unless allowed below.") {
                    Toggle("Restore connections after wake", isOn: $settings.restoreConnectionsAfterWake).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 8) {
                    SettingsRow(title: "Always connect specific devices after wake", symbol: "sun.max",
                                help: "Turns on Bluetooth if needed. Skips devices with auto-connect blocked unless allowed below.") {
                        Toggle("Always connect specific devices after wake", isOn: $settings.alwaysConnectAfterWake).labelsHidden()
                    }
                    if settings.alwaysConnectAfterWake {
                      if state.devices.isEmpty {
                          Text("No paired devices").foregroundStyle(.secondary).padding(.leading, 20)
                      } else {
                          ScrollView {
                              VStack(alignment: .leading, spacing: 6) {
                                  // Preserve the menu's connected/MRU/name order within each group.
                                  ForEach(state.devices.filter { !$0.isBlocked } + state.devices.filter { $0.isBlocked }) { device in
                                      HStack {
                                          Toggle(isOn: Binding(
                                              get: { settings.wakeDevices.contains(device.address) },
                                              set: { selected in
                                                  if selected { settings.wakeDevices.insert(device.address) }
                                                  else { settings.wakeDevices.remove(device.address) }
                                              })) {
                                                  Label(device.name, systemImage: device.symbolName)
                                              }
                                              .toggleStyle(.checkbox)
                                              .disabled(!settings.allowManualOnlyAfterWake && (device.isBlocked || settings.manualOnlyForAll) && !settings.wakeDevices.contains(device.address))
                                          Spacer()
                                          if !settings.allowManualOnlyAfterWake && (device.isBlocked || settings.manualOnlyForAll) {
                                              Text("Skipped — auto-connect blocked").font(.caption).foregroundStyle(.secondary)
                                          }
                                      }
                                  }
                              }
                              .frame(maxWidth: .infinity, alignment: .leading)
                          }
                          .frame(maxHeight: 240)
                          .padding(.leading, 20)
                          if settings.wakeDevices.isEmpty {
                              Text("Select at least one device.").font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
                          }
                      }
                    }
                }
                SettingsRow(title: "Allow wake connections despite blocking", symbol: "hand.raised.fill", blockIcon: true,
                            help: "Applies to both wake options, even when auto-connect is blocked for all devices. Your blocking settings stay in place.") {
                    Toggle("Allow wake connections despite blocking", isOn: $settings.allowManualOnlyAfterWake).labelsHidden()
                }
                if settings.manualOnlyForAll && !settings.allowManualOnlyAfterWake &&
                    (settings.restoreConnectionsAfterWake || settings.alwaysConnectAfterWake) {
                    Text("Wake connections are paused while auto-connect is blocked for all devices.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .textBackgroundColor))
        .frame(minWidth: 420, minHeight: 260)
        .onAppear { state.refresh() }
    }


}

private struct SettingsInfoButton: View {
    let title: String
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .popover(isPresented: $shown, arrowEdge: .trailing) {
            Text(text).frame(width: 280, alignment: .leading).padding()
        }
    }
}

/// Load the largest bundled representation so the Settings header stays sharp on Retina.
private struct AppIconView: View {
    private var icon: NSImage? {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let bundled = NSImage(contentsOf: url),
              let rep = bundled.representations.max(by: { $0.pixelsWide < $1.pixelsWide })
        else { return NSApp.applicationIconImage }
        let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        image.addRepresentation(rep)
        return image
    }

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            // Fallback to the app's symbol if the bundle icon is somehow unavailable.
            AutoConnectBlockIcon(size: 40)
                .foregroundStyle(.tint)
        }
    }
}

// MARK: - Shortcuts tab

struct ShortcutsTab: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: Settings

    // Address of the device selected in the "Add" picker
    @State private var addPickerSelection: String = ""
    @State private var showingAddRow = false

    // Devices not yet assigned a hotkey
    private var availableDevices: [BTDevice] {
        state.devices.filter { settings.hotkeyPerDevice[$0.address] == nil }
    }

    var body: some View {
        Form {
            Section {
                SettingsRow(title: "Show shortcut labels in menu", symbol: "keyboard") {
                    Toggle("Show shortcut labels in menu", isOn: $settings.showShortcutsInMenu).labelsHidden()
                }
                ShortcutSettingsRow(title: "Toggle last device", symbol: "arrow.triangle.2.circlepath") { conflict in
                    HotKeyField(combo: $settings.hotkeyToggleMRU,
                                validate: validator(for: .toggleConnectMRU),
                                failed: state.hotkeyFailures.contains(.toggleConnectMRU), conflict: conflict)
                }
                ShortcutSettingsRow(title: "Toggle blocking for all devices", symbol: "hand.raised.fill", blockIcon: true,
                                    help: "Individual auto-connect settings are preserved.") { conflict in
                    HotKeyField(combo: $settings.hotkeyToggleBlockAll,
                                validate: validator(for: .toggleBlockAll),
                                failed: state.hotkeyFailures.contains(.toggleBlockAll), conflict: conflict)
                }
                ShortcutSettingsRow(title: "Toggle menu", symbol: "menubar.arrow.down.rectangle") { conflict in
                    HotKeyField(combo: $settings.hotkeyOpenMenu,
                                validate: validator(for: .openMenu),
                                failed: state.hotkeyFailures.contains(.openMenu), conflict: conflict)
                }
                ShortcutSettingsRow(title: "Toggle Bluetooth", symbol: "power") { conflict in
                    HotKeyField(combo: $settings.hotkeyToggleBluetooth,
                                validate: validator(for: .toggleBluetooth),
                                failed: state.hotkeyFailures.contains(.toggleBluetooth), conflict: conflict)
                }
            }

            Section("Per device") {
                assignedRows

                if showingAddRow {
                    addRow
                } else if !availableDevices.isEmpty {
                    Menu {
                        ForEach(availableDevices, id: \.address) { device in
                            Button {
                                addPickerSelection = device.address
                                showingAddRow = true
                            } label: {
                                Label(device.name, systemImage: device.symbolName)
                            }
                        }
                    } label: {
                        Label("Add shortcut", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color(nsColor: .textBackgroundColor))
        .frame(minWidth: 420, minHeight: 260)
    }

    /// A duplicate-combo validator for `action`: rejects a combo already bound to a
    /// different action, returning its display name (else nil = accept).
    private func validator(for action: HotKeyAction) -> (KeyCombo) -> String? {
        { combo in
            settings.conflictingActionName(for: combo, excluding: action, deviceName: deviceName(for:))
        }
    }

    @ViewBuilder
    private var assignedRows: some View {
        let assigned = settings.hotkeyPerDevice.keys.sorted()
        ForEach(assigned, id: \.self) { address in
            ShortcutSettingsRow(title: deviceName(for: address), symbol: deviceSymbol(for: address)) { conflict in
                // Clearing a per-device combo removes the whole row (nothing left to keep).
                HotKeyField(combo: Binding(
                    get: { settings.hotkeyPerDevice[address] },
                    set: { newCombo in
                        if let c = newCombo {
                            settings.hotkeyPerDevice[address] = c
                        } else {
                            removeBinding(address)
                        }
                    }
                ), validate: validator(for: .connectDevice(address)),
                                failed: state.hotkeyFailures.contains(.connectDevice(address)), conflict: conflict)
            }
        }
    }

    @ViewBuilder
    private var addRow: some View {
        let address = addPickerSelection
        ShortcutSettingsRow(title: deviceName(for: address), symbol: deviceSymbol(for: address)) { conflict in
            HStack(spacing: 6) {
                HotKeyRecorderView(combo: Binding(
                    get: { nil },
                    set: { newCombo in
                        guard let combo = newCombo, showingAddRow, !addPickerSelection.isEmpty else { return }
                        let address = addPickerSelection
                        let name = deviceName(for: address)
                        settings.hotkeyPerDeviceNames[address] = name
                        settings.hotkeyPerDevice[address] = combo
                        showingAddRow = false
                    }
                ), validate: validator(for: .connectDevice(addPickerSelection)), beginOnAppear: true,
                   onFocusLost: { if addPickerSelection == address { showingAddRow = false } },
                   conflict: conflict)
                .frame(width: SettingsLayout.recorderWidth)
                Button { showingAddRow = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .frame(width: SettingsLayout.clearButtonWidth)
                .help("Cancel")
                .accessibilityLabel("Cancel")
            }
        }
    }

    private func removeBinding(_ address: String) {
        settings.hotkeyPerDevice.removeValue(forKey: address)
        settings.hotkeyPerDeviceNames.removeValue(forKey: address)
    }

    private func deviceName(for address: String) -> String {
        state.devices.first(where: { $0.address == address })?.name
            ?? settings.hotkeyPerDeviceNames[address]
            ?? address
    }

    /// Same device-type glyph the popover rows use. For a still-paired device this is its
    /// `symbolName`; for an unpaired one we reuse the name-based guess on the cached name.
    private func deviceSymbol(for address: String) -> String {
        if let device = state.devices.first(where: { $0.address == address }) {
            return device.symbolName
        }
        if let name = settings.hotkeyPerDeviceNames[address] {
            return DeviceKind.guessFromName(name).symbolName
        }
        return DeviceKind.unknown.symbolName
    }
}

// MARK: - Shared row

enum SettingsLayout {
    static let rowHeight: CGFloat = 20
    static let iconWidth: CGFloat = 22
    static let recorderWidth: CGFloat = 120
    static let clearButtonWidth: CGFloat = 16
}

/// Keep the recorder aligned with the title and let conflict text use the row's width.
private struct ShortcutSettingsRow<Trailing: View>: View {
    let title: String
    let symbol: String
    var blockIcon = false
    var help: String? = nil
    @ViewBuilder let trailing: (Binding<String?>) -> Trailing
    @State private var conflict: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            SettingsRow(title: title, symbol: symbol, blockIcon: blockIcon, help: help) {
                trailing($conflict)
            }
            if let conflict {
                Text(conflict)
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, SettingsLayout.clearButtonWidth + 6)
            }
        }
    }
}

/// A fixed-width hotkey recorder paired with a clear button. The recorder keeps a
/// constant width (so all fields line up on the right edge regardless of combo text);
/// the clear button slot is always reserved but the button only shows once a combo is
/// set, so empty and assigned rows align identically.
struct HotKeyField: View {
    @Binding var combo: KeyCombo?
    /// Returns an error message if the candidate combo can't be used (e.g. already bound).
    var validate: ((KeyCombo) -> String?)? = nil
    /// The system refused to register this combo (usually another app owns it).
    var failed: Bool = false
    var conflict: Binding<String?> = .constant(nil)

    var body: some View {
        HStack(spacing: 6) {
            if failed && combo != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Shortcut unavailable. Try a different one.")
                    .accessibilityLabel("Shortcut unavailable. Try a different one.")
            }
            HotKeyRecorderView(combo: $combo, validate: validate, conflict: conflict)
                .frame(width: SettingsLayout.recorderWidth)
            // Reserve the slot even when empty so the recorder edge never shifts.
            ZStack {
                if combo != nil {
                    Button {
                        combo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Clear shortcut")
                    .accessibilityLabel("Clear shortcut")
                }
            }
            .frame(width: SettingsLayout.clearButtonWidth)
        }
    }
}

/// A settings row with a leading SF Symbol, a title, and trailing content, all
/// vertically centered. Using an explicit centered `HStack` (instead of
/// `LabeledContent`) keeps an `NSViewRepresentable` recorder — which reports no text
/// baseline — aligned with the title text instead of drifting up.
struct SettingsRow<Trailing: View>: View {
    let title: String
    let symbol: String
    var blockIcon: Bool = false
    var trayPreview: (enabled: Bool, state: TrayState, count: Int, updateAvailable: Bool)? = nil
    var help: String? = nil
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var previewState: TrayState = .connected
    @State private var titleWidth: CGFloat = 0
    @State private var fullTitleWidth: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let trayPreview,
                   let image = TrayIcon.image(
                    for: hovering && trayPreview.enabled && !reduceMotion ? previewState : trayPreview.state,
                    connectedCount: hovering && trayPreview.enabled && !reduceMotion ? 2 : trayPreview.count,
                    dynamic: trayPreview.enabled, updateAvailable: trayPreview.updateAvailable) {
                    Image(nsImage: image)
                        .offset(x: (SettingsLayout.iconWidth - (TrayIcon.image(for: .idle, connectedCount: 0, dynamic: false)?.size.width ?? SettingsLayout.iconWidth)) / 2)
                        .accessibilityHidden(true)
                } else if blockIcon {
                    AutoConnectBlockIcon(size: 16)
                } else {
                    Image(systemName: symbol)
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: SettingsLayout.iconWidth, alignment: trayPreview == nil ? .center : .leading)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { titleWidth = $0 }
                .background {
                    Text(title)
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                        .accessibilityHidden(true)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { fullTitleWidth = $0 }
                }
                .help(titleWidth > 0 && fullTitleWidth - titleWidth > 0.5 ? title : "")
            if let help { SettingsInfoButton(title: "About \(title)", text: help) }
            Spacer(minLength: 12)
            trailing()
        }
        .frame(minHeight: SettingsLayout.rowHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .task(id: hovering && trayPreview?.enabled == true && !reduceMotion) {
            previewState = .connected
            guard hovering, trayPreview?.enabled == true, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                previewState = TraySettingsPreview.next(after: previewState)
            }
        }
    }
}
