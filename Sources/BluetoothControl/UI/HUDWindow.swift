import AppKit
import SwiftUI

/// A slim toast shown near the top-right (under the menu bar) when a hotkey fires.
///
/// macOS has no public API for the system HUD (volume/brightness) — that lives in the
/// private OSD.framework, which is off-limits. This is a borderless panel whose content
/// uses the same system glass as the menu on macOS 26 and the popover material on older
/// releases. A transparent SwiftUI row hosts the icon, label, and status badge.
///
/// Several toasts can be on screen at once (e.g. two devices connecting, or a device plus
/// the Bluetooth-power toggle); HUDManager owns them and stacks them downward from the
/// corner, routing each completion to the right one.
@MainActor
final class HUDWindow {
    let panel: NSPanel
    private let model = HUDModel()
    private var hideTimer: Timer?
    private var presentationGeneration: UInt = 0
    private var isHovered = false
    private var dismissAt: Date?
    /// Called when this toast has fully faded out, so the manager can drop + restack.
    var onDismissed: (() -> Void)?

    static let width: CGFloat = 300
    static let height: CGFloat = 42
    private static let cornerRadius: CGFloat = 12

    static func size(for intent: HUDIntent) -> NSSize {
        intent == .wakePaused ? NSSize(width: 360, height: 62) : NSSize(width: width, height: height)
    }

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: HUDWindow.width, height: HUDWindow.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        configureBackground()
    }

    private func configureBackground() {
        let host = NSHostingView(rootView: HUDToast(model: model, onHover: { [weak self] hovered in self?.setHovered(hovered) }))
        let bounds = NSRect(origin: .zero, size: panel.contentRect(forFrameRect: panel.frame).size)
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.cornerRadius = Self.cornerRadius
            glass.wantsLayer = true
            glass.layer?.cornerRadius = Self.cornerRadius
            glass.layer?.cornerCurve = .continuous
            glass.layer?.masksToBounds = true
            host.layer?.cornerRadius = Self.cornerRadius
            host.layer?.cornerCurve = .continuous
            host.layer?.masksToBounds = true
            glass.contentView = host
            panel.contentView = glass
        } else {
            let effect = NSVisualEffectView(frame: bounds)
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.maskImage = NSImage.roundedMask(radius: Self.cornerRadius)
            effect.autoresizingMask = [.width, .height]
            effect.addSubview(host)
            panel.contentView = effect
        }
    }

    /// Show the toast with a spinner.
    func prepare(intent: HUDIntent) {
        panel.ignoresMouseEvents = intent != .wakePaused
        panel.setContentSize(Self.size(for: intent))
        configureBackground()
    }

    func show(symbolName: String, deviceName: String, intent: HUDIntent) {
        presentationGeneration &+= 1
        hideTimer?.invalidate()
        hideTimer = nil
        isHovered = false
        dismissAt = nil

        model.symbolName = symbolName
        model.deviceName = deviceName
        model.intent = intent
        model.actionText = intent.progressText
        model.phase = .inProgress

        panel.alphaValue = 0
        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
    }

    /// Settle into the final state, then fade out after a short hold.
    func complete(success: Bool) {
        presentationGeneration &+= 1
        // A repeated completion can arrive while an earlier result is fading.
        panel.animator().alphaValue = 1
        model.phase = success ? .success : .failure
        model.actionText = success ? model.intent.successText : model.intent.failureText

        hideTimer?.invalidate()
        let duration: TimeInterval = model.intent == .wakePaused ? 3 : 1.1
        let deadline = Date().addingTimeInterval(duration)
        dismissAt = deadline
        hideTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.dismissAt == deadline, !self.isHovered else { return }
                self.fadeOut(generation: self.presentationGeneration)
            }
        }
    }

    func setHovered(_ hovered: Bool) {
        guard model.intent == .wakePaused else { return }
        isHovered = hovered
        if hovered {
            presentationGeneration &+= 1
            panel.animator().alphaValue = 1
        } else if let dismissAt, Date() >= dismissAt {
            fadeOut(generation: presentationGeneration)
        }
    }

    /// Move the toast to `origin`. Animated when restacking an already-visible toast.
    func setFrameOrigin(_ origin: NSPoint, animated: Bool) {
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                var frame = panel.frame
                frame.origin = origin
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrameOrigin(origin)
        }
    }

    private func fadeOut(generation: UInt) {
        guard generation == presentationGeneration else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.presentationGeneration == generation else { return }
                self.panel.orderOut(nil)
                self.onDismissed?()
            }
        })
    }
}

