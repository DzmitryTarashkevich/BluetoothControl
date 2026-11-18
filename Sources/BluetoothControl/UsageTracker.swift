import Foundation

/// Remembers when each device was last connected/used, so the list can show the
/// most-recently-used devices on top. Keyed by normalized address, in UserDefaults.
@MainActor
final class UsageTracker {
    private let defaults: UserDefaults
    private let key = "lastUsed"
    private var lastUsed: [String: Double]   // address -> epoch seconds

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.lastUsed = (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:]
    }

    func markUsed(_ address: String, at date: Date = Date()) {
        lastUsed[normalizeAddress(address)] = date.timeIntervalSince1970
        defaults.set(lastUsed, forKey: key)
    }

    /// Last-used time for sorting; distant past if never seen.
    func lastUsed(_ address: String) -> Double {
        lastUsed[normalizeAddress(address)] ?? 0
    }
}
