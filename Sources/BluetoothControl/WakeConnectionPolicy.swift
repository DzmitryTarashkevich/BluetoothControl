import Foundation

/// Tracks which sleep a pending connection request belongs to.
enum WakeConnectionCycle {
    case idle
    case asleep(Set<String>)
    case settling(Set<String>)

    mutating func sleep(connected: @autoclosure () -> Set<String>) {
        // Repeated sleep notifications must keep the original pre-sleep connections.
        if case .asleep = self { return }
        self = .asleep(connected())
    }

    @discardableResult
    mutating func wake() -> Set<String>? {
        guard case .asleep(let connected) = self else { return nil }
        self = .settling(connected)
        return connected
    }

    mutating func cancelPending() {
        if case .settling = self { self = .idle }
    }

    mutating func takePending() -> Set<String>? {
        guard case .settling(let connected) = self else { return nil }
        self = .idle
        return connected
    }
}

/// Combines the two wake options and applies the effective auto-connect rule.
enum WakeConnectionPolicy {
    static func targets(selected: Set<String>, beforeSleep: Set<String>, blocked: Set<String>,
                        restore: Bool, always: Bool, globalManualOnly: Bool = false,
                        allowManualOnly: Bool = false) -> Set<String> {
        let targets = (restore ? beforeSleep : []).union(always ? selected : [])
        if allowManualOnly { return targets }
        return globalManualOnly ? [] : targets.subtracting(blocked)
    }
}
