import Foundation

/// Owns the current manual operation for each device, including its UI completion.
@MainActor
final class DeviceOperationRunner {
    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
    }
    private var entries: [String: Entry] = [:]
    var onChange: (() -> Void)?

    func isBusy(_ address: String) -> Bool { entries[address] != nil }

    func run(_ address: String, operation: @escaping @MainActor () async -> Void,
             completion: (@MainActor () -> Void)? = nil) {
        entries[address]?.task.cancel()
        let id = UUID()
        let finishActivity = Activity.bluetooth.begin("Changing a Bluetooth device connection")
        let task = Task { [weak self] in
            defer { finishActivity() }
            await operation()
            guard let self, self.entries[address]?.id == id else { return }
            self.entries[address] = nil
            self.onChange?()
            // A synchronous observer may already have started a replacement.
            if self.entries[address] == nil { completion?() }
        }
        entries[address] = Entry(id: id, task: task)
        onChange?()
    }

    func cancelAll() {
        for entry in entries.values { entry.task.cancel() }
    }
}
