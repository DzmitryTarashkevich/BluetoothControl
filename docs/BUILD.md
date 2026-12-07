# Build and release Bluetooth Control

Start here to build or test the app from source. The release steps are for maintainers.
For installation from a ZIP, see the [README](../README.md). For app behavior, see the
[product specification](../SPEC.md).

## Build and install

Requires macOS 14+ and the Command Line Tools with Swift 6 or later. Xcode is optional.

```sh
NO_INSTALL=1 sh build.sh  # Build without replacing your installed app
sh build.sh               # Build, install in /Applications, and relaunch
```

Local builds are not notarized. See [verification](../VERIFY.md) to test changes in the installed app.

With installation enabled, the script verifies the replacement before switching bundles
and restores the previous app if installation verification fails. Keep the recovery copy in
`.build/install-backups/` until you verify the running app.

### Local signing and Bluetooth permission

Use the same Developer ID Application identity for local builds and public releases.
Find its SHA-1 fingerprint with `security find-identity -v -p codesigning` and save it
in the ignored `.signing-identity` file. Keep the certificate and private key in the
login keychain, with a password-protected `.p12` backup. When restoring on another Mac,
import the `.p12` into the login keychain. If **Developer ID - G2** is missing, import
[Apple's `DeveloperIDG2CA.cer`](https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer)
into the same keychain with the default trust settings. Confirm the restored identity
appears in `security find-identity -v -p codesigning`.
`SIGN_IDENTITY` overrides the file. Without an identity the script uses ad-hoc signing,
which may prompt for Bluetooth access again after a rebuild. A change of signing identity
may also require granting Bluetooth access again.

A self-signed identity works for local and distributed builds. Without an Apple Team ID,
the build disables library validation so it can load the bundled Sparkle framework.
Developer ID releases keep library validation enabled.

## Test and verify

Use the [verification checklist](../VERIFY.md) for the installed app and Bluetooth hardware.
The automated tests cover connection policy, shortcuts, settings, device classification, and more.

### Unit tests with Command Line Tools

On Command Line Tools 6.4, use the installed macOS 26.5 SDK with the Testing framework
and macro plugin paths below. This works around framework and plugin discovery issues in
the test runner. The separate scratch directory keeps these builds apart from regular builds.
`BTGATE_LOGFILE` keeps simulated Bluetooth events out of the running app's diagnostic log.
Run from an active macOS desktop. The pop-up tests wait for real AppKit animations
and can fail if the display goes to sleep. `caffeinate -di` keeps the display awake
while the tests run. Run the full suite with `--no-parallel`: its window and animation
tests share the desktop and can interfere with one another.

```sh
BTGATE_LOGFILE="$PWD/.build/native-tests/events.log" \
  SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk caffeinate -di swift test \
  --no-parallel --build-system native --scratch-path .build/native-tests \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xswiftc -load-plugin-library \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
```

If the macOS 27 SDK cannot find `SwiftUIMacros`, use the 26.5 SDK for app builds too:

```sh
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk sh build.sh
```

SwiftPM marks `--build-system native` as deprecated. Recheck these workarounds when
updating the toolchain.

### Bluetooth scenarios without hardware

The integration tests assemble the app through the same `AppDelegate` initializer
used at launch, with isolated settings, the shared test Bluetooth controller, test
power and notification services, and a manual clock. Append a filter to the test
command above to run a single scenario:

- `--filter ConnectOnceIntegrationTests` checks the device state used by the menu
  and the native button's tray presentation after **Connect once**.
- `--filter WakeIntegrationTests` posts simulated sleep and wake notifications. It
  checks that global blocking preserves an eligible connection made before the
  delayed wake check, blocks other devices, and applies again after that connection ends.

The manual checks in [VERIFY.md](../VERIFY.md) cover macOS notification delivery,
system sleep, and physical Bluetooth behavior.

### Future CI (not a release blocker)

Add a macOS 26 hosted job for the build and a deterministic, display-independent test
subset. Pin third-party actions to verified commit SHAs. Validate Swift Testing and the
selected Xcode/SDK on the first hosted run; keep AppKit animation, real Bluetooth and
hardware checks in their appropriate desktop or physical-device environments. Until that
job has actually passed, continue running the documented local tests before releases.

### README icon alignment

Use `align="absmiddle"` for small inline images in the README, including headings.
Export the light and dark PNGs from the same transparent icon mask. Use the existing
README palette, sRGB `#666666` for light mode and `#CCCCCC` for dark mode. Run these commands from
the repository root on macOS:

```sh
swift scripts/align-readme-icons.swift --write
swift scripts/align-readme-icons.swift --check
```

The script checks the palette in both modes. With `--write`, it also aligns the
visible pixels while keeping the PNG size and color profile. Compare the rendered
icons with adjacent icons at README size in both themes to check stroke weight
and perceived contrast.

For the menu-bar status examples, align the visible Bluetooth glyphs to the
idle icon in each theme; the changing status indicator must not shift the glyph.
Vertical alignment is calculated for the whole group to keep the glyphs level.
To check or correct just this horizontal alignment, run the same script with
`--check-status` or `--write-status`. It checks for clipping before moving pixels.

## Release

Each released version has a GitHub Release with a universal Mac app ZIP, release notes,
and a SHA-256 checksum. Public releases use Developer ID and Apple notarization. The
initial self-signed public prereleases may still require **Open Anyway** on first launch.
`release.sh` stages the ZIP in `dist/` and prints its checksum. See
[release verification](../VERIFY.md#sparkle-release-verification)
for checks on the final archive and the first download on a clean Mac or VM.
Apple documents the [notarization requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
and [how to test a distribution archive](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).

Set `VERSION` to override the marketing version. The script otherwise reads the `VERSION`
file or `Resources/Info.plist`, in that order. Use one to three numeric components.
Set `BUILD_NUMBER` explicitly for every release. Private previews and public releases are
separate series: start the public 0.1.0 prerelease with build 1, then increase the build
number above the previous public feed entry for every subsequent public release, including
the eventual 1.0.0 release.
The README links to GitHub's prerelease list so the newest prerelease appears first without
changing the link for every version. When the first stable release is published, switch the
README links to `/releases/latest`.

### Private preview

Until the repository goes public, maintain one GitHub prerelease as a downloadable example.
For every push that updates GitHub's `main`, choose the next versioned RC tag and update the
README release links in the same update. Build the exact commit being pushed with
`release.sh` and use a build number higher than the preceding preview. Use the pinned local
signing identity for the self-signed channel and keep the ZIP and SHA-256 file with the release.

```sh
: "${next_build:?Set next_build above the build number of the preceding preview}"
RELEASE_CHANNEL=self-signed RELEASE_PRIVATE_PREVIEW=1 \
  SIGN_IDENTITY="$(cat release-signing-fingerprint)" BUILD_NUMBER="$next_build" sh release.sh
```

`release.sh` checks signatures, Hardened Runtime, entitlements, the SDK and both
architectures before packaging and again in the extracted ZIP. Tag the pushed commit and
publish the preview. Confirm that the release tag points to that commit and the uploaded ZIP's
SHA-256 matches the local archive, then delete superseded GitHub prereleases. Keep the old Git
tags for source history. End this workflow when preparing the first public release.
Before making the repository public, remove the private preview releases and their RC
tags from GitHub; the first public prerelease is 0.1.0, build 1. Keep required local history
for recovery. Preview builds have no update feed and require manual replacement.

### Public releases

Sparkle signs releases using the `bluetooth-control` account in the release Mac's
login keychain. Keep an encrypted backup of the private key and use the same key and
feed address across releases so existing installations can verify updates.

A development build on another Mac needs no release keys. On a new release Mac,
run `NO_INSTALL=1 sh build.sh` to fetch Sparkle's tools. Restore the backup once with
Sparkle's `generate_keys --account bluetooth-control -f PRIVATE_KEY_FILE` and confirm that
`generate_keys --account bluetooth-control -p` matches `SUPublicEDKey` in the current
published app's `Contents/Info.plist`. When restoring from a password manager, the
pinned tool also accepts `/dev/stdin` as the import path. Feed it from a hidden
prompt to keep the key out of shell history and files.
See [Sparkle's key setup guide](https://sparkle-project.org/documentation/#3-segue-for-security-concerns).

Back up the app's code signing identity separately. To distribute from a new Mac, also
restore the release certificate and its private key.

For Developer ID releases, use the identity in `.signing-identity` and store notarization
credentials on the release Mac:

```sh
xcrun notarytool store-credentials "macOS-Notary"
```

The self-signed channel uses the pinned identity in `release-signing-fingerprint` and
does not submit to Apple.

Set `release_tag` to the tag for this release and `appcast_url` to the permanent HTTPS
feed URL. Use the versioned GitHub asset URL for the ZIP so older feed entries keep
pointing to their own builds.
Check the latest published GitHub Release and appcast before choosing the version and
build number.

```sh
: "${release_tag:?Set release_tag to the GitHub release tag}"
: "${appcast_url:?Set appcast_url to the public update feed URL}"
: "${next_build:?Set next_build to 1 for the first public release, or above the latest public build}"
sparkle_bin=.build/artifacts/sparkle/Sparkle/bin
sparkle_public_key="$("$sparkle_bin/generate_keys" --account bluetooth-control -p)" || exit 1
RELEASE_CHANNEL=developer-id \
SIGN_IDENTITY="$(cat .signing-identity)" \
NOTARY_PROFILE=macOS-Notary \
BUILD_NUMBER="$next_build" \
APPCAST_URL="$appcast_url" \
SPARKLE_PUBLIC_KEY="$sparkle_public_key" \
UPDATE_DOWNLOAD_URL_PREFIX="https://github.com/DzmitryTarashkevich/BluetoothControl/releases/download/$release_tag/" \
RELEASE_NOTES='/path/to/release-notes.md' \
sh release.sh
```

For any public release, including a GitHub prerelease:

1. For releases after the first, save the current published feed in `dist/appcast.xml`
   or pass its path as `PREVIOUS_APPCAST`. Use a `BUILD_NUMBER` above the latest entry.
   Set `MINIMUM_AUTOUPDATE_VERSION` to the first build number of a significant new series.
   Later releases inherit that threshold from the previous feed.
2. Run `release.sh` as shown above. It verifies the extracted archive, signs the final ZIP
   for Sparkle, and writes `dist/appcast.xml` with embedded release notes. For Developer ID,
   set `RELEASE_CHANNEL=developer-id`, the Developer ID `SIGN_IDENTITY` and `NOTARY_PROFILE`;
   the script also checks timestamps and the notary log and attaches the ticket.
3. Verify the final archive. In `dist/`, run `shasum -a 256` on the ZIP and save its
   output in a `.zip.sha256` file. Publish the release with both files and the release
   notes. Choose **This is a pre-release** while distributing the app as a prerelease.
   Verify that the uploaded ZIP downloads publicly and matches the checksum.
4. Commit the generated `dist/appcast.xml` as `appcast.xml` on `gh-pages` and push the
   branch. Verify the feed served at `APPCAST_URL` has a valid Sparkle signature,
   offers the intended build, and points to the verified ZIP. Public prereleases are
   included in the Sparkle feed while the app is distributed as a prerelease.

Use a new version and build number when changing a published archive. When withdrawing
a release, publish the signed feed without the old entry before deleting the old asset.
To also remove the withdrawn version from GitHub's Tags page, delete its remote Git tag.

Before switching existing users from self-signed to Developer ID, test that exact upgrade
with the same Sparkle key and feed; do not assume the signing transition succeeds.

## Troubleshoot with logs

Quit the running app through its menu before relaunching with test settings. Set
`TEST_DEVICE_ADDRESS` to the address of a paired test device to exercise auto-connect blocking.
The test setting adds that device to the blocklist for the run. Editing the blocklist during
the run can save the test entry along with your rules.

```sh
open "/Applications/Bluetooth Control.app" \
  --env BTGATE_LOGFILE="$PWD/.build/btgate.log" \
  --env BTGATE_PREBLOCK="$TEST_DEVICE_ADDRESS"
tail -F .build/btgate.log
```

Power on the device so it tries to connect automatically, then watch the log print
`CONNECT event …` → `BLOCK (connect event) … disconnecting` → `DISCONNECT ok`. Without
`BTGATE_LOGFILE` the same events go to `~/Library/Logs/Bluetooth Control/events-v2.log`.
For the system side of an incident (did the device reconnect, when did it drop):

```sh
log show --last 1d --style compact --predicate 'subsystem == "io.github.dzmitrytarashkevich.bluetoothcontrol"'
log show --last 1d --style compact --predicate 'process == "bluetoothd" AND eventMessage CONTAINS "<AA:BB:CC:DD:EE:FF>" AND eventMessage CONTAINS "ACL"'
```

## Source map

| Area | Start here |
| --- | --- |
| App lifecycle and wiring | [main.swift](../Sources/BluetoothControl/main.swift), [AppDelegate.swift](../Sources/BluetoothControl/AppDelegate.swift) |
| Menu, settings and action pop-ups | [UI](../Sources/BluetoothControl/UI), [TrayIcon.swift](../Sources/BluetoothControl/TrayIcon.swift), [SettingsWindowController.swift](../Sources/BluetoothControl/SettingsWindowController.swift) |
| Connecting, blocking and wake | [BluetoothController.swift](../Sources/BluetoothControl/BluetoothController.swift), [ConnectEventCoordinator.swift](../Sources/BluetoothControl/ConnectEventCoordinator.swift), [WakeConnectionRunner.swift](../Sources/BluetoothControl/WakeConnectionRunner.swift), [SleepBluetoothCoordinator.swift](../Sources/BluetoothControl/SleepBluetoothCoordinator.swift) |
| Battery readings and the helper process | [BatteryReader.swift](../Sources/BluetoothControl/BatteryReader.swift), [BLEBatteryReader.swift](../Sources/BluetoothControl/BLEBatteryReader.swift), [BatteryProbe](../Sources/BatteryProbe) |
| Updates and diagnostics | [UpdateController.swift](../Sources/BluetoothControl/UpdateController.swift), [Diagnostics.swift](../Sources/BluetoothControl/Diagnostics.swift) |
| Assets, tests and packaging | [Resources](../Resources), [icon guide](../ICON.md), [tests](../Tests/BluetoothControlTests), [build.sh](../build.sh), [release.sh](../release.sh) |
