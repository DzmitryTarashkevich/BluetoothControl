/// Holds Sparkle's install request until Bluetooth work settles.
@MainActor
final class UpdateInstallation {
    private let activity: Activity
    private var pending: (isAllowed: () -> Bool, install: () -> Void)?

    init(activity: Activity) {
        self.activity = activity
    }

    func schedule(isAllowed: @escaping () -> Bool, install: @escaping () -> Void) {
        pending = (isAllowed, install)
    }

    func postponeIfBusy(_ install: @escaping () -> Void) -> Bool {
        guard activity.isRunning else { return false }
        schedule(isAllowed: { true }, install: install)
        return true
    }

    func installIfIdle() {
        guard !activity.isRunning, let pending, pending.isAllowed() else { return }
        self.pending = nil
        pending.install()
    }

    func cancel() { pending = nil }
}
