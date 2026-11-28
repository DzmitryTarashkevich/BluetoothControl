import Foundation

/// One batched probe at a time, with connection-scoped values and negative backoff.
struct BatteryProbeCache {
    private struct Reading { let info: BatteryInfo; let at: Date }
    private struct Retry { let misses: Int; let due: Date }
    private var sessions: [String: UUID] = [:]
    private var readings: [String: Reading] = [:]
    private var retries: [String: Retry] = [:]
    private var pending: [String: UUID]?
    private var lastStarted: Date = .distantPast

    mutating func reconcile(connected: Set<String>) {
        sessions = sessions.filter { connected.contains($0.key) }
        readings = readings.filter { connected.contains($0.key) }
        retries = retries.filter { connected.contains($0.key) }
        for address in connected where sessions[address] == nil { sessions[address] = UUID() }
    }

    mutating func disconnect(_ address: String) {
        sessions[address] = nil
        readings[address] = nil
        retries[address] = nil
    }

    func level(for address: String, at now: Date) -> BatteryInfo? {
        guard let reading = readings[address], now.timeIntervalSince(reading.at) < 30 else { return nil }
        return reading.info
    }

    mutating func beginIfNeeded(address: String, at now: Date) -> Bool {
        guard sessions[address] != nil, pending == nil,
              now.timeIntervalSince(lastStarted) >= 3,
              needsReading(address, at: now) else { return false }
        pending = sessions
        lastStarted = now
        return true
    }

    mutating func finish(levels: [String: BatteryInfo]?, at now: Date) {
        guard let queried = pending else { return }
        pending = nil
        // A helper failure does not tell us which devices supply battery data.
        guard let levels else { return }
        for (address, generation) in queried where sessions[address] == generation {
            if let info = levels[address], !info.isEmpty {
                readings[address] = Reading(info: info, at: now)
                retries[address] = nil
            } else if needsReading(address, at: lastStarted) {
                let misses = min((retries[address]?.misses ?? 0) + 1, 4)
                let delays: [TimeInterval] = [4, 15, 60, 300]
                retries[address] = Retry(misses: misses, due: now.addingTimeInterval(delays[misses - 1]))
            }
        }
    }

    private func needsReading(_ address: String, at now: Date) -> Bool {
        (retries[address]?.due ?? .distantPast) <= now && level(for: address, at: now) == nil
    }
}
