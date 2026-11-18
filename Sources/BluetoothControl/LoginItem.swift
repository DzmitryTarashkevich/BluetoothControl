import Foundation
import ServiceManagement

/// Launch-at-login via SMAppService (macOS 13+). The app registers itself; no
/// separate helper bundle. Requires the app to run from a stable signed location
/// (e.g. /Applications) for the login item to persist correctly.
@MainActor
enum LoginItem {
    enum Status: Equatable {
        case enabled, disabled, requiresApproval, unavailable
    }

    static var status: Status {
        switch SMAppService.mainApp.status {
        case .enabled:          return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered:    return .disabled
        case .notFound:         return .unavailable
        @unknown default:       return .disabled
        }
    }

    /// Returns an error message to show, or nil on success.
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            logEvent(Log.core, "Login item \(enabled ? "registered" : "unregistered"); status=\(status)")
            return nil
        } catch {
            logEvent(Log.core, "Login item toggle failed: \(error.localizedDescription)")
            return error.localizedDescription
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
