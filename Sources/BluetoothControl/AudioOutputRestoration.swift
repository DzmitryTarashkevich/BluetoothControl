import Combine
import Foundation

struct AudioOutput: Equatable {
    let uid: String
    let bluetoothAddress: String?

    /// Core Audio documents UIDs as opaque. Match only the address-shaped Bluetooth
    /// UIDs we can identify, since a name or model match could select the wrong device.
    static func bluetoothAddress(for uid: String, isBluetooth: Bool) -> String? {
        guard isBluetooth else { return nil }
        let address = normalizeAddress(uid.hasSuffix(":output") ? String(uid.dropLast(7)) : uid)
        let octets = address.split(separator: "-", omittingEmptySubsequences: false)
        guard octets.count == 6, octets.allSatisfy({ octet in
            octet.utf8.count == 2 && octet.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }) else { return nil }
        return address
    }
}

@MainActor
protocol AudioOutputRouting {
    var output: AudioOutput? { get }
    func observeOutputChanges(_ changed: @escaping @MainActor () -> Void) -> AnyCancellable?
    func restoreOutput(_ uid: String, replacing currentUID: String) -> Bool
}

/// Correlates a confirmed block with an observed takeover of the default audio output.
@MainActor
final class AudioOutputRestoration {
    private struct Selection {
        let output: AudioOutput?
        let time: TimeInterval
        var blockedAt: TimeInterval?
    }

    private let routing: AudioOutputRouting
    private let clock: AppClock
    private let settleDelay: TimeInterval = 0.3
    private let fallbackWindow: TimeInterval = 2
    // A takeover can last through the 30-second disconnect budget and link teardown.
    private let maximumTakeoverAge: TimeInterval = 35
    private var observation: AnyCancellable?
    private var settleCheck: AnyCancellable?
    private var selections: [Selection] = []

    init(routing: AudioOutputRouting, clock: AppClock) {
        self.routing = routing
        self.clock = clock
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            guard observation == nil else { return }
            observation = routing.observeOutputChanges { [weak self] in
                guard let self, self.observation != nil else { return }
                self.recordOutput()
                self.restoreIfReady()
            }
            if observation != nil { recordOutput() }
        } else {
            observation = nil
            reset()
        }
    }

    func reset() {
        settleCheck = nil
        selections.removeAll()
        if observation != nil { recordOutput() }
    }

    func confirmedBlock(address: String) {
        guard observation != nil else { return }
        recordOutput()
        let address = normalizeAddress(address)
        let now = clock.elapsed
        guard let index = selections.lastIndex(where: { $0.output?.bluetoothAddress == address }),
              index > 0, selections[index - 1].output != nil, selections[index].blockedAt == nil,
              now - selections[index].time <= maximumTakeoverAge else { return }
        selections[index].blockedAt = now
        settleCheck = clock.schedule(after: settleDelay) { [weak self] in
            guard let self else { return }
            self.settleCheck = nil
            self.recordOutput()
            self.restoreIfReady()
        }
    }

    private func recordOutput() {
        let output = routing.output
        guard selections.isEmpty || selections.last?.output != output else { return }
        selections.append(Selection(output: output, time: clock.elapsed))
        // The takeover may include a brief gap before macOS selects its fallback.
        if selections.count > 4 { selections.removeFirst() }
    }

    private func restoreIfReady() {
        guard settleCheck == nil,
              let index = selections.lastIndex(where: { $0.blockedAt != nil }), index > 0,
              let blockedAt = selections[index].blockedAt, clock.elapsed - blockedAt <= fallbackWindow,
              let address = selections[index].output?.bluetoothAddress else { return }
        let after = selections.suffix(from: index + 1)
        guard let first = after.first, first.time >= blockedAt - fallbackWindow,
              after.count == 1 || (after.count == 2 && first.output == nil),
              let fallback = after.last?.output else { return }

        // If two confirmed blocks overlap, return to the output before both takeovers.
        var previousIndex = index - 1
        while previousIndex > 0, let earlierBlock = selections[previousIndex].blockedAt,
              abs(earlierBlock - blockedAt) <= fallbackWindow {
            previousIndex -= 1
        }
        let previous = selections[previousIndex].output
        // Consume this takeover even if the previous output is gone or Core Audio declines.
        selections.removeFirst(index + 1)
        guard let previous, fallback.uid != previous.uid, fallback.bluetoothAddress != address else { return }
        let requested = routing.restoreOutput(previous.uid, replacing: fallback.uid)
        logEvent(Log.policy, "AUDIO previous output restore \(requested ? "requested" : "skipped") — [\(diagnosticDeviceID(address))]")
    }
}
