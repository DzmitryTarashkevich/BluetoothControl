import AppKit
import Combine
import Foundation

/// Observes system wake. After wake, devices auto-reconnect and our connect
/// notification registration may have been missed, so we re-arm and re-sweep.
@MainActor
final class WakeObserver {
    /// Gives Bluetooth one second to settle before checking and connecting devices.
    let settledWakes = PassthroughSubject<Void, Never>()
    let sleeps = PassthroughSubject<Void, Never>()
    let immediateWakes = PassthroughSubject<Void, Never>()

    private let notificationCenter: NotificationCenter
    private let clock: AppClock
    private var observer: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var pendingWake: AnyCancellable?

    init(notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         clock: AppClock = SystemClock()) {
        self.notificationCenter = notificationCenter
        self.clock = clock
    }

    func start() {
        sleepObserver = notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingWake = nil
                self.sleeps.send()
            }
        }
        observer = notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pendingWake == nil else { return }
                self.immediateWakes.send()
                log.info("System woke; re-arming after delay")
                self.pendingWake = self.clock.schedule(after: 1) { [weak self] in
                    self?.pendingWake = nil
                    self?.settledWakes.send()
                }
            }
        }
    }

    func stop() {
        pendingWake = nil
        if let observer {
            notificationCenter.removeObserver(observer)
        }
        observer = nil
        if let sleepObserver { notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
    }
}
