import Combine
import Foundation

/// Tracks Bluetooth actions for quiet updates and holds off App Nap until they settle.
@MainActor
final class Activity {
    static let bluetooth = Activity()
    let didBecomeIdle = PassthroughSubject<Void, Never>()
    private var count = 0
    var isRunning: Bool { count != 0 }

    func begin(_ reason: String) -> () -> Void {
        let token = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: reason)
        count += 1
        return { [self] in
            ProcessInfo.processInfo.endActivity(token)
            count -= 1
            if count == 0 { didBecomeIdle.send() }
        }
    }
}
