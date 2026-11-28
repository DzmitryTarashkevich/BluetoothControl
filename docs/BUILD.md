# Build and release Bluetooth Control

The [README](../README.md) is the starting point for new users. Keep the build and
release instructions here, and document application behavior in the
[product specification](../SPEC.md).

## Build and install

Targets macOS 14+. To build, install the Command Line Tools with Swift 6 or later.
Xcode.app is optional. Local builds are not notarized.

```sh
NO_INSTALL=1 sh build.sh  # build and sign a local bundle
sh build.sh        # build, sign, install to /Applications and relaunch
```

Use `NO_INSTALL=1` to stage a bundle while keeping your existing installation running.
To verify code changes in the installed app, use `sh build.sh` to replace the copy in
`/Applications` and relaunch it, then verify the affected behavior.

A checkout without local configuration defaults to ad-hoc signing. With ad-hoc signing,
macOS may ask for Bluetooth permission again after a rebuild. To retain a stable signing
identity across local rebuilds, put the SHA-1 hash of an existing code-signing identity in the ignored
`.signing-identity` file. Find it with `security find-identity -v -p codesigning`.
The identity and its private key must remain in the keychain; keep a secure backup. An
explicit `SIGN_IDENTITY` environment variable takes precedence, including `-` for ad-hoc
signing. Changing identities may require granting Bluetooth access again. A self-signed
certificate is suitable for local use but does not notarize the app.
Builds signed without an Apple Team ID allow loading the bundled Sparkle framework
without library validation. The Developer ID release keeps library validation enabled.

## Release

Release policy: each released version has a GitHub Release with a ready-made universal
Mac app ZIP, release notes and checksums. Selected intermediate versions may be marked
as prereleases. All public builds, starting with the first GitHub release, require
Developer ID Application signing and Apple notarization. Verify the signature and attached
notarization ticket on the app extracted from the final ZIP. Before the first release, test
a browser download and first launch under standard Gatekeeper settings on a clean Mac or VM.
Self-signed certificates can be used for local builds and private test archives.

`release.sh` stages a universal ZIP in `dist/` and prints its SHA-256 checksum.

### Private preview

Until the repository goes public, maintain one GitHub prerelease as a downloadable example.
For every push that updates GitHub's `main`, choose the next versioned RC tag and update the
README release links in the same update. Build the exact commit being pushed with
`release.sh` and use a build number higher than the preceding preview. Use the pinned local
signing identity for the self-signed channel and keep the ZIP and SHA-256 file with the release.

```sh
next_build=62                    # Set this above the preceding preview's build number.
RELEASE_CHANNEL=self-signed RELEASE_PRERELEASE=1 \
  SIGN_IDENTITY="$(cat release-signing-fingerprint)" BUILD_NUMBER="$next_build" sh release.sh
```

`release.sh` checks the bundle signature and both architectures. Tag the pushed commit and
publish the preview. Confirm that the release tag points to that commit and the uploaded ZIP's
SHA-256 matches the local archive, then delete superseded GitHub prereleases. Keep the old Git
tags for source history. End this workflow when preparing the first public release.

### Public releases

For a public release, activate Apple Developer Program membership and issue a
Developer ID Application certificate. Create a separate Sparkle EdDSA key before the
first release. After `swift package resolve`, use the Sparkle tools bundled with the
pinned SwiftPM dependency. Run `generate_keys --account bluetooth-control` from
`.build/artifacts/sparkle/Sparkle/bin/`, and back up that key separately from Developer ID.
Use the same account, public key, and feed address across releases.

```sh
xcrun notarytool store-credentials "BluetoothControl-Notary" # one-time setup
SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' \
NOTARY_PROFILE='BluetoothControl-Notary' \
APPCAST_URL='https://dzmitrytarashkevich.github.io/BluetoothControl/appcast.xml' \
SPARKLE_PUBLIC_KEY="$(.build/artifacts/sparkle/Sparkle/bin/generate_keys --account bluetooth-control -p)" \
UPDATE_DOWNLOAD_URL_PREFIX='https://github.com/DzmitryTarashkevich/BluetoothControl/releases/download/v1.0/' \
RELEASE_NOTES='/path/to/release-notes.md' \
sh release.sh
```

For a stable release, the script staples the notarization ticket, then signs the final
ZIP for Sparkle and writes the signed feed to `dist/appcast.xml` with the release notes
embedded. Upload the ZIP to its versioned GitHub Release first, then publish the generated
feed on GitHub Pages at `APPCAST_URL`. Start subsequent releases from the current
published appcast. Save it in `dist/appcast.xml` or pass its path with `PREVIOUS_APPCAST`.
The release build number must be higher than the latest build in the feed. Set
`MINIMUM_AUTOUPDATE_VERSION` to the first build number of a significant new series.
Subsequent runs inherit that threshold from the previous appcast. For a prerelease,
set `RELEASE_PRERELEASE=1` to build a notarized archive without adding it to the stable feed.

