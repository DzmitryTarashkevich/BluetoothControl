import AppKit
import Testing
@testable import BluetoothControl

@MainActor
struct OverlayScrollerTests {
    @Test func usesOverlayScrollerForContainingScrollView() async {
        let scrollView = NSScrollView()
        scrollView.scrollerStyle = .legacy
        let content = NSView()
        scrollView.documentView = content
        let probe = OverlayScrollerProbe()
        content.addSubview(probe)
        await Task.yield()
        #expect(scrollView.scrollerStyle == .overlay)
        scrollView.scrollerStyle = .legacy
        NotificationCenter.default.post(name: NSNotification.Name("NSPreferredScrollerStyleDidChangeNotification"), object: nil)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(scrollView.scrollerStyle == .overlay)
    }
}
