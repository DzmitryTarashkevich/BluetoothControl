import AppKit
import SwiftUI

/// A native macOS "System Settings"-style tabbed window body: an `NSTabViewController`
/// in `.toolbar` mode renders each tab as a large icon-over-label toolbar item across
/// the title bar (the look used by System Settings and Mac Mouse Fix). SwiftUI's own
/// `TabView` only offers the compact, icon-less pill style on macOS, so we host each
/// SwiftUI tab in an `NSHostingController` and let AppKit draw the chrome.
@MainActor
final class SettingsTabController: NSTabViewController {
    private let appState: AppState
    private let updates: UpdateController

    init(appState: AppState, updates: UpdateController) {
        self.appState = appState
        self.updates = updates
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tabStyle = .toolbar

        // NSTabViewController propagates the selected child VC's title to the window. Our
        // child controllers have no title, so on every tab switch the window reverted to
        // "Untitled". Disable propagation and own the title ourselves (it flows to the
        // window via NSViewController.title → NSWindow.title).
        canPropagateSelectedChildViewControllerTitle = false
        title = "Bluetooth Control Settings"

        addTab(title: "General", symbol: "gearshape",
               view: GeneralTab(state: appState, settings: appState.settings, updates: updates))
        addTab(title: "Sleep & Wake", symbol: "moon.zzz",
               view: SleepWakeTab(state: appState, settings: appState.settings))
        addTab(title: "Shortcuts", symbol: "keyboard",
               view: ShortcutsTab(state: appState, settings: appState.settings))
    }

    private func addTab<V: View>(title: String, symbol: String, view: V) {
        let host = SettingsContentHost(rootView: view)
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        addTabViewItem(item)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        // Belt-and-suspenders: re-assert the stable title after every switch.
        title = "Bluetooth Control Settings"
    }
}
