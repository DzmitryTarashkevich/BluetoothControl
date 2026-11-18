import Foundation

/// Two independent sources of wake connections; manual-only always takes precedence.
enum WakeConnectionPolicy {
    static func targets(selected: Set<String>, beforeSleep: Set<String>, blocked: Set<String>,
                        restore: Bool, always: Bool, globalManualOnly: Bool = false,
                        allowManualOnly: Bool = false) -> Set<String> {
        let targets = (restore ? beforeSleep : []).union(always ? selected : [])
        if allowManualOnly { return targets }
        return globalManualOnly ? [] : targets.subtracting(blocked)
    }
}
