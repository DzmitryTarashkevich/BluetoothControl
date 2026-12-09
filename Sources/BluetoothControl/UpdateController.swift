import Combine
import Foundation
import Sparkle

@MainActor
final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    struct Preferences: Equatable {
        let automaticallyChecks: Bool
        let automaticallyInstalls: Bool
        let allowsAutomaticInstallation: Bool
        let canCheck: Bool
    }

    @Published private(set) var preferences: Preferences?
    @Published private(set) var updateAvailable = false
    private var hasScheduledUpdate = false {
        didSet { refreshUpdateAvailability() }
    }
    private var controller: SPUStandardUpdaterController?
    private let installation = UpdateInstallation(activity: Activity.bluetooth)
    private var observations: Set<AnyCancellable> = []

    func start() {
        // Local builds with no release feed or key run without an updater.
        guard controller == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }

        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self,
                                                      userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        Publishers.Merge4(
            updater.publisher(for: \.automaticallyChecksForUpdates),
            updater.publisher(for: \.automaticallyDownloadsUpdates),
            updater.publisher(for: \.allowsAutomaticUpdates),
            updater.publisher(for: \.canCheckForUpdates)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.refreshPreferences()
            self?.installation.installIfIdle()
        }
        .store(in: &observations)
        Activity.bluetooth.didBecomeIdle
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.installation.installIfIdle() }
            .store(in: &observations)
        controller.startUpdater()
        refreshPreferences()
    }

    private func refreshPreferences() {
        guard let updater = controller?.updater else { return }
        let latest = Preferences(automaticallyChecks: updater.automaticallyChecksForUpdates,
                                 automaticallyInstalls: updater.automaticallyDownloadsUpdates,
                                 allowsAutomaticInstallation: updater.allowsAutomaticUpdates,
                                 canCheck: updater.canCheckForUpdates)
        if preferences != latest { preferences = latest }
        refreshUpdateAvailability()
    }

    private func refreshUpdateAvailability() {
        let visible = hasScheduledUpdate && preferences?.automaticallyChecks == true
        if updateAvailable != visible { updateAvailable = visible }
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
        refreshPreferences()
    }

    func setAutomaticInstallation(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
        refreshPreferences()
    }

    func checkForUpdates() { controller?.checkForUpdates(nil) }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        guard !item.isMajorUpgrade, updater.automaticallyChecksForUpdates,
              updater.automaticallyDownloadsUpdates else { return false }
        hasScheduledUpdate = false
        installation.schedule(isAllowed: { [weak updater] in
            guard let updater else { return false }
            return updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
        }, install: install)
        // Sparkle must finish registering the install-on-quit session before we ask it to relaunch.
        DispatchQueue.main.async { [weak self] in self?.installation.installIfIdle() }
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        installation.cancel()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        hasScheduledUpdate = false
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice != .dismiss { hasScheduledUpdate = false }
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        // The menu action brings Sparkle's pending dialog to the front.
        DispatchQueue.main.async { [weak self] in self?.hasScheduledUpdate = true }
    }
}
