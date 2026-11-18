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
    var allowanceRemaining: TimeInterval? = nil  // seconds left on a standing allow window
    var battery: BatteryInfo? = nil              // connected devices only, when reported

    /// SF Symbol matching what macOS shows for this device class in its own menus.
    /// Falls back to a name-based guess when the Class-of-Device was uninformative
    /// (BLE devices and Macs report CoD 0/0, so the class alone can't classify them).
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

/// Coarse device category derived from the Bluetooth Class of Device (CoD) fields,
/// mapped to the closest SF Symbol so each row gets the same kind of glyph the
/// system Bluetooth menu uses (headphones, keyboard, mouse, …).
enum DeviceKind {
    case headphones, speaker, keyboard, mouse, gamepad
    case phone, computer, watch, display, printer, unknown

    static func fromHID(usagePage: Int, usage: Int) -> DeviceKind {
        guard usagePage == 1 else { return .unknown }
        switch usage {
        case 2: return .mouse
        case 6: return .keyboard
        case 4, 5: return .gamepad
        default: return .unknown
        }
    }

    var symbolName: String {
        switch self {
        case .headphones: return "headphones"
        case .speaker:    return "hifispeaker"
        case .keyboard:   return "keyboard.fill"
        case .mouse:      return "magicmouse"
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
            let kbd = (minor & 0x10) != 0
            let ptr = (minor & 0x20) != 0
            if kbd && ptr { return .keyboard }           // combo → keyboard glyph
            if kbd        { return .keyboard }
            if ptr {
                // Pointing-device sub-type lives in the low nibble.
                switch minor & 0x0F {
                case 0x05: return .gamepad               // digitizer/gamepad-ish
                default:   return .mouse
                }
            }
            return .unknown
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

    /// Last-resort classification from the device name, for BLE devices / Macs whose
    /// Class-of-Device is 0/0. Keyword match on a lowercased name; order matters
    /// (most specific first).
    static func guessFromName(_ name: String) -> DeviceKind {
        let n = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }

        if has("airpods", "headphone", "headset", "buds", "wh-", "wf-", "earbud") { return .headphones }
        if has("speaker", "soundbar", "powerconf", "homepod") { return .speaker }
        if has("keyboard", "k380", "keychron", "magic keyboard") { return .keyboard }
        if has("mouse", "trackpad", "mx ", "magic mouse") { return .mouse }
        if has("controller", "gamepad", "dualsense", "dualshock", "xbox", "joy-con") { return .gamepad }
        if has("macbook", "imac", "mac mini", "mac studio", "mac pro") { return .computer }
        if has("iphone") { return .phone }
        if has("watch") { return .watch }
        if has("ipad") { return .display }
        return .unknown
    }
}
