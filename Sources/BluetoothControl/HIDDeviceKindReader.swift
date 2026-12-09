import Foundation
import IOKit

/// Look up top-level HID usages by Bluetooth address.
@MainActor
final class HIDDeviceKindReader {
    private var cache: [String: DeviceKind] = [:]
    private var refreshedAt: Date = .distantPast
    private static let defaultsKey = "hidDeviceKinds"
    private let defaults: UserDefaults
    private let refreshInterval: TimeInterval
    private let snapshot: (() -> [String: DeviceKind])?

    init(defaults: UserDefaults = .standard, refreshInterval: TimeInterval = 3,
         snapshot: (() -> [String: DeviceKind])? = nil) {
        self.defaults = defaults
        self.refreshInterval = refreshInterval
        self.snapshot = snapshot
        for (address, value) in defaults.dictionary(forKey: Self.defaultsKey) ?? [:] {
            guard let address = Self.validAddress(address),
                  let name = value as? String,
                  let kind = Self.kind(named: name) else { continue }
            cache[address] = kind
        }
    }

    func kind(for address: String) -> DeviceKind {
        if Date().timeIntervalSince(refreshedAt) >= refreshInterval {
            refreshedAt = Date()
            var changed = false
            for (address, kind) in snapshot?() ?? readDevices() {
                guard let address = Self.validAddress(address), Self.name(for: kind) != nil else { continue }
                // While a device disconnects, a fallback mouse or touchpad service can outlive its main service.
                let previous = cache[address] ?? .unknown
                let isPointingFallback = kind == .mouse || kind == .trackpad
                let observed = isPointingFallback ? DeviceKind.preferredHIDKind(previous, kind) : kind
                if previous != observed {
                    cache[address] = observed
                    changed = true
                }
            }
            if changed { persist() }
        }
        guard let address = Self.validAddress(address) else { return .unknown }
        return cache[address] ?? .unknown
    }

    private func persist() {
        defaults.set(cache.compactMapValues(Self.name(for:)), forKey: Self.defaultsKey)
    }

    private static func validAddress(_ address: String) -> String? {
        let normalized = normalizeAddress(address)
        let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 6, parts.allSatisfy({ part in
            part.utf8.count == 2 && part.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }) else { return nil }
        return normalized
    }

    private static func name(for kind: DeviceKind) -> String? {
        switch kind {
        case .keyboard: return "keyboard"
        case .mouse: return "mouse"
        case .trackpad: return "trackpad"
        case .penDigitizer: return "digitizer" // Existing cache entries come from HID Pen and Light Pen.
        case .gamepad: return "gamepad"
        default: return nil
        }
    }

    private static func kind(named name: String) -> DeviceKind? {
        switch name {
        case "keyboard": return .keyboard
        case "mouse": return .mouse
        case "trackpad": return .trackpad
        case "digitizer": return .penDigitizer
        case "gamepad": return .gamepad
        default: return nil
        }
    }

    private func readDevices() -> [String: DeviceKind] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result: [String: DeviceKind] = [:]
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let rawAddress = value("DeviceAddress") as? String,
                  let address = Self.validAddress(rawAddress) else { continue }
            let page = (value("PrimaryUsagePage") as? NSNumber)?.intValue ?? 0
            let usage = (value("PrimaryUsage") as? NSNumber)?.intValue ?? 0
            var kind = DeviceKind.fromHID(usagePage: page, usage: usage)
            for pair in value("DeviceUsagePairs") as? [[String: NSNumber]] ?? [] {
                guard let page = pair["DeviceUsagePage"], let usage = pair["DeviceUsage"] else { continue }
                let pairKind = DeviceKind.fromHID(usagePage: page.intValue, usage: usage.intValue)
                kind = DeviceKind.preferredHIDKind(kind, pairKind)
            }
            if kind != .unknown {
                result[address] = DeviceKind.preferredHIDKind(result[address] ?? .unknown, kind)
            }
        }
        return result
    }
}
