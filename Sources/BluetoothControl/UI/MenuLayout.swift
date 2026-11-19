import SwiftUI

/// Single source of truth for the menu's horizontal rhythm, so content in the header,
/// the device list, and the footer all line up on the same left/right edge.
///
/// EVERY section pads its content by `contentInset` — so the header title, each device
/// row's chip, and the footer all begin on the same vertical line. The device row's
/// rounded hover "pill" is a SEPARATE background inset by only `pillInset`; it extends a
/// little outside the content and hugs it, but does NOT move where the content sits.
enum MenuLayout {
    /// Where content (header title, row chip, footer "Quit") begins, measured from the
    /// popover edge. One number drives all three sections.
    static let contentInset: CGFloat = 14

    /// How far the device-row hover pill is inset from the popover edge. Set to half of
    /// `contentInset` so the gap (window edge → pill) equals the gap (pill → chip), the
    /// balanced inset the system menu uses for its hover highlight.
    static let pillInset: CGFloat = contentInset / 2

    /// Cap on the panel height. The menu grows to fit its content up to this; a longer
    /// device list scrolls. The cap is enforced in AppKit (`resizePanelToContent`), so the
    /// SwiftUI content keeps reporting its true height and short lists size snugly.
    static let maxPanelHeight: CGFloat = 460

    /// Panel width, matching the system Bluetooth menu (308pt outer → 280pt content with
    /// the 14pt inset on each side). Single source for both the SwiftUI frame and the
    /// AppKit panel sizing/positioning fallbacks.
    static let panelWidth: CGFloat = 308

    /// Header and footer row heights, measured from the system Bluetooth menu. Set as
    /// explicit row heights (not padding) so each row is exactly this tall and centres its
    /// content, regardless of the intrinsic height of the toggle/text/glyphs inside.
    static let headerHeight: CGFloat = 42
    static let footerHeight: CGFloat = 34
}

extension View {
    /// Standard horizontal inset for any top-level menu row (header, device row, footer).
    /// Use this everywhere instead of a raw `.padding(.horizontal, …)` so all sections
    /// share one alignment edge by construction — change it in one place, not three.
    func menuRowInset() -> some View {
        padding(.horizontal, MenuLayout.contentInset)
    }

    /// A shared highlight for a menu row, outside its content line.
    func menuRowHighlight(_ active: Bool) -> some View {
        background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : Color.clear)
                .padding(.horizontal, MenuLayout.pillInset)
        }
    }
}
