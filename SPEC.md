# Bluetooth Control specification

This document describes the current behavior of [Bluetooth Control](README.md).

## Auto-connect policy

macOS exposes **no API** to disable per-device auto-connect. Like ToothFairy, AirBuddy and
blueutil, all an app can do is **detect the connection and immediately drop it**. Bluetooth
Control watches IOBluetooth connect events; when a device with auto-connect blocked connects on its own it
is force-disconnected (with a retry loop — a single `closeConnection()` isn't always enough;
verified on macOS 26.5, where it needed 2 attempts).
After disconnect attempts and deferred connection events, a fresh Bluetooth read
checks for rapid reconnects even when the app's Bluetooth connection state lags behind macOS.
A failed read leaves the status unconfirmed and cannot confirm disconnection.

Consequence: a device with auto-connect blocked briefly connects, then drops. There's no way to prevent the
initial connection — only to react fast. This is a platform limitation, not a bug.

**Manual connection is always allowed** via the in-app **Connect** action (click a
device row's non-control area). The app gives the request up to 60 seconds to establish
a permitted session. Confirming that session uses up the allowance, even if macOS did
not send the connect notification. With auto-connect blocked, connecting from System
Settings, Control Center, or the device itself looks like an automatic connection and
is disconnected. After the app confirms the disconnect, the notification offers
**Connect once** to start a manual connection. If the link is still coming up or
the first disconnect attempt fails, a later successful attempt can send that
notification once. The notification setting and reconnect cooldown still apply.
Auto-connect blocking stays in effect for future connections.

Enabling auto-connect blocking does **not** disconnect an existing connection. Devices connected
when the app starts also stay connected until their first disconnect, including across
sleep/wake.

The app tracks a connection already active at launch, one made while auto-connect
is allowed, or one made through an explicit exception as a **permitted session**.
Other connections of a device with auto-connect blocked are disconnected. Before
each disconnect attempt, the app checks whether the connection is still blocked.
A later permission stops further attempts. Turning Bluetooth off cancels pending
disconnect attempts and checks for that power cycle. The app reschedules checks for
links that are still coming up, duplicate callbacks, reconnect cooldowns, and failed
disconnects. A periodic check every 30 seconds, plus checks after wake and 3 seconds
after Bluetooth powers on, catches missed connect notifications.
Each check reads the state of all paired devices under blocking, including devices
the app last saw disconnected. A disconnect event, a confirmed disconnected
reading, or a confirmed Bluetooth power-off ends a blocked device's permitted session.
Powering Bluetooth off also clears pending manual connection allowances. If no break
in the session is observed between a disconnect and a reconnect, the check can only
see that the device is connected.

## Features

- Per-device **auto-connect blocking** toggle (an open hand inside an octagonal stop sign; persisted across launches).
- Auto-disconnect of a device with auto-connect blocked the moment it auto-connects.
- Click the row's name, device glyph or shortcut badge to connect/disconnect (not its auto-connect blocking
  controls); a spinner replaces its device glyph while busy.
  Hover or keyboard focus reveals row actions over the trailing indicators without moving them;
  individual blocking indicators remain visible when the row is inactive, unless auto-connect blocking for all is enabled.
  Hovering over an unobscured shortcut or battery indicator shows its own explanation.
  Connected devices use the system accent color; row highlighting uses a system selection color.
  Connected devices sort first, then most-recently-used, then name.
- The header stop-hand icon switches a persistent **auto-connect blocking for all devices** mode, including newly paired devices. It does not modify individual settings; those return when the mode is turned off. Active connections stay connected. Individual blocking controls are hidden while it is on.
- **Global hotkeys** (Carbon — no Accessibility permission needed):
  connect/disconnect the last-used device, connect/disconnect a specific device,
  toggle all manual/allowed, toggle Bluetooth power, and toggle the menu.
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
  Explanations for non-obvious settings open from adjacent info buttons. General → Troubleshooting contains diagnostics export and explains its contents.
  The per-device shortcut list shows assigned devices only; Add excludes those already
  assigned. Settings row titles stay on one line and truncate when space is limited. Hovering over a truncated title shows its full text. The recorder displays a conflicting action's full name beneath its field. Add shortcut opens a device menu; selecting a device opens an aligned row and starts recording. If focus leaves before a shortcut is saved, the temporary row is dismissed. After saving, Add shortcut returns when other devices remain available. Bindings survive unpairing and identify devices by Bluetooth address, with a
  cached name/address fallback for display.
- Reconnect-storm protection: after 3 enforcement attempts in 30s, pause 15s (warn at most
  once per 10 min, block banners muted meanwhile). A device can reconnect during the pause;
  the app rechecks the connection when it ends.
