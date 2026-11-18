# Bluetooth Control

A lightweight macOS menu-bar app that keeps Bluetooth devices **paired** but blocks
**auto-connect** for the ones you choose, while manual connection stays available. Built for
the case macOS doesn't support: "keep the headphones paired, but don't let them grab audio
every time they're in range."

> **Control your Bluetooth connections.**

[Downloads and release notes](https://github.com/DzmitryTarashkevich/BluetoothControl/releases) · [Report an issue](https://github.com/DzmitryTarashkevich/BluetoothControl/issues)

## Install

For a public GitHub release, download the ZIP, extract it and move **Bluetooth Control.app**
to **Applications**. Open the app and confirm **Open** if macOS asks. Grant Bluetooth
permission so it can list devices.

## How it works (and the one unavoidable limitation)

macOS exposes **no API** to disable per-device auto-connect. Like ToothFairy, AirBuddy and
blueutil, all an app can do is **detect the connection and immediately drop it**. Bluetooth
Control watches IOBluetooth connect events; when a device with auto-connect blocked connects on its own it
is force-disconnected (with a retry loop — a single `closeConnection()` isn't always enough;
verified on macOS 26.5, where it needed 2 attempts).

Consequence: a device with auto-connect blocked briefly connects, then drops. There's no way to prevent the
initial connection — only to react fast. This is a platform limitation, not a bug.

**Manual connection is always allowed** via the in-app **Connect** action (click a device
row's non-control area); a short grace window keeps the OS from treating it as auto-connect. Connecting a
device with auto-connect blocked from System Settings / Control Center / a button on the headphones is
indistinguishable from auto-connect to the OS, so by default it is **disconnected** — but the
notification offers **Connect once** or **Allow for 1 hour**. The latter grants a temporary
allowance without changing auto-connect blocking settings.

Enabling auto-connect blocking does **not** disconnect an existing connection. Devices connected
when the app starts also stay connected until their first disconnect, including across
sleep/wake.

Enforcement doesn't rely on a single connect notification. Such a connection is a
**permitted session** (connected at launch, connected while allowed, manual connect,
connect inside an allowance) and lasts until the device disconnects. Any other connection
of a device with auto-connect blocked is dropped. A check that can't finish yet is rescheduled: the link
isn't up yet, a duplicate callback, storm cooldown, or a failed disconnect. A 30s periodic
sweep, plus sweeps after wake and 3s after Bluetooth powers on, catches missed
notifications. Every sweep leaves permitted sessions alone.

## Features

- Per-device **auto-connect blocking** toggle (a `hand.tap` icon; persisted across launches).
- Auto-disconnect of a device with auto-connect blocked the moment it auto-connects.
- Click the row's name, device glyph or shortcut badge to connect/disconnect (not its auto-connect blocking
  or pause controls); a spinner replaces its device glyph while busy.
  Hover or keyboard focus reveals row actions over the trailing indicators without moving them;
  individual blocking indicators remain visible when the row is inactive, unless auto-connect blocking for all is enabled; active timed-allowance indicators remain visible.
  Hovering over an unobscured shortcut or battery indicator shows its own explanation.
  Connected devices use the system accent color; row highlighting uses a system selection color.
  Connected devices sort first, then most-recently-used, then name.
- The header `hand.tap` switches a persistent **auto-connect blocking for all devices** mode, including newly paired devices. It does not modify individual settings; those return when the mode is turned off. Active connections stay connected. Enabling the mode clears existing one-hour allowances. Individual blocking controls are hidden while it is on; explicit timed exceptions remain visible and cancellable.
- **"Allow for 1 hour"** from the block notification — a temporary, self-expiring allowance;
  enable the optional per-device pause control in Settings (off by default) to grant the
  same allowance from a row. The pause glyph stays visible beside the countdown; click it
  again to cancel. Turning the setting off clears active timed allowances. This setting
  exposes a control; it does not itself start an hour of allowance.
- **Global hotkeys** (Carbon — no Accessibility permission needed):
  connect/disconnect the last-used device, connect/disconnect a specific device,
  toggle all manual/allowed, toggle Bluetooth power, and open the menu.
  Device and Bluetooth-power hotkeys show optional, independent top-right stacked HUDs
  (enabled by default), including failure feedback. The newest or repeated action appears
  at the top; older HUDs move down and remaining HUDs close gaps as others disappear. All action pop-ups use the menu’s system glass on macOS 26 and popover material on earlier releases.
  Connect with Bluetooth off powers it
  on first. After a successful system callback, the app briefly waits for the actual link
  state before reporting the result. Switching power off cancels pending connects rather
  than leaving them spinning.
  Shortcut conflicts are rejected, never silently reassigned; all bindings can be cleared.
  A shortcut needs ⌘, ⌥ or ⌃ (⇧ alone only with F-keys); Caps Lock/Fn are ignored. If macOS
  refuses a registration (another app owns the combo), Settings marks it with a warning.
- **Keyboard navigation** in the panel: ↑/↓ to move, Return to connect/disconnect, Esc to close.
- The dropdown uses system glass on macOS 26 and the system popover material on older releases, with a native Bluetooth power switch.
  Its device list has a height limit and scrolls when needed, with an overlay scroll indicator
  independent of the system scroll bar setting. Neutral battery information
  and shortcut hints use the secondary appearance; low battery remains red.
- A **Settings window** (System-Settings-style tabs) for launch-at-login, notifications,
  and assigning hotkeys per device.
  The Settings window can be resized. Content stays inside the tab boundary and scrolls when the available screen
  height is smaller than its preferred size. Moving the window between screens keeps it
  within the visible work area. The menu header starts with the app name; Settings shows the blue app icon with two rings,
  while the simpler menu-bar symbol uses the Bluetooth-and-hand design without rings.
  Settings → Shortcuts → Show shortcut labels in menu hides or shows shortcut labels in the menu (including ⌘Q) without disabling shortcuts; labels are shown by default.
  Explanations for non-obvious settings open from adjacent info buttons. General → Troubleshooting contains the menu-bar icon preview and diagnostics.
  The per-device shortcut list shows assigned devices only; Add excludes those already
  assigned. Bindings survive unpairing and identify devices by Bluetooth address, with a
  cached name/address fallback for display.
- Reconnect-storm protection: after 3 enforcement attempts in 30s, pause 15s (warn at most
  once per 10 min, block banners muted meanwhile), then disconnect again if still connected.
  The pause never leaves a blocked device connected.
- Re-arm and re-sweep after the Mac wakes from sleep (permitted sessions are kept).
- Optional **Turn Bluetooth off during sleep** in Settings → Sleep & Wake (off by default) switches the entire Bluetooth adapter off when the Mac sleeps and restores it on wake only if it was on before sleep. It works while the app is running, does not trigger on display sleep alone, and may prevent Apple Watch unlock. When wake restoration requests Bluetooth on, the existing optional Bluetooth action pop-up shows progress and completes on the power-state event (or reports a timeout). Wake connections retain the usual per-device progress pop-ups. Both respect General → Show action pop-ups. The adapter power API is private and may be unavailable on future macOS versions.
- **Wake connections** (Settings → Sleep & Wake, both off by default): **Restore connections after wake** reconnects all devices connected immediately before sleep, independently of the list. **Always connect specific devices after wake** connects selected devices on every wake. Both turn Bluetooth on if needed, share one connection mechanism, and merge their targets without duplicate attempts. Different devices connect concurrently, so one timeout does not delay another. Wake connection attempts use the same optional status pop-up as device and Bluetooth power shortcuts, controlled in General by Show action pop-ups. Devices with auto-connect blocked are skipped by default, whether blocked individually or by auto-connect blocking for all. The off-by-default **Allow blocked devices to connect after wake** setting applies to both wake options and grants only the wake session, not an hour-long allowance. Device selections are preserved while skipped. When global auto-connect blocking pauses enabled wake connections, an optional action pop-up and a Settings explanation identify the pause. The warning reads “Automatic connections after wake are paused.”, remains visible for three seconds, and stays open while hovered; after the pointer leaves, it fades when the original deadline has passed. Changing wake settings, starting a manual connection/disconnection, another sleep, or manually turning Bluetooth off cancels pending wake attempts. Sleep radio restoration remains independent of connection targets. The app must be running.
  Sleep & Wake keeps each setting on one row; explanations appear when clicking the adjacent info button. Device details scroll within the tab instead of growing the window.
- **Device names match System Settings.** The list uses the user-assigned name when macOS
  has one, and the name the device advertises otherwise. Names are read on each refresh,
  including the next launch if the app was not running during the rename.
- **Device icons** use the Bluetooth device class where available. For HID devices that
  do not report a class, the primary HID usage identifies mice, keyboards and controllers.
  The last known HID type is saved by device address and retained after disconnect and
  restart; if no type is known yet, the app falls back to the device name.
- **Battery level** for connected devices, shown on the row like the system menu: a glyph
  plus percent, or `L · R · Case` for AirPods-style devices; red at ≤20%. This depends on
  the device reporting it. Sources include IOBluetooth's undocumented `batteryPercent*`
  properties, IORegistry `BatteryPercent`, a fresh helper process, and the standard BLE
  Battery Service for already-connected devices. The BLE peripheral is matched by its
  system identifier rather than its name, and reading happens asynchronously. A working BLE
  cache is reused before the helper is launched. Helper hits are cached for 30 seconds;
  misses back off for 4, 15, 60 and then 300 seconds, resetting on a new connection.
  Helper output and lifetime are bounded; a failed helper cannot accumulate child processes.
- **Status in the menu bar** (Settings → "Show Bluetooth status in menu bar", on by default):
  an indicator near the icon's upper-right corner shows the number of connected devices.
  A horizontal low-battery symbol replaces the number while a connected device is low;
  a blocked auto-connect symbol takes precedence for 8 seconds. Bluetooth off
  dims the icon; missing permission dims it and shows `!`. The tooltip retains the connection
  count during warnings. With the setting off, only the plain icon is shown. Settings can
  temporarily cycle through all icon states in the actual menu bar; closing Settings or
  turning preview off restores the real status. Preview does not change Bluetooth connections.
- **Diagnostics:** an always-on event log at `~/Library/Logs/Bluetooth Control/events-v2.log`
  (rotated at 2 MB) plus unified-log categories `core`/`connect`/`policy`/`battery`.
  Settings → Troubleshooting has Show in Finder and Export Diagnostics…, which saves state,
  the event log and this run's unified-log entries to one text file. Routine logs and exports
  use anonymous per-run device references instead of device names and Bluetooth addresses.
  New log files are owner-readable only. Older `events.log` / `events.1.log` files are left
  locally for recovery and are excluded from exports.

## Build and install

Targets macOS 14+, with Command Line Tools (Swift 6+) for building. No Xcode.app is needed.
The local build is not notarized; this is not a claim of testing every supported macOS release.

```sh
sh build.sh        # build, sign, install to /Applications and relaunch
```

On first launch macOS asks for Bluetooth permission — **allow it** (otherwise the device list
is empty; the panel then shows an **Open Privacy Settings** button and the tray icon gets a
`!` badge). Both left- and right-click open the same panel. Its footer contains Quit,
system Bluetooth settings (Bluetooth + gear glyph), and app Settings (gear). Notifications
and launch-at-login are configured inside Settings, not separate footer toggles. If macOS
needs approval for the login item, Settings says so and links to Login Items. Before registration, an unavailable login-item status does not display an error or disable
the switch. An unsuccessful attempt to change registration reports the actual error.

Use `NO_INSTALL=1 sh build.sh` to create a local bundle without changing the installed copy.
Running `sh build.sh` replaces the installed copy in `/Applications` and relaunches it.

A checkout without local configuration defaults to ad-hoc signing. To retain a stable signing identity across local
rebuilds, put the SHA-1 hash of an existing code-signing identity in the ignored
`.signing-identity` file. Find it with `security find-identity -v -p codesigning`.
The identity and its private key must remain in the keychain; keep a secure backup. An
explicit `SIGN_IDENTITY` environment variable takes precedence, including `-` for ad-hoc
signing. Changing identities may require granting Bluetooth access again. A self-signed
certificate is suitable for local use but does not notarize the app.
Builds signed without an Apple Team ID allow loading the bundled Sparkle framework
without library validation. The Developer ID release keeps library validation enabled.

## Updates

Release builds check for stable updates daily in the background. General → Updates lets
you turn checks off or choose **Check for Updates…** at any time. There is no updater setup
prompt. When a compatible release is available, Sparkle shows its release notes and lets
you install, defer, or skip it.

Automatic installation is off by default. Enable it in the update dialog or in General.
Ordinary updates then install quietly and relaunch the app once current Bluetooth actions
have settled. An already prepared update can also install on quit. Significant version
transitions still ask before installation. Turning off automatic checks also pauses
automatic installation. General shows the version and build number so two installations
with the same version can be distinguished. Updates shows a configuration message
when a build has no feed URL or Sparkle public key.

## Release

Release policy: each released version has a GitHub Release with a ready-made universal
Mac app ZIP, release notes and checksums. Selected intermediate versions may be marked
as prereleases. All public builds, starting with the first GitHub release, require
Developer ID Application signing and Apple notarization. Verify the signature and attached
notarization ticket on the app extracted from the final ZIP. Before the first release, test
a browser download and first launch under standard Gatekeeper settings on a clean Mac or VM.
`release.sh` stages a universal ZIP in `dist/` without installing or quitting the app.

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

See [VERIFY.md](VERIFY.md) for the end-to-end checklist. For a quick manual test you can launch
with an event log and a pre-blocked device. Set `TEST_DEVICE_ADDRESS` to the address
of your own test device first:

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

## Unit tests

```sh
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift test \
  --build-system native --scratch-path .build/native-tests \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xswiftc -load-plugin-library \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
```

This command works around the current Command Line Tools framework/plugin discovery and
AppKit test-runner issues. The separate scratch directory avoids caches left by a project
rename. Recheck this workaround when updating the toolchain. Tests cover the
enforcement policy with a fake Bluetooth controller and a manual clock, plus hotkey
masking, device classification and settings persistence.

## Structure

```
Sources/BluetoothControl/
  main.swift                     AppKit entry point (LSUIElement agent)
  AppDelegate.swift              Wiring, status item + dropdown panel, hotkeys, App Nap, wake
  BluetoothController.swift      IOBluetooth: enumerate, observe, disconnect-with-retry
  BluetoothPowerController.swift Private IOBluetooth power control + CoreBluetooth state events
  ConnectEventCoordinator.swift  Policy: manual-vs-auto, permitted sessions, rechecks, sweeps,
                                 allowance, storm backoff
  BatteryReader.swift            Battery levels (IOBluetooth properties, IORegistry HID fallback)
  TrayIcon.swift                 Menu-bar icon states (template artwork + SF Symbol badges)
  Diagnostics.swift              Export diagnostics / reveal event log
  Blocklist.swift                Blocked address set in UserDefaults
  Settings.swift                 Persisted settings (notify, hotkeys, per-device combos)
  Notifier.swift                 Notifications with an "Allow (1h)" action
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

## Notes / limitations

- Ad-hoc signing can re-trigger the Bluetooth permission prompt after each rebuild; use a
  stable local signing identity to avoid changing the app's signing identity on every build.
- Runs as a user menu-bar agent, not a root daemon (TCC requires this for Bluetooth access).
- Adapter power control uses private IOBluetooth functions (resolved at runtime with
  `dlsym`; if a macOS release removes them, the power toggle is hidden), not a public
  CoreBluetooth setter. Exercise them only inside the signed installed bundle; a loose-binary probe
  crashed. Revalidate this compatibility dependency after macOS upgrades.
- Connection handling is event-driven; the 3s UI refresh runs only while the panel is open,
  plus a 30s housekeeping tick (enforcement sweep + battery/icon refresh).
  App Nap is opted out of only while a forced disconnect or manual connect is in flight;
  connect notifications and timers wake the app on their own.
- Test hooks `BTGATE_LOGFILE` (overrides the event-log path) / `BTGATE_PREBLOCK` are no-ops
  unless set.
- Blocklist, settings and shortcut bindings persist; manual grace, timed allowances and
  storm backoff are in-memory and reset on app restart. A restart does not unblock devices.
- Battery levels come from undocumented IOBluetooth properties. They are read defensively:
  if a macOS release drops them, battery is just hidden. Devices that don't report battery
  to macOS show none (the system menu doesn't show it either). Values for disconnected
  devices are not shown, because they are stale.
- With the Command Line Tools 6.4 + macOS 27 SDK, SwiftUI macros fail to expand
  (`SwiftUIMacros` plugin missing). Build against the 26.5 SDK instead:
  `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk sh build.sh`.

## License

Bluetooth Control is free software, licensed under the **GNU General Public License v3.0**.
See [LICENSE](LICENSE) and [COPYRIGHT](COPYRIGHT). In short: you may use, study, share, and
modify it, but any distributed derivative must also be open-source under the GPL.
