import Foundation

/// Persistent set of device addresses whose auto-connect is blocked.
/// Keyed by normalized address, stored in UserDefaults.
@MainActor
final class Blocklist {
    private let defaults: UserDefaults
    private let key = "blockedAddresses"
    private(set) var blocked: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: key) ?? []
        var set = Set(stored.map(normalizeAddress))
        // Test hook: BTGATE_PREBLOCK=addr1,addr2 pre-populates the blocklist at launch
        // so the detect-and-disconnect path can be exercised without UI clicks.
        if let pre = ProcessInfo.processInfo.environment["BTGATE_PREBLOCK"] {
            for addr in pre.split(separator: ",") {
                set.insert(normalizeAddress(String(addr)))
            }
        }
        self.blocked = set
    }

    func isBlocked(_ address: String) -> Bool {
        blocked.contains(normalizeAddress(address))
    }

    func setBlocked(_ shouldBlock: Bool, address: String) {
        let key = normalizeAddress(address)
        if shouldBlock { blocked.insert(key) } else { blocked.remove(key) }
        persist()
    }

    private func persist() {
        defaults.set(Array(blocked), forKey: key)
    }
}