extension NSImage {
    /// A resizable rounded-rectangle mask for a visual-effect view (menu panel, HUDs): cap
    /// insets keep the corners crisp at any size, so the material is drawn only inside the
    /// rounded shape with no opaque rectangular sliver in the corners.
    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Owns the on-screen toasts. Each is keyed (device address, or a sentinel for the
/// Bluetooth-power toast) so a completion routes to the right one even when several run at
/// once. A repeated key reuses its existing toast instead of creating a duplicate.
///
/// Toasts stack downward from the top-right corner (newest on top), each fully independent
/// (own spinner, result, dismissal timer). Anchored to a fixed corner inset rather than the
/// menu-bar icon — the icon may be hidden in the overflow, which is exactly when feedback is
/// needed most.
@MainActor
final class HUDManager {
    static let bluetoothKey = "__bluetooth_power__"
    var menuFrame: (() -> NSRect?)?

    private var huds: [(key: String, operationID: UUID?, hud: HUDWindow)] = []

    /// Begin (or restart) a toast for `key`. Returns it so the caller can complete it.
    @discardableResult
    func begin(key: String, symbolName: String, deviceName: String, intent: HUDIntent,
               operationID: UUID? = nil) -> HUDWindow {
        let isNew = !huds.contains { $0.key == key }
        let hud: HUDWindow
        if let index = huds.firstIndex(where: { $0.key == key }) {
            hud = huds.remove(at: index).hud
        } else {
            hud = HUDWindow()
            hud.onDismissed = { [weak self] in self?.remove(key: key) }
        }
        huds.insert((key, operationID, hud), at: 0)
        hud.prepare(intent: intent)
        // Position BEFORE showing. A freshly-created panel sits at origin (0,0) — the screen's
        // bottom-left — so ordering it front before placing it would flash there (and an
        // animated restack would visibly fly in from the corner). Place new toasts without
        // animation; only animate existing toasts shifting to make room.
        layoutHUDs(animatingExisting: true, skipAnimationFor: isNew ? hud : nil)
        hud.show(symbolName: symbolName, deviceName: deviceName, intent: intent)
        return hud
    }

    func complete(key: String, success: Bool, operationID: UUID? = nil) {
        huds.first(where: { $0.key == key && $0.operationID == operationID })?.hud.complete(success: success)
    }

    /// Whether a toast for `key` is currently on screen (used to route ambiguous completions).
    func hasHUD(key: String) -> Bool {
        huds.contains { $0.key == key }
    }

    private func remove(key: String) {
        huds.removeAll { $0.key == key }
        layoutHUDs(animatingExisting: true, skipAnimationFor: nil)
    }

    /// Lay the toasts out as a top-right vertical stack, newest on top. `skipAnimationFor`
    /// is placed instantly (used for a just-created toast so it doesn't fly in from origin);
    /// the rest animate when `animatingExisting` is true.
    private func layoutHUDs(animatingExisting: Bool, skipAnimationFor: HUDWindow?) {
        guard !huds.isEmpty else { return }
        let menu = menuFrame?()
        let screen = menu.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let sf = screen.visibleFrame
        let gap: CGFloat = 8
        let widest = huds.map { $0.hud.panel.frame.width }.max() ?? HUDWindow.width
        let start = Self.popupFrame(screen: sf, avoiding: menu, height: huds[0].hud.panel.frame.height, width: widest)
        var top = start.maxY
        for entry in huds {
            let y = top - entry.hud.panel.frame.height
            let animate = animatingExisting && entry.hud !== skipAnimationFor
            entry.hud.setFrameOrigin(NSPoint(x: start.maxX - entry.hud.panel.frame.width, y: y), animated: animate)
            top = y - gap
        }
    }

    static func popupFrame(screen: NSRect, avoiding menu: NSRect?,
                           height: CGFloat = HUDWindow.height, width: CGFloat = HUDWindow.width) -> NSRect {
        let inset: CGFloat = 12
        var frame = NSRect(x: screen.maxX - width - inset,
                           y: screen.maxY - height - inset,
                           width: width, height: height)
        guard let menu, frame.intersects(menu) else { return frame }
        let left = menu.minX - inset - frame.width
        if left >= screen.minX + inset {
            frame.origin.x = left
        } else {
            frame.origin.y = max(screen.minY + inset, menu.minY - inset - frame.height)
        }
        return frame
    }
}

// MARK: - SwiftUI content

enum HUDPhase { case inProgress, success, failure }

/// What the HUD is reporting. Drives the status glyph, its color, and the text.
/// Green = connecting/connected and Bluetooth on; red = disconnecting/disconnected and
/// Bluetooth off — so the color alone tells you which direction the action went.
enum HUDIntent {
    case connect
    case disconnect
    case bluetoothOn
    case bluetoothOff
    case wakePaused

    var progressText: String {
        switch self {
        case .connect:      return "Connecting…"
        case .disconnect:   return "Disconnecting…"
        case .bluetoothOn:  return "Turning on…"
        case .bluetoothOff: return "Turning off…"
        case .wakePaused: return "Paused"
        }
    }
    var successText: String {
        switch self {
        case .connect:      return "Connected"
        case .disconnect:   return "Disconnected"
        case .bluetoothOn:  return "On"
        case .bluetoothOff: return "Off"
        case .wakePaused: return "Paused"
        }
    }
    var failureText: String {
        switch self {
        case .connect:      return "Couldn’t connect"
        case .disconnect:   return "Couldn’t disconnect"
        case .bluetoothOn:  return "Couldn’t turn on"
        case .bluetoothOff: return "Couldn’t turn off"
        case .wakePaused: return "Paused"
        }
    }
    /// Glyph shown on success, chosen to read as connected vs disconnected.
    var successSymbol: String {
        switch self {
        case .connect:      return "checkmark.circle.fill"
        case .disconnect:   return "minus.circle.fill"
        case .bluetoothOn:  return "checkmark.circle.fill"
        case .bluetoothOff: return "power.circle.fill"
        case .wakePaused: return "exclamationmark.triangle.fill"
        }
    }
    /// Color for the success glyph: green for "on/connected", red for "off/disconnected".
    var successColor: Color {
        switch self {
        case .connect, .bluetoothOn:    return .green
        case .disconnect, .bluetoothOff: return .red
        case .wakePaused: return .orange
        }
    }
}

@MainActor
private final class HUDModel: ObservableObject {
    @Published var symbolName: String = "dot.radiowaves.left.and.right"
    @Published var deviceName: String = ""
    @Published var actionText: String = ""
    @Published var phase: HUDPhase = .inProgress
    @Published var intent: HUDIntent = .connect
}

/// A single slim row: device icon · name + action · trailing status (spinner → colored glyph).
private struct HUDToast: View {
    @ObservedObject var model: HUDModel
    let onHover: (Bool) -> Void

    var body: some View {
        let size = HUDWindow.size(for: model.intent)
        HStack(spacing: 10) {
            Group {
                if model.intent == .wakePaused {
                    AutoConnectBlockIcon()
                } else {
                    Image(systemName: model.symbolName)
                        .font(.system(size: 18, weight: .regular))
                }
            }
            .foregroundStyle(.primary)
            .frame(width: 22)
            .accessibilityHidden(true)

            Text(model.deviceName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(model.intent == .wakePaused ? 2 : 1)
                .truncationMode(.tail)
                .layoutPriority(1)
                // Center the visible letters of the two-line warning against the icon.
                .offset(y: model.intent == .wakePaused ? -1 : 0)

            Spacer(minLength: 6)

            if model.intent != .wakePaused { Text(model.actionText)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()               // status word keeps its full width, never clipped
                .layoutPriority(2)
            }

            trailingStatus
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .combine)
        .onHover(perform: onHover)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: model.phase)
    }

    @ViewBuilder
    private var trailingStatus: some View {
        switch model.phase {
        case .inProgress:
            ProgressView().controlSize(.small)
        case .success, .failure:
            // White inner glyph on a colored disc (palette rendering).
            Image(systemName: statusSymbol)
                .font(.system(size: 18, weight: .bold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, statusColor)
                .transition(.scale.combined(with: .opacity))
        }
    }

    private var statusSymbol: String {
        switch model.phase {
        case .failure:    return "exclamationmark.circle.fill"
        case .success:    return model.intent.successSymbol
        case .inProgress: return ""
        }
    }

    private var statusColor: Color {
        model.phase == .failure ? .red : model.intent.successColor
    }
}
