import AppKit
import Combine
import Foundation

/// Observes system wake. After wake, devices auto-reconnect and our connect
/// notification registration may have been missed, so we re-arm and re-sweep.
@MainActor
final class WakeObserver {
    /// Emits ~1s after wake (post-wake Bluetooth is flaky if acted on immediately).
    let wakes = PassthroughSubject<Void, Never>()
    let sleeps = PassthroughSubject<Void, Never>()
    let immediateWakes = PassthroughSubject<Void, Never>()

    private var observer: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?

    func start() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleeps.send() }
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.immediateWakes.send() }
            log.info("System woke; re-arming after delay")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self?.wakes.send()
            }
        }
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
    }
}
