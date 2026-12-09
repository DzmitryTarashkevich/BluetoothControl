import SwiftUI
import AppKit

struct MenuContentView: View {
    private static let bluetoothSettingsIcon: Image = {
        guard let glyph = NSImage(named: NSImage.bluetoothTemplateName) else {
            return Bundle.main.image(forResource: "btSettingsTemplate")
                .map { Image(nsImage: $0) } ?? Image(systemName: "antenna.radiowaves.left.and.right")
        }
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            glyph.draw(in: NSRect(x: 1.5, y: -1.125, width: 16, height: 21))
            return true
        }
        icon.isTemplate = true
        return Image(nsImage: icon)
    }()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: AppState
    @ObservedObject private var settings: Settings
    @ObservedObject private var updates: UpdateController
    let quit: () -> Void
    var showUpdate: () -> Void = {}
    @State private var quitHovering = false
    @State private var moreMenuOpen = false
    @State private var moreTriggerHovered = false
    @State private var moreCommandsHovered = false
    @State private var moreOpenTask: Task<Void, Never>?
    @State private var moreCloseTask: Task<Void, Never>?
    // The keyboard-highlighted device (drives the pill + ↑/↓/Return). This is a plain @State
    // we fully control — NOT @FocusState — because @FocusState in a reused NSHostingView keeps
    // syncing to AppKit's first responder and the highlight wouldn't clear on a later open.
    @State private var highlightedDevice: String?
    // @FocusState only exists to receive key presses; we mirror highlightedDevice into it.
    @FocusState private var keyboardFocus: String?

    init(state: AppState, updates: UpdateController, quit: @escaping () -> Void) {
        self.state = state
        self.settings = state.settings
        self.updates = updates
        self.quit = quit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            deviceControls
            VStack(spacing: 0) {
                if moreMenuOpen {
                    moreCommands
                        .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .clipped()
            if updates.updateAvailable {
                MoreMenuRow(title: "Update Available…", icon: Image(systemName: "arrow.up"),
                            shortcut: nil, action: showUpdate)
                    .disabled(updates.preferences?.canCheck != true)
                    .padding(.top, 4)
                Divider().padding(.horizontal, MenuLayout.contentInset)
            }
            footer
        }
        .frame(width: MenuLayout.panelWidth)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: moreMenuOpen)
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
                moreOpenTask?.cancel()
                moreMenuOpen = false
                state.toggle(d)
                return .handled
            }
            return .ignored
        }
        // Esc-to-close is handled by the panel's cancelOperation (works even when no SwiftUI
        // control has focus); see DropdownPanel.
        .onChange(of: state.keyboardFocusRequest) { highlightFirstDevice() }
        .onChange(of: moreMenuOpen) { state.menuLayoutChanged.send() }
        .onChange(of: updates.updateAvailable) { state.menuLayoutChanged.send() }
        // Clear the highlight when asked (menu close + every open) so the pill never persists
        // into a later (e.g. mouse) open. Driving a plain @State makes this reliably stick.
        .onChange(of: state.clearHighlightRequest) {
            highlightedDevice = nil
            keyboardFocus = nil
            moreMenuOpen = false
            moreOpenTask?.cancel()
            moreCloseTask?.cancel()
            moreTriggerHovered = false
            moreCommandsHovered = false
        }
        // Keep the real keyboard focus in sync with our highlight so key presses land.
        .onChange(of: highlightedDevice) { keyboardFocus = highlightedDevice }
        .onChange(of: keyboardFocus) {
            if keyboardFocus != nil {
                moreOpenTask?.cancel()
                moreMenuOpen = false
            }
        }
    }

    private var deviceControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // When Bluetooth is off the device list and its dividers disappear.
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
        }
        .contentShape(Rectangle())
        // Close the disclosure while allowing the tapped device control to act as usual.
        .simultaneousGesture(TapGesture().onEnded {
            moreOpenTask?.cancel()
            moreMenuOpen = false
        },
                             including: moreMenuOpen ? .all : .subviews)
    }

    private var moreCommands: some View {
        VStack(spacing: 1) {
            MoreMenuRow(title: "Pair Device…", icon: Image(systemName: "plus"),
                        shortcut: settings.showShortcutsInMenu ? "⌘N" : nil, action: state.pairDevice)
                .disabled(!state.canPairDevice)
            MoreMenuRow(title: "App Settings…", icon: Image(systemName: "gearshape"),
                        shortcut: settings.showShortcutsInMenu ? "⌘," : nil,
                            action: state.openSettings)
            MoreMenuRow(title: "Bluetooth Settings…", icon: Self.bluetoothSettingsIcon,
                        shortcut: settings.showShortcutsInMenu ? "⌥⌘," : nil,
                            action: state.openBluetoothSettings)
            Divider().padding(.horizontal, MenuLayout.contentInset)
        }
        .padding(.top, 4)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onHover { hovering in
            moreCommandsHovered = hovering
            if hovering { moreCloseTask?.cancel() }
            else { scheduleMoreClose() }
        }
    }

    /// Move the highlight up/down the device list, clamping at the ends. Starts from the
    /// connected/first device if nothing is highlighted yet.
    private func moveHighlight(_ delta: Int) {
        moreOpenTask?.cancel()
        let devices = state.devices
        guard !devices.isEmpty else { return }
        moreMenuOpen = false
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
                AutoConnectBlockIcon()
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
                    .help("Shortcut: Turn Bluetooth on or off")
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
            Label("Bluetooth access not allowed", systemImage: "exclamationmark.triangle")
                .font(.callout.weight(.semibold))
            Text("Allow Bluetooth access in System Settings to see devices and block auto-connect.")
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
            Text("No paired devices")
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

            Button {
                moreOpenTask?.cancel()
                if !moreTriggerHovered { moreMenuOpen.toggle() }
                else { moreMenuOpen = true }
            } label: {
                HStack(spacing: 5) {
                    Text("More")
                    Image(systemName: moreMenuOpen ? "chevron.down" : "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            // Cover the full footer height, joining the commands' hover area at the divider.
            .frame(height: MenuLayout.footerHeight)
            .contentShape(Rectangle())
            .onHover { hovering in
                moreTriggerHovered = hovering
                if hovering {
                    moreCloseTask?.cancel()
                    scheduleMoreOpen()
                } else {
                    moreOpenTask?.cancel()
                    scheduleMoreClose()
                }
            }
            .accessibilityValue(moreMenuOpen ? "Expanded" : "Collapsed")
        }
        .menuRowInset()
        .frame(height: MenuLayout.footerHeight)
    }

    private func scheduleMoreOpen() {
        moreOpenTask?.cancel()
        guard !moreMenuOpen else { return }
        moreOpenTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, moreTriggerHovered else { return }
            moreMenuOpen = true
        }
    }

    private func scheduleMoreClose() {
        moreCloseTask?.cancel()
        moreCloseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, !moreTriggerHovered, !moreCommandsHovered else { return }
            moreMenuOpen = false
        }
    }
}

/// Menu commands share the device rows' alignment and hover treatment.
private struct MoreMenuRow: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let icon: Image
    let shortcut: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 0)
                if let shortcut {
                    Text(shortcut).foregroundStyle(.secondary)
                }
            }
            .menuRowInset()
            .frame(minHeight: 32)
            .opacity(isEnabled ? 1 : 0.45)
            .menuRowHighlight(hovering && isEnabled)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
