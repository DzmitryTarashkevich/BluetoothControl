# Icons

The app already uses custom assets; no new generation is needed to build it.

- `Resources/AppIconArtwork.png` is the 1024px source for the app icon.
  `Resources/AppIcon.icns` is the bundled Finder and Launchpad icon.
- `Resources/trayArtwork.png` is the source for the menu bar icon. Its runtime
  representations are `Resources/trayTemplate.png`, `@2x`, and `@3x`.
- `Resources/btSettingsTemplate*.png` are the footer button templates.

## Design constraints

Template PNGs must be black silhouettes on transparent backgrounds, cropped to the glyph,
centered and aspect-preserving. Keep 1x/2x/3x representations: they occupy the same logical
slot at different display densities, not three separate icons. Runtime uses template
rendering for light/dark appearance; the tray is 17pt high. Footer images are fitted
into a 14 × 14pt frame within an 18pt-wide alignment slot. Check the visible artwork
at that size in both appearances; the PNG canvas size alone does not determine it.

## Updating assets

Regenerate the relevant representations in `Resources/`; for app artwork, use the square
`Resources/AppIconArtwork.png` source to create a complete macOS iconset before converting with `iconutil` to
`Resources/AppIcon.icns`. Preserve the original artwork. `build.sh` copies these assets
and rebuilds/reinstalls/relaunches the app; validate appearance in Finder, the menu bar,
and the panel at the actual display scale. Missing tray assets fall back to an SF Symbol.
