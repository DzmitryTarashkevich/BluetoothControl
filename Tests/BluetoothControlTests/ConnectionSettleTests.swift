import Foundation
import Testing
@testable import BluetoothControl

@MainActor
struct ConnectionSettleTests {
    @Test func waitsForDelayedConnectedState() async {
        var reads = 0
        let connected = await waitForConnectionState(interval: .milliseconds(1), attempts: 4) {
            reads += 1
            return reads >= 3
        }
        #expect(connected)
    }

    @Test func givesUpWhenStateDoesNotConnect() async {
        let connected = await waitForConnectionState(interval: .milliseconds(1), attempts: 2) { false }
        #expect(!connected)
    }

    @Test func cancellationStopsWaiting() async {
        let task = Task { @MainActor in
            await waitForConnectionState(interval: .seconds(10), attempts: 4) { false }
        }
        await Task.yield()
        task.cancel()
        #expect(await task.value == false)
    }

    @Test func forcedDisconnectStopsRetryingWhenTheRuleChanges() async {
        var attempts = 0
        let result = await retryDisconnect(attempts: 3, shouldContinue: { attempts == 0 }) { _ in
            attempts += 1
            return .connected
        }

        #expect(attempts == 1)
        #expect(result == .cancelled)
    }

    @Test func aCancelledDisconnectNeverIssuesAnotherRequest() async {
        let task = Task { @MainActor in
            var attempts = 0
            let result = await retryDisconnect(attempts: 3, shouldContinue: { true }) { _ in
                attempts += 1
                withUnsafeCurrentTask { $0?.cancel() }
                return .connected
            }
            return (attempts, result)
        }

        let (attempts, result) = await task.value
        #expect(attempts == 1)
        #expect(result == .cancelled)
    }
}