Builds take the marketing version from the `VERSION` environment override, then a `VERSION`
file, then `Resources/Info.plist`. Only one to three numeric components are accepted.
Git metadata supplies the build number when `BUILD_NUMBER` is unset. Local installation verifies a prepared replacement
before switching bundles, restores the old bundle on verification failure, and retains a
recovery copy under `.build/install-backups/` until visible verification succeeds.

## Verify

See [VERIFY.md](../VERIFY.md) for the end-to-end checklist. For a quick manual test you can launch
with an event log and a pre-blocked device. Set `TEST_DEVICE_ADDRESS` to a paired test device's Bluetooth address:

```sh
open "/Applications/Bluetooth Control.app" \
  --env BTGATE_LOGFILE="$PWD/.build/btgate.log" \
  --env BTGATE_PREBLOCK="$TEST_DEVICE_ADDRESS"
tail -f .build/btgate.log
```

Then power on / connect that device and watch the log print
`CONNECT event …` → `BLOCK (connect event) … disconnecting` → `DISCONNECT ok`. Without
`BTGATE_LOGFILE` the same events go to `~/Library/Logs/Bluetooth Control/events-v2.log`.
For the system side of an incident (did the device reconnect, when did it drop):

```sh
log show --last 1d --style compact --predicate 'subsystem == "io.github.dzmitrytarashkevich.bluetoothcontrol"'
log show --last 1d --style compact --predicate 'process == "bluetoothd" AND eventMessage CONTAINS "<AA:BB:CC:DD:EE:FF>" AND eventMessage CONTAINS "ACL"'
```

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
while the tests run.

```sh
BTGATE_LOGFILE="$PWD/.build/native-tests/events.log" \
  SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk caffeinate -di swift test \
  --build-system native --scratch-path .build/native-tests \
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

## Structure

```
Sources/BluetoothControl/
  main.swift                     AppKit entry point (LSUIElement agent)
  AppDelegate.swift              Wiring, status item + dropdown panel, hotkeys, App Nap, wake
  BluetoothController.swift      IOBluetooth: enumerate, observe, disconnect-with-retry
  BluetoothPowerController.swift Private IOBluetooth power control + CoreBluetooth state events
  ConnectEventCoordinator.swift  Policy: manual-vs-auto, permitted sessions, rechecks, sweeps,
                                 storm backoff
  BatteryReader.swift            Battery levels (IOBluetooth properties, IORegistry HID fallback)
  TrayIcon.swift                 Menu-bar icon states (template artwork + SF Symbol badges)
  Diagnostics.swift              Export diagnostics / reveal event log
  Blocklist.swift                Blocked address set in UserDefaults
  Settings.swift                 Persisted settings (notify, hotkeys, per-device combos)
  Notifier.swift                 Block and reconnect-storm notifications, Connect once action
  HotKeyCenter.swift             Global Carbon hotkeys (no Accessibility permission)
  LoginItem.swift                Launch at login (SMAppService)
  ActivityToken.swift            App Nap opt-out scoped to a disconnect/connect
  Dependencies.swift             Protocols (BluetoothControlling, BlockNotifying, AppClock)
  WakeObserver.swift             Re-arm after sleep
  UsageTracker.swift             Last-used timestamps (MRU hotkey + sorting)
  DeviceModel.swift              BTDevice value type (UI snapshot)
  Support.swift                  Loggers, persistent event log, normalizeAddress()
  SettingsWindowController.swift Reusable Settings NSWindow
  SettingsTabController.swift    System-Settings-style toolbar tabs
  UI/                            SwiftUI menu + settings (AppState, MenuContentView,
                                 DeviceRow, SettingsView, HUDCoordinator, HUDWindow,
                                 HotKeyRecorderView, MenuLayout)
Resources/                       Info.plist (LSUIElement, NSBluetoothAlwaysUsageDescription),
                                 entitlements, AppIcon.icns, tray template PNGs
Tests/BluetoothControlTests/      swift-testing unit tests (policy, hotkeys, settings)
build.sh                         Build SPM → sign .app bundle → install → relaunch
```

## Toolchain notes

- With the Command Line Tools 6.4 + macOS 27 SDK, SwiftUI macros fail to expand
  (`SwiftUIMacros` plugin missing). Build against the 26.5 SDK instead:
  `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk sh build.sh`.
