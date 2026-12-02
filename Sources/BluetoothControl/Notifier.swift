import Combine
import Foundation
import UserNotifications

/// User-facing notifications, including a one-time connect action for blocked devices.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate, AppNotifying {
    let connectOnceRequests = PassthroughSubject<String, Never>()
    let access: NotificationAccess

    private let center: UNUserNotificationCenter?
    private let deliver: (UNNotificationRequest) -> Void
    private var isEnabled: () -> Bool = { true }
    private let blockedCategory = "BLOCKED_DEVICE"
    private let connectOnceAction = "CONNECT_ONCE"

    override init() {
        let center = UNUserNotificationCenter.current()
        self.center = center
        access = NotificationAccess(center: center)
        deliver = { center.add($0) }
        super.init()
    }

    init(access: NotificationAccess, deliver: @escaping (UNNotificationRequest) -> Void) {
        center = nil
        self.access = access
        self.deliver = deliver
        super.init()
    }

    func setUp(isEnabled: @escaping () -> Bool) {
        self.isEnabled = isEnabled
        guard let center else { return }
        center.delegate = self
        let once = UNNotificationAction(identifier: connectOnceAction, title: "Connect once", options: [])
        let category = UNNotificationCategory(identifier: blockedCategory,
                                              actions: [once],
                                              intentIdentifiers: [],
                                              options: [])
        center.setNotificationCategories([category])
        Task { await access.refresh() }
    }

    func notifyBlocked(address: String, name: String, enabled: Bool) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "Auto-connect blocked"
        content.body = "\(name) was disconnected."
        content.categoryIdentifier = blockedCategory
        content.userInfo = ["address": normalizeAddress(address)]
        post(content)
    }

    func notifyStorm(name: String, enabled: Bool) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(name) keeps reconnecting"
        content.body = "Disconnect retries paused. Allow auto-connect or unpair it."
        post(content)
    }

    private func post(_ content: UNMutableNotificationContent) {
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content, trigger: nil)
        Task { @MainActor [weak self] in
            guard let self, self.isEnabled(), await self.access.requestIfNeeded(), self.isEnabled() else { return }
            self.deliver(request)
        }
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