- Re-arm and re-sweep after the Mac wakes from sleep (permitted sessions are kept).
- Optional **Turn Bluetooth off during sleep** in Settings → Sleep & Wake (off by default) switches the entire Bluetooth adapter off when the Mac sleeps and restores it on wake only if it was on before sleep. It works while the app is running, does not trigger on display sleep alone, and may prevent Apple Watch unlock. A pending power-off request is respected, and another sleep supersedes a pending restore. When wake restoration requests Bluetooth on, the existing optional Bluetooth action pop-up shows progress and completes on the power-state event (or reports a timeout). Wake connections retain the usual per-device progress pop-ups. Both respect General → Show action pop-ups. The adapter power API is private and may be unavailable on future macOS versions.
- **Wake connections** (Settings → Sleep & Wake, both off by default): **Restore connections after wake** reconnects all devices connected immediately before sleep, independently of the list. **Always connect specific devices after wake** connects selected devices on every wake. Both turn Bluetooth on if needed, share one connection mechanism, and merge their targets without duplicate attempts. Different devices connect concurrently, so one timeout does not delay another. Wake connection attempts use the same optional status pop-up as device and Bluetooth power shortcuts, controlled in General by Show action pop-ups. Devices with auto-connect blocked are skipped by default, whether blocked individually or by auto-connect blocking for all. The off-by-default **Allow wake connections despite blocking** setting applies to both wake options for devices selected or restored for that wake. The app protects eligible links that connect before its delayed wake check. Once confirmed, a wake connection stays permitted until it disconnects. Device selections are preserved while skipped. When global auto-connect blocking pauses enabled wake connections, an optional action pop-up and a Settings explanation identify the pause. The warning reads “Wake connections are paused while auto-connect is blocked for all devices.”, remains visible for three seconds, and stays open while hovered; after the pointer leaves, it fades when the original deadline has passed. Changing wake settings, starting a manual connection/disconnection, another sleep, or manually turning Bluetooth off cancels pending wake attempts, including during the initial settle delay, and releases any unconfirmed allowance. Sleep radio restoration remains independent of connection targets. The app must be running.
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
  cache is reused before the helper is launched. The helper cache uses the same
  confirmed connection state as the device row. A confirmed disconnect or Bluetooth
  power-off clears the app's cached readings for the ended session. Helper hits are cached for 30 seconds.
  Successful scans that return no value back off for 4, 15, 60 and then 300 seconds per
  device, resetting on a new connection. A failed scan or a batch read begun during a
  device's existing backoff does not lengthen that wait. Helper output and lifetime are
  bounded.
- **Status in the menu bar** (Settings → "Show Bluetooth status in menu bar", on by default):
  an indicator near the icon's upper-right corner shows the number of connected devices.
  A horizontal low-battery symbol replaces the number while a connected device is low;
  a blocked auto-connect symbol takes precedence for up to 8 seconds and clears early
  when Bluetooth Control confirms that the same device has connected. Bluetooth off
  dims the icon; missing permission dims it and shows `!`. The tooltip and VoiceOver retain
  the connection count, list connected devices with low battery, and name the last
  device disconnected under auto-connect blocking. With the setting off, only the plain icon is shown. The icon beside
  this setting mirrors the actual menu-bar icon. While enabled, hovering over the row cycles
  through connected, low-battery, blocked and Bluetooth-off examples every second; leaving the row restores
  the current status. Reduce Motion keeps the actual status visible. The preview never changes
  the actual menu-bar icon.
- **Diagnostics:** an always-on event log at `~/Library/Logs/Bluetooth Control/events-v2.log`
  (rotated at 2 MB) plus unified-log categories `core`/`connect`/`policy`/`battery`.
  Settings → General → Troubleshooting has Export Diagnostics…, which saves state,
  the event log and this run's unified-log entries to one text file. Routine logs and exports
  use anonymous per-run device references instead of device names and Bluetooth addresses.
  New log files are owner-readable only. Older `events.log` / `events.1.log` files are left
  locally for recovery and are excluded from exports.

## First launch and permissions

On first launch macOS asks for Bluetooth permission — **allow it** (otherwise the device list
is empty; the panel then shows an **Open Privacy Settings** button and the tray icon gets a
`!` badge). Both left- and right-click open the same panel. Its footer contains Quit and
Settings. Hovering over Settings for 200 ms or clicking it reveals App Settings (⌘,) and
Bluetooth Settings (⌥⌘,) above the footer in the same panel. The button and commands have
one continuous hover area. The commands collapse 200 ms after the pointer leaves that area,
when the user clicks back into the device controls or navigates to a device with the keyboard,
and when the panel closes. The settings commands use the same row
highlight as the device list. The commands use a short SwiftUI slide and fade transition;
the panel changes height with the disclosure so the header, commands and footer do not overlap,
including when Bluetooth is off. Reduce Motion disables the transition. The shortcuts work while the panel is open. Notifications
and launch-at-login are configured inside Settings, not separate footer toggles. If macOS
needs approval for the login item, Settings says so and links to Login Items. Before registration, an unavailable login-item status does not display an error or disable
the switch. An unsuccessful attempt to change registration reports the actual error.

## Updates

Release builds check for stable updates daily in the background. General → Updates lets
you turn checks off or choose **Check for Updates…** at any time. There is no updater setup
prompt. When a compatible release is available, Sparkle shows its release notes and lets
you install, defer, or skip it.

Automatic installation is off by default. Enable it in the update dialog or in General.
Ordinary updates then install quietly and relaunch the app once current Bluetooth actions
have settled. An already prepared update can also install on quit. Significant version
transitions still ask before installation. Turning off automatic checks also pauses
automatic installation. General → Updates shows the version and build number so two installations
with the same version can be distinguished. Updates shows a configuration message
when a build has no feed URL or Sparkle public key.

## Notes / limitations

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
- Blocklist, settings and shortcut bindings persist. Manual grace and storm backoff are
  in memory and reset on app restart.
- Global pause with a user-selected duration remains deferred.
- Battery levels come from undocumented IOBluetooth properties. They are read defensively:
  if a macOS release drops them, battery is just hidden. Devices that don't report battery
  to macOS show none (the system menu doesn't show it either). Values for disconnected
  devices are not shown, because they are stale.
