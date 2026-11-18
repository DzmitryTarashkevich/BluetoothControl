import SwiftUI

/// One row styled like the system Bluetooth menu: a device-type glyph inside a round
/// chip · name (tap = connect/disconnect) · block toggle. The chip is tinted with the
/// system accent color (white glyph) when connected, and a neutral light-grey (dimmed glyph)
/// otherwise. While a connect/disconnect is in flight the glyph becomes a small spinner.
///
/// Persistent manual-only and allowance indicators take space only when active.
/// Hover or keyboard focus reveals actions in an overlay without moving row content.
struct DeviceRow: View {
    let device: BTDevice
    @ObservedObject var state: AppState
    // Observe Settings too so the per-device shortcut badge updates live when reassigned.
    @ObservedObject var settings: Settings
    // Highlighted by keyboard navigation (↑/↓). Shows the same pill as hover and reveals
    // the block control, so the focused row looks and acts like a hovered one.
    var isFocused: Bool = false
    @State private var hovering = false

    private let chipSize: CGFloat = 26
    private let indicatorSpacing: CGFloat = 6

    /// The row is "active" (pill shown, block control revealed) when hovered OR keyboard-focused.
    private var active: Bool { hovering || isFocused }

    var body: some View {
        HStack(spacing: indicatorSpacing) {
            HStack(spacing: indicatorSpacing) {
                HStack(spacing: 8) {
                    chip
                    Text(device.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .help(device.isConnected ? "Disconnect" : "Connect")
                if device.isConnected, let battery = device.battery {
                    batteryBadge(battery)
                        .opacity(active ? 0 : 1)
                        .layoutPriority(1)
                }
                if settings.showShortcutsInMenu, let combo = settings.hotkeyPerDevice[device.address] {
                    Text(combo.displayString)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("Global shortcut: connect / disconnect this device")
                        .opacity(active ? 0 : 1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { state.toggle(device) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(device.name)
            .accessibilityValue(accessibilityStatus)
            .accessibilityHint(device.isConnected ? "Disconnects the device" : "Connects the device")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { state.toggle(device) }
            if (device.isBlocked && !settings.manualOnlyForAll) || device.allowanceRemaining != nil {
                blockToggle(showActions: false)
                    .opacity(active ? 0 : 1)
                    .allowsHitTesting(!active)
                    .accessibilityHidden(active)
            }
        }
        .overlay(alignment: .trailing) {
            if active {
                blockToggle(showActions: true)
            }
        }
        // Row content sits on the shared content line, so the device chip lines up with
        // the header title and footer icons.
        .menuRowInset()
        .padding(.vertical, 3)
        // The rounded hover "pill" is a separate background, inset from the popover edge
        // by only `pillInset` — so it extends a little outside the content and hugs it,
        // like the system menu, without affecting where the content sits.
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : Color.clear)
                .padding(.horizontal, MenuLayout.pillInset)
        )
        .onHover { hovering = $0 }
    }

    private var accessibilityStatus: String {
        var parts = [device.isBusy ? "Working" : (device.isConnected ? "Connected" : "Not connected")]
        if device.isBlocked && !settings.manualOnlyForAll { parts.append("auto-connect blocked") }
        if let remaining = device.allowanceRemaining {
            parts.append("auto-connect allowed for \(Self.shortDuration(remaining))")
        }
        if device.isConnected, let battery = device.battery { parts.append("battery \(battery.summary)") }
        return parts.joined(separator: ", ")
    }

    /// Battery level like the system Bluetooth menu: a level glyph plus percent for single-
    /// battery devices; "L · R · Case" text for AirPods-style devices. Red when low.
    private func batteryBadge(_ battery: BatteryInfo) -> some View {
        HStack(spacing: 0) {
            Text(battery.summary).monospacedDigit()
            if battery.single != nil, let level = battery.lowest {
                Image(systemName: BatteryInfo.symbolName(for: level))
                    .imageScale(.large)
            }
        }
        .font(.callout)
        .foregroundStyle(battery.isLow ? Color.red : Color.secondary)
        .lineLimit(1)
        .fixedSize()
        .help("Battery: \(battery.summary)")
    }

    /// Round device-type chip doubling as the connection indicator.
    private var chip: some View {
        ZStack {
            Circle()
                .fill(device.isConnected ? Color.accentColor
                                         : Color.secondary.opacity(0.15))
            if device.isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: device.symbolName)
                    .font(.system(size: 13))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(device.isConnected ? Color.white : Color.secondary)
            }
        }
        .frame(width: chipSize, height: chipSize)
    }

    /// Blocked → always-visible hand.tap (click to allow). When the timed-pass setting
    /// is enabled and hovered, also shows a ⏸ 1h button to grant a 1-hour allowance; while
    /// the allowance is active, shows the remaining time. Allowed → dimmed hand.tap on hover.
    @ViewBuilder
    private func blockToggle(showActions: Bool) -> some View {
        if settings.manualOnlyForAll {
            if let remaining = device.allowanceRemaining {
                Button { state.clearTimedPass(device: device) } label: {
                    pauseLabel(Self.shortDuration(remaining)).foregroundStyle(Color.secondary)
                }.buttonStyle(.borderless)
                    .help("End temporary auto-connect allowance")
                    .accessibilityLabel("Cancel temporary auto-connect for \(device.name)")
            } else if settings.allowTimedPass && showActions {
                Button { state.allowFor(3600, device: device) } label: {
                    pauseLabel("1h")
                }.buttonStyle(.borderless).help("Allow auto-connect for 1 hour")
            }
        } else if !device.isBlocked, let remaining = device.allowanceRemaining {
            Button { state.clearTimedPass(device: device) } label: {
                pauseLabel(Self.shortDuration(remaining)).foregroundStyle(Color.secondary)
            }.buttonStyle(.borderless).help("End temporary auto-connect allowance")
        } else if device.isBlocked {
            // Keep the temporary allowance and manual control visually grouped.
            HStack(spacing: indicatorSpacing) {
                if settings.allowTimedPass && (showActions || device.allowanceRemaining != nil) {
                    Button {
                        if device.allowanceRemaining != nil {
                            state.clearTimedPass(device: device)
                        } else {
                            state.allowFor(3600, device: device)
                        }
                    } label: {
                        pauseLabel(device.allowanceRemaining.map { Self.shortDuration($0) } ?? "1h")
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(device.allowanceRemaining != nil
                          ? "End temporary auto-connect allowance"
                          : "Allow auto-connect for 1 hour")
                    .accessibilityLabel(device.allowanceRemaining != nil ? "Cancel temporary auto-connect" : "Allow auto-connect for 1 hour")
                }
                Button {
                    state.setBlocked(false, device: device)
                } label: {
                    let iconColor = device.allowanceRemaining != nil ? Color.secondary : Color.accentColor
                    Image(systemName: "hand.tap")
                        .foregroundStyle(iconColor)
                        .frame(height: 26)
                }
                .buttonStyle(.borderless)
                .help(device.allowanceRemaining != nil
                      ? "Allow auto-connect"
                      : "Allow auto-connect")
                .accessibilityLabel("Auto-connect blocked, \(device.name)")
                .accessibilityHint("Allows auto-connect")
            }
        } else if showActions {
            Button {
                state.setBlocked(true, device: device)
            } label: {
                Image(systemName: "hand.tap")
                    .foregroundStyle(Color.secondary)
                    .frame(height: 26)
            }
            .buttonStyle(.borderless)
            .help("Block auto-connect")
            .accessibilityLabel("Block auto-connect, \(device.name)")
        }
    }

    private func pauseLabel(_ duration: String) -> some View {
        HStack(spacing: 0) {
            Image(systemName: "pause.circle.fill")
            Text(duration).font(.caption2.monospacedDigit())
        }
        .fixedSize()
    }

    private static func shortDuration(_ s: TimeInterval) -> String {
        let m = Int(s) / 60
        return m >= 1 ? "\(m)m" : "\(Int(s))s"
    }
}
