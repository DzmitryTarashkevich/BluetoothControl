import AppKit
import Sparkle

/// Keeps Sparkle's standard UI and carries relaunch consent through download.
@MainActor
final class UpdateUserDriver: SPUStandardUserDriver {
    private var acceptedRelaunch = false

    override func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        acceptedRelaunch = false
        var offerIncludesRelaunch = false
        super.showUpdateFound(with: item, state: state) { [weak self] choice in
            self?.acceptedRelaunch = choice == .install && offerIncludesRelaunch
            reply(choice)
        }

        // A prepared update already has Sparkle's Install and Relaunch button.
        if !item.isInformationOnlyUpdate, state.stage != .installing {
            offerIncludesRelaunch = labelInstallAndRelaunch()
        }
    }

    override func showReadyToInstallAndRelaunch() async -> SPUUserUpdateChoice {
        guard acceptedRelaunch else { return await super.showReadyToInstallAndRelaunch() }
        acceptedRelaunch = false
        return .install
    }

    override func dismissUpdateInstallation() {
        acceptedRelaunch = false
        super.dismissUpdateInstallation()
    }

    private func labelInstallAndRelaunch() -> Bool {
        // Sparkle has no title hook. If this dialog changes, retain the second
        // confirmation unless the first button explicitly promises a relaunch.
        let bundle = Bundle(for: SPUStandardUserDriver.self)
        let install = bundle.localizedString(forKey: "Install Update", value: "Install Update", table: "Sparkle")
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "SUUpdateAlert" }),
              let content = window.contentView,
              let button = installButton(in: content, titled: install) else { return false }
        button.title = bundle.localizedString(
            forKey: "Install and Relaunch", value: "Install and Relaunch", table: "Sparkle")
        return true
    }

    private func installButton(in view: NSView, titled title: String) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        for subview in view.subviews {
            if let button = installButton(in: subview, titled: title) { return button }
        }
        return nil
    }
}
