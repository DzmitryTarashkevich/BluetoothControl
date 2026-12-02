import Combine
import UserNotifications

/// Keeps the app's notification choice separate from macOS authorization.
@MainActor
final class NotificationAccess {
    enum Status: Equatable { case unknown, notDetermined, denied, allowed }

    let status = CurrentValueSubject<Status, Never>(.unknown)
    private let readStatus: () async -> Status
    private let requestAuthorization: () async -> Void
    private var pendingRequest: Task<Bool, Never>?
    private var revision = 0

    init(readStatus: @escaping () async -> Status, requestAuthorization: @escaping () async -> Void) {
        self.readStatus = readStatus
        self.requestAuthorization = requestAuthorization
    }

    convenience init(center: UNUserNotificationCenter) {
        self.init(readStatus: {
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined: return .notDetermined
            case .denied: return .denied
            case .authorized, .provisional: return .allowed
            @unknown default: return .unknown
            }
        }, requestAuthorization: {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
            catch { log.error("Notification authorization failed: \(error.localizedDescription, privacy: .private)") }
        })
    }

    func refresh() async {
        if let pendingRequest { _ = await pendingRequest.value; return }
        revision += 1
        let currentRevision = revision
        let current = await readStatus()
        guard currentRevision == revision else { return }
        status.send(current)
    }

    /// Ask only in response to an enabled feature or its first notification.
    func requestIfNeeded() async -> Bool {
        if let pendingRequest { return await pendingRequest.value }
        revision += 1
        let task = Task { @MainActor in
            var current = await readStatus()
            if current == .notDetermined {
                await requestAuthorization()
                current = await readStatus()
            }
            status.send(current)
            return current == .allowed
        }
        pendingRequest = task
        let allowed = await task.value
        pendingRequest = nil
        return allowed
    }
}
