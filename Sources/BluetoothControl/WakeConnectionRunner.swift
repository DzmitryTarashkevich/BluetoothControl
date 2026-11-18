import Foundation

/// Each device has its own child task; cancellation propagates from the wake operation.
enum WakeConnectionRunner {
    static func run(_ addresses: Set<String>, operation: @escaping @MainActor @Sendable (String) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for address in addresses.sorted() {
                group.addTask {
                    guard !Task.isCancelled else { return }
                    await operation(address)
                }
            }
        }
    }
}
