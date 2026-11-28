import SwiftUI

/// One row styled like the system Bluetooth menu: a device-type glyph inside a round
/// chip · name (tap = connect/disconnect) · block toggle. The chip is tinted with the
/// system accent color (white glyph) when connected, and a neutral light-grey (dimmed glyph)
/// otherwise. While a connect/disconnect is in flight the glyph becomes a small spinner.
///
/// A blocked device reserves space for its auto-connect indicator.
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
                        .help("Shortcut: Connect or disconnect this device")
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
            if device.isBlocked && !settings.manualOnlyForAll {
                blockToggle
                    .opacity(active ? 0 : 1)
                    .allowsHitTesting(!active)
                    .accessibilityHidden(active)
            }
        }
        .overlay(alignment: .trailing) {
            if active && !settings.manualOnlyForAll {
                blockToggle
            }
        }
        // Row content sits on the shared content line, so the device chip lines up with
        // the header title and footer icons.
        .menuRowInset()
        .padding(.vertical, 3)
        // The rounded hover "pill" is a separate background, inset from the popover edge
        // by only `pillInset` — so it extends a little outside the content and hugs it,
        // like the system menu, without affecting where the content sits.
        .menuRowHighlight(active)
        .onHover { hovering = $0 }
    }

    private var accessibilityStatus: String {
        var parts = [device.isBusy ? "Connecting or disconnecting" : (device.isConnected ? "Connected" : "Not connected")]
        if device.isBlocked && !settings.manualOnlyForAll { parts.append("auto-connect blocked") }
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
        .help(battery.single == nil ? [
            battery.left.map { "Left \($0)%" },
            battery.right.map { "Right \($0)%" },
            battery.case.map { "Case \($0)%" },
        ].compactMap { $0 }.joined(separator: " · ") : "")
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

    private var blockToggle: some View {
        Button {
            state.setBlocked(!device.isBlocked, device: device)
        } label: {
            AutoConnectBlockIcon()
                .foregroundStyle(device.isBlocked ? Color.accentColor : Color.secondary)
                .frame(height: 26)
        }
        .buttonStyle(.borderless)
        .help(device.isBlocked ? "Allow auto-connect" : "Block auto-connect")
        .accessibilityLabel(device.isBlocked ? "Auto-connect blocked, \(device.name)" : "Block auto-connect, \(device.name)")
        .accessibilityHint(device.isBlocked ? "Allows auto-connect" : "")
    }
}
