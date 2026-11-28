import SwiftUI
import AppKit

/// Bridges "a recorder field is actively capturing" to the rest of the app. While capturing,
/// the global Carbon hotkeys must be suspended so an already-bound combo reaches the field
/// instead of firing its action at the system level. Exactly one field can record at a time
/// (focus is exclusive), so a simple bool is enough.
@MainActor
final class HotKeyRecordingCoordinator: ObservableObject {
    static let shared = HotKeyRecordingCoordinator()

    /// Observed by AppDelegate: suspend global hotkeys while true, restore when false.
    @Published private(set) var isRecording = false

    func setRecording(_ recording: Bool) {
        guard recording != isRecording else { return }
        isRecording = recording
    }
}

/// A hotkey capture field. Click to start recording; press a key combo to save it.
/// Requires ⌘, ⌥ or ⌃ (⇧ alone only on F-keys). Esc cancels; Delete clears the binding.
///
/// `validate` returns the name of an action already using the candidate combo, or nil.
/// The row displays the full conflict underneath the recorder.
struct HotKeyRecorderView: NSViewRepresentable {
    @Binding var combo: KeyCombo?
    var validate: ((KeyCombo) -> String?)? = nil
    var beginOnAppear = false
    var onFocusLost: (() -> Void)? = nil
    var conflict: Binding<String?> = .constant(nil)

    func makeNSView(context: Context) -> RecorderNSView {
        let v = RecorderNSView()
        v.onChange = { [weak v] newCombo in
            self.combo = newCombo
            v?.isRecording = false
            v?.needsDisplay = true
        }
        v.beginOnAppear = beginOnAppear
        return v
    }

    func updateNSView(_ nsView: RecorderNSView, context: Context) {
        nsView.currentCombo = combo
        nsView.validate = validate
        nsView.onFocusLost = onFocusLost
        nsView.onConflictChanged = { conflict.wrappedValue = $0 }
        nsView.needsDisplay = true
    }
}

final class RecorderNSView: NSView {
    var currentCombo: KeyCombo?
    var onChange: ((KeyCombo?) -> Void)?
    var validate: ((KeyCombo) -> String?)?
    var onFocusLost: (() -> Void)?
    var onConflictChanged: ((String?) -> Void)?
    var beginOnAppear = false
    private var windowObserver: NSObjectProtocol?
    private var clickMonitor: Any?

