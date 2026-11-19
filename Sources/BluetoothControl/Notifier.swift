import Combine
import Foundation
import UserNotifications

/// User-facing notifications, including a one-time connect action for blocked devices.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate, BlockNotifying {
    let connectOnceRequests = PassthroughSubject<String, Never>()

    private let center = UNUserNotificationCenter.current()
    private let blockedCategory = "BLOCKED_DEVICE"
    private let connectOnceAction = "CONNECT_ONCE"

    func setUp() {
        center.delegate = self
        let once = UNNotificationAction(identifier: connectOnceAction, title: "Connect once", options: [])
        let category = UNNotificationCategory(identifier: blockedCategory,
                                              actions: [once],
                                              intentIdentifiers: [],
                                              options: [])
        center.setNotificationCategories([category])
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            if !granted { log.notice("Notification permission not granted; banners suppressed by the system") }
        }
    }

    func notifyBlocked(address: String, name: String, enabled: Bool) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "Blocked auto-connect"
        content.body = "\(name) tried to auto-connect."
        content.categoryIdentifier = blockedCategory
        content.userInfo = ["address": normalizeAddress(address)]
        post(content)
    }

    func notifyStorm(name: String, enabled: Bool) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(name) keeps reconnecting"
        content.body = "Pausing briefly, then disconnecting it again. Consider unpairing it, or allow it."
        post(content)
    }

    private func post(_ content: UNMutableNotificationContent) {
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content, trigger: nil)
        center.add(request)
    }

    // MARK: - Delegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let actionID = response.actionIdentifier
        let address = response.notification.request.content.userInfo["address"] as? String
        await MainActor.run {
            fileLog("NOTIF action=\(actionID) address=\(address ?? "nil")")
            guard actionID == connectOnceAction, let address else { return }
            connectOnceRequests.send(address)
        }
    }

    /// Show notifications even while the app is frontmost.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
