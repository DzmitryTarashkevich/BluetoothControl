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

enum BluetoothDisconnectResult: Equatable {
    case disconnected, failed, cancelled
}

// The controller supplies the native request and its fresh state check per attempt.
@MainActor
func retryDisconnect(attempts: Int, shouldContinue: () -> Bool,
                     attempt: (Int) async -> BluetoothConnectionState) async -> BluetoothDisconnectResult {
    for index in 0..<attempts {
        guard !Task.isCancelled, shouldContinue() else { return .cancelled }
        let state = await attempt(index + 1)
        guard !Task.isCancelled else { return .cancelled }
        switch state {
        case .disconnected: return .disconnected
        case .unknown: return .failed
        case .connected: continue
        }
    }
    return .failed
}
