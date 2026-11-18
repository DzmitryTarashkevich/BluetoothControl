/// Holds Sparkle's quiet install request until Bluetooth work settles.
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

    func installIfIdle() {
        guard !activity.isRunning, let pending, pending.isAllowed() else { return }
        self.pending = nil
        pending.install()
    }

    func cancel() { pending = nil }
}
