import AppKit
import SwiftUI

/// Keep SwiftUI's scroll/section drawing inside the selected AppKit tab's surface.
@MainActor
final class SettingsContentHost<Content: View>: NSHostingController<Content> {
    override init(rootView: Content) {
        super.init(rootView: rootView)
        // The window owns its viewport. Propagating SwiftUI preferred/minimum sizes
        // back to AppKit fights screen bounds and can produce a constraint-update loop.
        sizingOptions = []
        (view as? NSHostingView<Content>)?.sizingOptions = []
        view.clipsToBounds = true
    }

    @objc required dynamic init?(coder: NSCoder) { nil }
}

enum SettingsWindowLayout {
    /// Screen and window rectangles are in points, independently of Retina scale.
    static func fittedFrame(_ frame: NSRect, visible: NSRect) -> NSRect {
        guard visible.width > 0, visible.height > 0 else { return frame }
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        return NSRect(x: max(visible.minX, min(frame.minX, visible.maxX - width)),
                      y: max(visible.minY, min(frame.minY, visible.maxY - height)),
                      width: width, height: height)
    }
}
