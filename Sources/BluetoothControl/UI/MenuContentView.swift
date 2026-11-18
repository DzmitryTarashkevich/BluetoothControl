import SwiftUI
import AppKit

struct MenuContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var settings: Settings
    let quit: () -> Void
    @State private var quitHovering = false
    // The keyboard-highlighted device (drives the pill + ↑/↓/Return). This is a plain @State
    // we fully control — NOT @FocusState — because @FocusState in a reused NSHostingView keeps
    // syncing to AppKit's first responder and the highlight wouldn't clear on a later open.
    @State private var highlightedDevice: String?
    // @FocusState only exists to receive key presses; we mirror highlightedDevice into it.
    @FocusState private var keyboardFocus: String?

    init(state: AppState, quit: @escaping () -> Void) {
        self.state = state
        self.settings = state.settings
        self.quit = quit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // When Bluetooth is off the whole device list (and its dividers) disappears,
            // like the system menu; only the header toggle and footer remain.
            if !state.bluetoothAuthorized {
                Divider().padding(.horizontal, MenuLayout.contentInset)
                unauthorizedNotice
                Divider().padding(.horizontal, MenuLayout.contentInset)
            } else if state.bluetoothPoweredOn {
                Divider().padding(.horizontal, MenuLayout.contentInset)
                deviceList
                Divider().padding(.horizontal, MenuLayout.contentInset)
            }
            if let notice = state.wakeSelectionNotice {
                Text(notice)
                    .font(.caption).foregroundStyle(.secondary)
                    .menuRowInset().padding(.vertical, 6)
            }
            footer
        }
        .frame(width: MenuLayout.panelWidth)
        .background(.clear)
        // The panel's background is a real NSVisualEffectView (system vibrancy); the
        // SwiftUI content stays transparent so that blur shows through. The hosting view's
        // intrinsic size drives the panel size.
        //
        // Keyboard navigation: ↑/↓ move the focused device row, Return connects/disconnects
        // it, Esc closes the menu. The focus is requested when the menu is opened via the
        // hotkey (see AppState.keyboardFocusRequest), so it can be driven from the keyboard.
        .onKeyPress(.upArrow) { moveHighlight(-1); return .handled }
        .onKeyPress(.downArrow) { moveHighlight(1); return .handled }
        .onKeyPress(.return) {
            if let addr = highlightedDevice, let d = state.devices.first(where: { $0.address == addr }) {
                state.toggle(d)
                return .handled
            }
            return .ignored
        }
        // Esc-to-close is handled by the panel's cancelOperation (works even when no SwiftUI
        // control has focus); see DropdownPanel.
        .onChange(of: state.keyboardFocusRequest) { highlightFirstDevice() }
        // Clear the highlight when asked (menu close + every open) so the pill never persists
        // into a later (e.g. mouse) open. Driving a plain @State makes this reliably stick.
        .onChange(of: state.clearHighlightRequest) {
            highlightedDevice = nil
            keyboardFocus = nil
        }
        // Keep the real keyboard focus in sync with our highlight so key presses land.
        .onChange(of: highlightedDevice) { keyboardFocus = highlightedDevice }
    }

    /// Move the highlight up/down the device list, clamping at the ends. Starts from the
    /// connected/first device if nothing is highlighted yet.
    private func moveHighlight(_ delta: Int) {
        let devices = state.devices
        guard !devices.isEmpty else { return }
        let current = highlightedDevice.flatMap { addr in devices.firstIndex { $0.address == addr } }
        let next = current.map { max(0, min(devices.count - 1, $0 + delta)) }
            ?? (delta > 0 ? 0 : devices.count - 1)
        highlightedDevice = devices[next].address
    }

    /// Highlight the first device when the menu is opened from the keyboard (prefer a
    /// connected one so Return toggles the device you most likely mean).
    private func highlightFirstDevice() {
        guard state.bluetoothPoweredOn else { return }
        highlightedDevice = state.devices.first(where: \.isConnected)?.address
            ?? state.devices.first?.address
    }

    /// Drives the Bluetooth power switch; writes go through the controller, the displayed
    /// value follows `state.bluetoothPoweredOn` (updated by CoreBluetooth events).
    private var bluetoothPower: Binding<Bool> {
        Binding(get: { state.bluetoothPoweredOn },
                set: { state.setBluetoothPower($0) })
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Bluetooth Control").font(.headline).lineLimit(1)
            Spacer(minLength: 2)
            Button { state.toggleBlockAll() } label: {
                Image(systemName: "hand.tap")
                    .font(.title3)
                    .foregroundStyle(blockAllColor)
            }
            .buttonStyle(.borderless)
            .help(blockAllHelp + (settings.showShortcutsInMenu ? settings.hotkeyToggleBlockAll.map { " (\($0.displayString))" } ?? "" : ""))
            .accessibilityLabel(blockAllHelp)
            .frame(width: 22)
            // Show the Toggle-Bluetooth shortcut beside the switch (if one is assigned),
            // same style as the per-device shortcut badge in DeviceRow.
            if settings.showShortcutsInMenu, let combo = state.settings.hotkeyToggleBluetooth {
                Text(combo.displayString)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("Global shortcut: turn Bluetooth on / off")
            }
            // Real on/off power switch — right side, matching the system Bluetooth menu.
            // Hidden when the private power API is unavailable or access is denied.
            if state.canTogglePower && state.bluetoothAuthorized {
                Toggle("Bluetooth", isOn: bluetoothPower)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(state.bluetoothPoweredOn
                          ? "Turn Bluetooth off"
                          : "Turn Bluetooth on")
            }
        }
        .menuRowInset()
        .frame(height: MenuLayout.headerHeight)
    }

    private var blockAllColor: Color {
        settings.manualOnlyForAll ? .accentColor : .secondary
    }

    private var blockAllHelp: String {
        settings.manualOnlyForAll ? "Use individual auto-connect settings" : "Block auto-connect for all devices"
    }

    /// Shown instead of the device list when Bluetooth access is denied or restricted.
    private var unauthorizedNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Bluetooth access is off", systemImage: "exclamationmark.triangle")
                .font(.callout.weight(.semibold))
            Text("Bluetooth Control can't see or block devices until you allow Bluetooth for it in Privacy & Security.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Privacy Settings") { state.openPrivacySettings() }
                .controlSize(.small)
        }
        .menuRowInset()
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var deviceList: some View {
        if state.devices.isEmpty {
            Text("No paired devices.\nGrant Bluetooth access if this is unexpected.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(12)
        } else {
            // Rows at their natural height; the ScrollView is just an overflow container.
            // The panel height is capped in AppKit (resizePanelToContent), so a short list
            // sizes snugly and only a long one scrolls. `.basedOnSize` keeps scrolling
            // inert while the content fits. We deliberately do NOT measure the height here
            // (a GeometryReader/self-measuring ScrollView previously caused layout thrash).
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(state.devices) { device in
                            DeviceRow(device: device, state: state, settings: state.settings,
                                      isFocused: highlightedDevice == device.address)
                                .focusable()
                                .focused($keyboardFocus, equals: device.address)
                                // Suppress the system focus ring here, where .focusable()
                                // draws it — the row's own pill (driven by isFocused) is the
                                // focus indicator, with the correct symmetric inset.
                                .focusEffectDisabled()
                                .id(device.address)
                        }
                    }
                    .padding(.vertical, 4)
                    .background(OverlayScroller())
                }
                .frame(maxHeight: MenuLayout.maxPanelHeight)
                .scrollBounceBehavior(.basedOnSize)
                // Keep the highlighted row visible as ↑/↓ walk a list taller than the panel.
                .onChange(of: highlightedDevice) {
                    guard let addr = highlightedDevice else { return }
                    withAnimation { proxy.scrollTo(addr, anchor: .center) }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Quit")
                // ⌘Q hint, mirroring the shortcut handled in DropdownPanel. Same font as
                // "Quit", just dimmed — so it sits on the same baseline at the same size.
                if settings.showShortcutsInMenu {
                    Text("⌘Q")
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .onHover { quitHovering = $0 }
            .onTapGesture { quit() }
            .opacity(quitHovering ? 0.6 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Quit Bluetooth Control")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { quit() }

            Spacer()

            // System Bluetooth settings — custom monochrome template icon (user-supplied
            // asset). Falls back to an SF Symbol until the asset is bundled.
            Button { state.openBluetoothSettings() } label: {
                btSettingsIcon
            }
            .buttonStyle(.borderless)
            .help("Open Bluetooth system settings")
            .accessibilityLabel("Open Bluetooth system settings")
            .padding(.trailing, 10)

            // App (our) settings — the standard gear. ⌘, (the macOS-standard Preferences key)
            // is handled in DropdownPanel; shown here only as the hover tooltip.
            Button { state.openSettings() } label: {
                Image(systemName: "gearshape").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Open Bluetooth Control settings (⌘,)")
            .accessibilityLabel("Bluetooth Control settings")
        }
        .menuRowInset()
        .frame(height: MenuLayout.footerHeight)
    }

    /// System-Bluetooth-settings glyph: a user-supplied monochrome template PNG, tinted
    /// like the gear beside it. Falls back to an SF Symbol if the asset is absent.
    @ViewBuilder
    private var btSettingsIcon: some View {
        if let nsImage = Self.btSettingsImage {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: "gearshape.2").foregroundStyle(.secondary)
        }
    }

    /// Loaded once: the system-Bluetooth-settings glyph as a multi-resolution template
    /// image (1x/2x/3x reps for crisp Retina rendering), marked as a template so SwiftUI
    /// tints it like the gear beside it.
    private static let btSettingsImage: NSImage? = {
        let reps: [NSImageRep] = ["btSettingsTemplate", "btSettingsTemplate@2x", "btSettingsTemplate@3x"]
            .compactMap { Bundle.main.url(forResource: $0, withExtension: "png") }
            .compactMap { NSImage(contentsOf: $0)?.representations.first }
        guard !reps.isEmpty else { return nil }
        let image = NSImage()
        reps.forEach { image.addRepresentation($0) }
        image.size = NSSize(width: 18, height: 18)   // logical pt size; reps drive Retina
        image.isTemplate = true
        return image
    }()
}
