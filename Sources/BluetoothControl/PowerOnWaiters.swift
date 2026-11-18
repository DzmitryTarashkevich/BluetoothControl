import Foundation

/// Caller cancellation/deadlines are local; an adapter state event settles all callers.
@MainActor
final class PowerOnWaiters {
    private var continuations: [UUID: CheckedContinuation<Bool, Never>] = [:]

    func wait(timeout: Duration) async -> Bool {
        guard !Task.isCancelled else { return false }
        let id = UUID()
        let deadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) }
            catch { return }
            self?.resolve(id, poweredOn: false)
        }
        defer { deadline.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                continuations[id] = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, poweredOn: false) }
        }
    }

    private func resolve(_ id: UUID, poweredOn: Bool) {
        continuations.removeValue(forKey: id)?.resume(returning: poweredOn)
    }

    func resolveAll(poweredOn: Bool) {
        let waiting = continuations.values
        continuations.removeAll()
        for continuation in waiting { continuation.resume(returning: poweredOn) }
    }
}
