import Foundation

/// Immutable snapshot of a paired device for the UI. Keyed by normalized address.
struct BTDevice: Identifiable, Hashable {
    var id: String { address }
    let address: String      // normalized, lowercase dash-separated — stable key
    let name: String
    var isConnected: Bool
    var isBlocked: Bool      // derived from Blocklist at snapshot time
    var isBusy: Bool         // a connect/disconnect is in progress
    var kind: DeviceKind = .unknown
    var battery: BatteryInfo? = nil              // connected devices only, when reported

    /// Symbol for the resolved device kind, with a name-based fallback for unknown devices.
    var symbolName: String {
        kind == .unknown ? DeviceKind.guessFromName(name).symbolName : kind.symbolName
    }
}

/// Battery levels (0–100) as reported by the device. Single-battery devices fill `single`;
/// AirPods-style devices fill `left`/`right`/`case`.
struct BatteryInfo: Hashable {
    var single: Int?
    var left: Int?
    var right: Int?
    var `case`: Int?

    static let lowThreshold = 20

    var isEmpty: Bool { single == nil && left == nil && right == nil && `case` == nil }

    /// Lowest level of the parts that are in use (the case is excluded: a low case
    /// doesn't affect listening).
    var lowest: Int? { [single, left, right].compactMap { $0 }.min() }

    var isLow: Bool { (lowest ?? 100) <= Self.lowThreshold }

    var summary: String {
        if let single { return "\(single)%" }
        var parts: [String] = []
        if let left { parts.append("L \(left)%") }
        if let right { parts.append("R \(right)%") }
        if let c = `case` { parts.append("Case \(c)%") }
        return parts.joined(separator: " · ")
    }

    static func symbolName(for level: Int) -> String {
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default:    return "battery.100percent"
        }
    }
}

/// Device category inferred from Bluetooth and HID metadata and mapped to an SF Symbol.
enum DeviceKind {
    case headphones, speaker, keyboard, mouse, trackpad, digitizer, penDigitizer, gamepad
    case phone, computer, watch, display, printer, unknown

    static func fromHID(usagePage: Int, usage: Int) -> DeviceKind {
        switch (usagePage, usage) {
        case (0x01, 0x02): return .mouse
        case (0x01, 0x06): return .keyboard
        case (0x01, 0x04), (0x01, 0x05): return .gamepad
        case (0x0D, 0x02), (0x0D, 0x03): return .penDigitizer // Pen, Light Pen
        case (0x0D, 0x05): return .trackpad
        default: return .unknown
        }
    }

    /// A touchpad can be part of a gamepad, keyboard, or pen tablet.
    static func preferredHIDKind(_ first: DeviceKind, _ second: DeviceKind) -> DeviceKind {
        [.gamepad, .keyboard, .penDigitizer, .trackpad, .mouse]
            .first { $0 == first || $0 == second } ?? .unknown
    }

    /// Keep a specific Bluetooth class. For an ambiguous pointer, try HID and then the
    /// advertised name before falling back to the generic device class or the HID mouse role.
    func refined(withHID hid: @autoclosure () -> DeviceKind, advertisedName: String?) -> DeviceKind {
        guard self == .unknown || self == .digitizer || self == .mouse else { return self }
        let hidKind = hid()
        switch hidKind {
        case .gamepad, .keyboard, .trackpad, .penDigitizer: return hidKind
        default: break
        }
        if let advertisedName {
            let namedKind = DeviceKind.guessFromName(advertisedName)
            switch namedKind {
            case .keyboard, .gamepad, .trackpad: return namedKind
            default: break
            }
        }
        return self == .unknown ? hidKind : self
    }

    var symbolName: String {
        switch self {
        case .headphones: return "headphones"
        case .speaker:    return "hifispeaker"
        case .keyboard:   return "keyboard.fill"
        case .mouse:      return "magicmouse"
        case .trackpad:   return "rectangle.and.hand.point.up.left"
        case .digitizer:  return "cursorarrow"
        case .penDigitizer: return "pencil.tip"
        case .gamepad:    return "gamecontroller"
        case .phone:      return "iphone"
        case .computer:   return "laptopcomputer"
        case .watch:      return "applewatch"
        case .display:    return "display"
        case .printer:    return "printer"
        case .unknown:    return "dot.radiowaves.left.and.right"
        }
    }

    /// Map from Bluetooth Class-of-Device major/minor fields.
    /// Major device classes and the Audio/Video + Peripheral minor classes are from
    /// the Bluetooth Assigned Numbers spec (Baseband). We only branch on the cases
    /// that matter for the kinds of devices people pair with a Mac.
    static func from(major: Int, minor: Int) -> DeviceKind {
        switch major {
        case 0x01:  // Computer
            return .computer
        case 0x02:  // Phone
            return .phone
        case 0x04:  // Audio/Video
            switch minor {
            case 0x01, 0x02, 0x06: return .headphones   // headset, hands-free, headphones
            case 0x05:             return .speaker       // loudspeaker
            default:               return .headphones    // car audio, HiFi, etc. → audio glyph
            }
        case 0x05:  // Peripheral — minor's high bits select keyboard/pointing.
            // The low nibble identifies the subtype independently of the pointing flag.
            let subtype = minor & 0x0F
            switch subtype {
            case 0x01, 0x02: return .gamepad // Joystick, Gamepad
            case 0x07: return .penDigitizer  // Digital Pen
            default: break
            }
            if (minor & 0x10) != 0 { return .keyboard } // includes keyboard/pointing combos
            if subtype == 0x05 { return .digitizer }
            return (minor & 0x20) != 0 ? .mouse : .unknown
        case 0x09:  // Wearable
            return .watch
        case 0x06:  // Imaging (printer/display)
            if (minor & 0x80) != 0 { return .printer }
            if (minor & 0x10) != 0 { return .display }
            return .unknown
        default:
            return .unknown
        }
    }

    /// Name-based fallback for ambiguous or missing device metadata. Check specific
    /// keywords before broad product-line guesses.
    static func guessFromName(_ name: String) -> DeviceKind {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }

        if has("airpods", "headphone", "headset", "buds", "wh-", "wf-", "earbud") { return .headphones }
        if has("speaker", "soundbar", "powerconf", "homepod") { return .speaker }
        if has("keyboard", "k380", "keychron", "magic keyboard") { return .keyboard }
        if has("mouse") { return .mouse }
        if has("controller", "gamepad", "dualsense", "dualshock", "xbox", "joy-con") { return .gamepad }
        if has("trackpad", "touchpad", "track pad", "touch pad") { return .trackpad }
        if has("mx ") { return .mouse }
        if has("macbook", "imac", "mac mini", "mac studio", "mac pro") { return .computer }
        if has("iphone") { return .phone }
        if has("watch") { return .watch }
        if has("ipad") { return .display }
        return .unknown
    }
}
