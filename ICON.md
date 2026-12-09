# Icons

The app already uses custom assets; no new generation is needed to build it.

- `Resources/AppIconArtwork.png` is the 1024px source for the app icon.
  `Resources/AppIcon.icns` is the bundled Finder and Launchpad icon.
- `Resources/trayArtwork.png` is the source for the menu bar artwork. The hand is cropped
  into `Resources/trayHand.png` and drawn directly from that high-resolution source;
  `trayTemplate.png`, `@2x`, and `@3x` provide the complete fallback artwork. AppKit
  draws the Bluetooth glyph using `NSImage.bluetoothTemplateName`.
- `Resources/btSettingsTemplate*.png` are fallbacks for the footer button.

## Design constraints

Template PNGs must be black silhouettes on transparent backgrounds, cropped to the glyph,
centered and aspect-preserving. Keep 1x/2x/3x representations: they occupy the same logical
slot at different display densities, not three separate icons. Runtime uses template
rendering for light/dark appearance; the tray is 17pt high. Footer images are fitted
into a 14 × 14pt frame within an 18pt-wide alignment slot. Check the visible artwork
at that size in both appearances; the PNG canvas size alone does not determine it.
When a menu-bar icon changes, update the README's light and dark status examples,
feature icons and menu screenshots in the same change. Export status examples from
the app artwork, then run the README icon checks in `docs/BUILD.md` and visually
review the rendered README. The app icon is maintained separately.
For the menu-bar artwork, export representations at its 17pt drawing height
(17, 34 and 51 pixels high) to avoid an extra resampling step on screen. Preserve
the aspect ratio and check the combined icon against the system icon at display scale.
Draw the hand, update arrow and upper indicators directly into the final image at their
display size. When the arrow replaces the hand, keep the same reference bounds for the
upper indicators and leave the Bluetooth glyph and canvas dimensions in place. The
entire image belongs to one menu button so its artwork cannot intercept clicks.

## Updating assets

Regenerate the relevant representations in `Resources/`; for app artwork, use the square
`Resources/AppIconArtwork.png` source to create a complete macOS iconset before converting with `iconutil` to
`Resources/AppIcon.icns`. Preserve the original artwork. `build.sh` copies these assets
and rebuilds/reinstalls/relaunches the app; validate appearance in Finder, the menu bar,
and the panel at the actual display scale. Missing tray assets fall back to an SF Symbol.