    /// Drives the recording UI AND suspends/restores global hotkeys via the shared
    /// coordinator, so an in-use combo reaches this field instead of firing its action.
    var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            HotKeyRecordingCoordinator.shared.setRecording(isRecording)
        }
    }

    /// Transient error text shown after a rejected combo, cleared on the next interaction.
    private var errorText: String?
    private var conflictText: String? {
        didSet {
            if conflictText != oldValue { onConflictChanged?(conflictText) }
        }
    }

    override var acceptsFirstResponder: Bool { true }
    // Fixed size so every recorder field is the same width regardless of the combo text.
    override var intrinsicContentSize: NSSize { NSSize(width: 120, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        (errorText != nil || conflictText != nil ? NSColor.systemRed : NSColor.separatorColor).setStroke()
        path.stroke()

        let text: String
        let color: NSColor
        if let err = errorText {
            text = err
            color = .systemRed
        } else if isRecording {
            text = "Press keys…"
            color = .secondaryLabelColor
        } else if let c = currentCombo {
            text = c.displayString
            color = .labelColor
        } else {
            text = "Click to record"
            color = .tertiaryLabelColor
        }

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: color,
            .paragraphStyle: style,
        ]
        // Inset so long error text doesn't touch the rounded border.
        let textRect = bounds.insetBy(dx: 6, dy: 0)
        let s = NSAttributedString(string: text, attributes: attrs)
        let h = s.size().height
        s.draw(with: NSRect(x: textRect.minX, y: (bounds.height - h) / 2,
                            width: textRect.width, height: h),
               options: [.usesLineFragmentOrigin])
    }

    override func mouseDown(with event: NSEvent) {
        if !isRecording {
            errorText = nil
            window?.makeFirstResponder(self)
            isRecording = true
            needsDisplay = true
        }
    }

    // Catch the combo at the EARLIEST point. System key-equivalents (⌘, ⌘. ⌘W …) are
    // dispatched via performKeyEquivalent and consumed by the window/menu before keyDown
    // would ever fire — so recording them requires intercepting here. While recording, we
    // swallow the event and record it; otherwise we defer to the normal chain.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else { return super.performKeyEquivalent(with: event) }
        return handle(event)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }
        _ = handle(event)
    }

    /// Process a key event during recording. Returns true if it was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        let code = UInt32(event.keyCode)
        let flags = event.modifierFlags.intersection(KeyCombo.relevantModifiers)

        if code == 53 {   // Esc — cancel
            errorText = nil
            conflictText = nil
            isRecording = false
            needsDisplay = true
            window?.makeFirstResponder(nil)
            return true
        }
        if code == 51 || code == 117 {  // Delete / Forward-delete — clear
            errorText = nil
            conflictText = nil
            onChange?(nil)
            window?.makeFirstResponder(nil)
            return true
        }
        // A bare key isn't a valid global hotkey: ignore it and stay in recording mode.
        guard !flags.isEmpty else { return true }
        let combo = KeyCombo(keyCode: code, modifiers: flags.rawValue)
        guard combo.isValidGlobalShortcut else {
            conflictText = nil
            errorText = "Add ⌘, ⌥ or ⌃"
            NSAccessibility.post(element: self, notification: .valueChanged)
            needsDisplay = true
            return true
        }
        // Reject a combo already bound to another action; show why, keep recording.
        if let conflict = validate?(combo) {
            errorText = nil
            conflictText = "In use: \(conflict)"
            NSAccessibility.post(element: self, notification: .valueChanged)
            needsDisplay = true
            return true
        }
        errorText = nil
        conflictText = nil
        onChange?(combo)
        window?.makeFirstResponder(nil)
        return true
    }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            isRecording = false
            errorText = nil
            conflictText = nil
            needsDisplay = true
        }
        let result = super.resignFirstResponder()
        if result, let onFocusLost { DispatchQueue.main.async { onFocusLost() } }
        return result
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Shortcut" }
    override func accessibilityValue() -> Any? {
        if let error = conflictText ?? errorText { return error }
        if isRecording { return "Recording, press keys" }
        return currentCombo?.displayString ?? "None"
    }
    override func accessibilityHelp() -> String? {
        "Press to record a shortcut. Escape cancels, Delete clears."
    }
    override func accessibilityPerformPress() -> Bool {
        guard !isRecording else { return true }
        errorText = nil
        window?.makeFirstResponder(self)
        isRecording = true
        needsDisplay = true
        return true
    }

    // Safety net: if the field is torn down (or its window closes) while still recording,
    // stop — otherwise the global hotkeys would stay suspended via the coordinator.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver); self.windowObserver = nil }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let window {
            if onFocusLost != nil || beginOnAppear {
                clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                    guard let self, self.isRecording, let onFocusLost = self.onFocusLost else { return event }
                    if event.window !== self.window || !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                        DispatchQueue.main.async { onFocusLost() }
                    }
                    return event
                }
            }
            if beginOnAppear {
                beginOnAppear = false
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self, let window, self.window === window, window.makeFirstResponder(self) else { return }
                    self.isRecording = true
                    self.needsDisplay = true
                }
            }
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isRecording, let onFocusLost = self.onFocusLost else { return }
                    DispatchQueue.main.async { onFocusLost() }
                }
            }
        }
        if window == nil && isRecording {
            conflictText = nil
            isRecording = false
        }
    }
}
