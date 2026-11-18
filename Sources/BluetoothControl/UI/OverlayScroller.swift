import AppKit
import SwiftUI

/// Keep the device list's scroller over its content, even when macOS changes its preference.
final class OverlayScrollerProbe: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        NotificationCenter.default.addObserver(self, selector: #selector(preferenceChanged),
            name: NSNotification.Name("NSPreferredScrollerStyleDidChangeNotification"), object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        applyStyle()
        scheduleStyleUpdate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleStyleUpdate()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @objc private func preferenceChanged() { scheduleStyleUpdate() }

    private func scheduleStyleUpdate() {
        DispatchQueue.main.async { [weak self] in self?.applyStyle() }
    }

    private func applyStyle() {
        var ancestor = superview
        while let view = ancestor {
            if let scrollView = view as? NSScrollView {
                scrollView.scrollerStyle = .overlay
                return
            }
            ancestor = view.superview
        }
    }
}

struct OverlayScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> OverlayScrollerProbe { OverlayScrollerProbe() }
    func updateNSView(_ view: OverlayScrollerProbe, context: Context) {}
}
