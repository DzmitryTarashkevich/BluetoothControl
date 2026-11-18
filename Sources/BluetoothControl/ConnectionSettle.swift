import Foundation

/// Give IOBluetooth's link state time to catch up with its successful callback.
@MainActor
func waitForConnectionState(interval: Duration, attempts: Int, isConnected: () -> Bool) async -> Bool {
    guard !Task.isCancelled else { return false }
    if isConnected() { return true }
    for _ in 0..<attempts {
        do { try await Task.sleep(for: interval) } catch { return false }
        guard !Task.isCancelled else { return false }
        if isConnected() { return true }
    }
    return false
}
