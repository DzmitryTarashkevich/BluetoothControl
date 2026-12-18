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
a permitted session. A fresh Bluetooth reading can confirm the session even if macOS
reports that the request failed or omits the connect notification. Confirmation uses up
the allowance, and the session lasts until the connection ends. With auto-connect
blocked, connecting from System Settings, Control Center, or the device itself looks like
an automatic connection and is disconnected. After the app confirms the disconnect,
the notification offers **Connect once** to start a manual connection. If the link is
still coming up or the first disconnect attempt fails, a later successful attempt can
send that notification once. The notification setting and reconnect limit still apply.
Auto-connect blocking stays in effect for future connections.

**Notify when blocked** is on by default. The app checks macOS notification access at
launch without requesting it. It asks when the user enables the setting, chooses
**Allow Notifications…**, or the first enabled block notification is ready. If macOS
denies access, Settings shows that notifications are off and offers **Open Notifications…**.
Returning to the Settings window refreshes the permission status. Turning the setting off
while a permission request is open suppresses the pending notification.

Enabling auto-connect blocking does **not** disconnect an existing connection. Devices connected
when the app starts also stay connected until their first disconnect, including across
sleep/wake.

The app tracks a connection already active at launch, one made while auto-connect
is allowed, or one made through an explicit exception as a **permitted session**.
Other connections of a device with auto-connect blocked are disconnected. Before
each disconnect attempt, the app checks whether the connection is still blocked.
A later permission stops further attempts. Turning Bluetooth off cancels pending
disconnect attempts and checks for that power cycle. The app reschedules checks for
links that are still coming up, duplicate callbacks, deferred disconnects, and failed
disconnects. For each device the app starts at most ten enforcement attempts in any
rolling 30 seconds, including failed attempts. An enforcement attempt can send multiple
Bluetooth disconnect requests while it verifies the link. At the limit, the app checks
again when the oldest attempt leaves the window. A periodic check every 30 seconds,
plus checks after wake and 3 seconds after Bluetooth powers on, catches missed connect
notifications.
Each check reads the state of all paired devices under blocking, including devices
the app last saw disconnected. A disconnect event, a confirmed disconnected
reading, or a confirmed Bluetooth power-off ends a blocked device's permitted session.
Powering Bluetooth off also clears pending manual connection allowances. If no break
in the session is observed between a disconnect and a reconnect, the check can only
see that the device is connected.

**Check audio output after a block** in Settings → General → Auto-connect blocking is off by default. When enabled,
a change from an existing system audio output to a Bluetooth device can be linked to a
confirmed auto-connect block for that device. If macOS moves audio to a different output
as the blocked device disconnects and the previous output is still available, the app
selects it once. A return by macOS, a further output change, or an unconfirmed match
ends the recovery without changing the sound output. A manual selection made at the
same time as the fallback can be replaced once because Core Audio reports the selection
without its source. The option observes output changes and keeps recent selections in
memory. It neither records audio nor changes the microphone or sound effects device.

## Features

- **Pair Device…** in **More** opens the macOS Bluetooth pairing window when Bluetooth is on
  and permission is granted. It hides already paired devices when the system window
  exposes its device table. macOS handles discovery, selection and any PIN prompts.
  The window opens with a taller device list when the screen has room for it.
  After successful pairing, Bluetooth Control refreshes the device list and allows the
  selected device's first connection as a manual connection. If macOS reports success
  without identifying the device, Bluetooth Control uses the system's saved pairs to
  identify it when exactly one device was added during pairing. While the window is open,
  enforcement for newly seen addresses waits for the selection. Closing the window
  resumes enforcement for every deferred device except the one successfully paired.
  Existing paired devices remain under the usual rules even if the system window
  returns one of their addresses as its selection.
- Per-device **auto-connect blocking** toggle (an open hand inside an octagonal stop sign; persisted across launches).
- Detect and disconnect automatic connections from devices with auto-connect blocked.
- Click the row's name, device glyph or shortcut badge to connect/disconnect (not its auto-connect blocking
  controls); a spinner replaces its device glyph while busy.
  Hover or keyboard focus reveals row actions over the trailing indicators without moving them;
  individual blocking indicators remain visible when the row is inactive, unless auto-connect blocking for all is enabled.
  Hovering over an unobscured shortcut or battery indicator shows its own explanation.
  Connected devices use the system accent color; row highlighting uses a system selection color.
  Connected devices sort first, then most-recently-used, then name.
- The header stop-hand icon switches a persistent **auto-connect blocking for all devices** mode, including newly paired devices. It does not modify individual settings; those return when the mode is turned off. Active connections stay connected. Individual blocking controls are hidden while it is on.
- The dropdown uses system glass on macOS 26 and the system popover material on older releases, with a native Bluetooth power switch.
  Its device list has a height limit and scrolls when needed, with an overlay scroll indicator
  independent of the system scroll bar setting. Neutral battery information
  and shortcut hints use the secondary appearance; low battery remains red.
- When a device hits the disconnect limit, show its reconnect warning at most once
  per 10 minutes and mute repeated block notifications during that interval. The device
  may stay connected until its next enforcement check.
- Re-arm and re-sweep after the Mac wakes from sleep (permitted sessions are kept).
- **Device names match System Settings.** The list uses the user-assigned name when macOS
  has one, and the name the device advertises otherwise. Names are read on each refresh,
  including the next launch if the app was not running during the rename.
- **Device icons** use the specific Bluetooth device class when available. HID input can
  refine a generic pointing class or identify a device with no Bluetooth class. A controller,
  keyboard or pen tablet with a built-in touchpad keeps its own icon.
  The app remembers the resolved HID type after disconnect and restart. When device data
  is ambiguous, the advertised name can identify a keyboard, controller or trackpad.
  A trackpad shows a finger on a pad. The app shows a pen for the Bluetooth Digital Pen class
  or when HID reports pen input, and a cursor for a generic Bluetooth digitizer. When no
  type can be identified, the app shows a generic Bluetooth icon.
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
  Indicators are centered over the visible hand where their width permits; their left
  edge never extends left of the hand.
  A horizontal low-battery symbol replaces the number while a connected device is low;
  a blocked auto-connect symbol takes precedence for up to 8 seconds and clears early
  when Bluetooth Control confirms that the same device has connected. Bluetooth off
  dims the icon; missing permission dims it by the same amount and shows `!`. The tooltip and VoiceOver
  report the connection count during warnings, list connected devices with low battery,
  and name the device whose blocked auto-connect was last confirmed disconnected.
  With the setting off, only the plain icon is shown. The icon beside
  this setting mirrors the actual menu-bar icon. While enabled, hovering over the row cycles
  through connected, low-battery, blocked, Bluetooth-off, missing-permission and no-devices examples every second; leaving the row restores
  the current status. Reduce Motion keeps the actual status visible. The preview never changes
  the actual menu-bar icon.
- **Diagnostics:** an always-on event log at `~/Library/Logs/Bluetooth Control/events-v2.log`
  (rotated at 2 MB) plus unified-log categories `core`/`connect`/`policy`/`battery`.
  Settings → General → Troubleshooting has Export Diagnostics…, which saves state including
  auto-connect and wake settings, the current and rotated event logs, and this run's unified-log
  entries to one text file. The saved report opens in Finder and a write failure shows an alert.
  Routine logs and exports use anonymous per-run device references instead of device names
  and Bluetooth addresses.
  New log files and reports are created with owner-only file permissions.
  Older `events.log` / `events.1.log` files remain local for recovery and are excluded from exports.

### Keyboard shortcuts

- **Global shortcuts** use Carbon and do not need Accessibility permission. They can connect
  or disconnect the last-used device or an assigned device, toggle auto-connect blocking for
  all devices, toggle Bluetooth power, and open the menu. Connecting while Bluetooth is off
  powers it on first. After the system callback succeeds, the app briefly waits for the actual
  connection state before reporting the result. Turning Bluetooth off cancels pending connects
  instead of leaving them spinning.
- Shortcut conflicts are rejected rather than silently reassigned, and bindings can be
  cleared. A shortcut needs ⌘, ⌥ or ⌃. ⇧ alone is accepted only with F-keys. Caps Lock and Fn
  are ignored. If macOS refuses to register a shortcut because another app owns it, Settings
  marks that binding with a warning.
- In the menu panel, ↑/↓ moves the keyboard highlight, Return connects or disconnects the
  selected device, and Esc closes the panel.

### Action pop-ups

- Device and Bluetooth-power shortcuts can show independent pop-ups at the top right of the
  screen. Pop-ups are enabled by default and include failure feedback. New or repeated actions
  appear at the top. Older pop-ups move down, and remaining pop-ups close gaps as others
  disappear.
- The same pop-up style is used for wake connections and Bluetooth power restoration after
  sleep. A device pop-up tracks the new action if a shortcut replaces a pending wake connection.
  The restoration pop-up shows progress and completes when the Bluetooth power-state
  event arrives, or reports a timeout. Pop-ups use the menu's system glass on macOS 26 and
  popover material on earlier releases.
- When global auto-connect blocking pauses enabled wake connections, an optional pop-up
  accompanies the Settings explanation. Its text is “Wake connections are paused while
  auto-connect is blocked for all devices.” It remains visible for three seconds and stays open while hovered. Once the pointer
  leaves, it fades once the original deadline has passed.
- **General → Show action pop-ups** controls these pop-ups and uses the overlapping-rectangles
  icon.

### Settings

- The Settings window has System Settings-style tabs for **General**, **Sleep & Wake**, and
  **Shortcuts**. It can be resized. Content stays inside each tab and scrolls when screen height
  is smaller than the preferred size. Moving it between screens keeps it within the visible
  work area. The menu header starts with the app name. Settings shows the blue app icon with
  two rings. The simpler menu-bar symbol uses the Bluetooth-and-hand design without rings.
- Explanations for non-obvious settings open from adjacent info buttons. **General →
  Troubleshooting** contains diagnostics export and explains its contents.
- **Settings → Shortcuts → Show shortcut labels in menu** hides or shows shortcut labels in
  the menu, including ⌘Q, without disabling shortcuts. Labels are shown by default. The
  per-device list shows assigned devices only, and **Add shortcut** excludes devices that are
  already assigned. Row titles stay on one line and truncate when space is limited. Hovering
  over a truncated title shows its full text. The recorder displays a conflicting action's
  full name beneath its field. **Add shortcut** opens a device menu. Selecting a device opens an
  aligned row and starts recording. If focus leaves before a shortcut is saved, the temporary
  row is dismissed. After saving, **Add shortcut** returns when other devices remain available.
  Bindings survive unpairing and identify devices by Bluetooth address, with a cached
  name/address fallback for display.
- **Sleep & Wake** keeps each setting on one row. Explanations open from the adjacent info
  button, and device details scroll within the tab instead of growing the window.

### Sleep & Wake

- **Turn Bluetooth off during sleep** is off by default. It switches the entire Bluetooth
  adapter off during system sleep and restores it on wake if it was on before sleep.
  If the Mac sleeps again while a power-on request is pending, the app requests power
  off again and restores it on the next wake. A pending power-off request is respected.
  If a superseded opposite power transition arrives while the latest request is pending,
  the app retries the latest request once so the delayed transition does not override it.
  The retry has its own bounded settling time; if a superseded transition cannot be
  confirmed, wake connections do not proceed on an unconfirmed power state.
  This setting requires the app to be running, applies to system sleep, and may prevent
  Apple Watch unlock. The adapter power API is private and may be unavailable on future
  macOS versions. This dependency and the system pairing-window filter are accepted
  compatibility compromises, not release blockers; recheck them after macOS updates.
- **Restore connections after wake** and **Always connect specific devices after wake** are
  both off by default. Restore reconnects all devices that were connected immediately before
  sleep, independently of the device list. Always connect reconnects selected devices on every
  wake. Both turn Bluetooth on if needed, share one connection mechanism, and merge targets
  without duplicate attempts. Different devices connect concurrently, so one timeout does not
  delay another.
- Devices with auto-connect blocked are skipped by default, whether blocked individually or by
  auto-connect blocking for all. **Allow wake connections despite blocking** is off by
  default and applies to devices selected or restored for that wake. If macOS
  reconnects an eligible device before the app starts its wake connection, the app
  can keep that link. If a disconnect was already sent to Bluetooth, the app waits
  for it to settle before keeping or restoring the connection. The confirmed session
  stays permitted until it disconnects. Device selections are preserved while skipped.
- Changing wake connection settings, starting a manual connection or disconnection,
  turning Bluetooth off manually, or starting another sleep cancels that wake's
  pending connection attempts, including during the initial wait for Bluetooth to
  settle. The app removes any unconfirmed wake allowance and stops waiting for
  connection requests it has already sent to macOS. Sleep radio restoration is
  independent of the connection targets. The app must be running.

## First launch and permissions

On first launch macOS asks for Bluetooth permission — **allow it** (otherwise the device list
is empty; the panel then shows an **Open Privacy Settings** button and the tray icon gets a
`!` badge). Both left- and right-click open the same panel. Its footer contains **Quit** and
**More**. Hovering over **More** for 200 ms or clicking it reveals **Pair Device…** (⌘N),
**App Settings…** (⌘,) and **Bluetooth Settings…** (⌥⌘,) above the footer in the same panel.
The commands have monochrome plus, gear and Bluetooth icons. The button and commands have
one continuous hover area. The commands collapse 200 ms after the pointer leaves that area,
when the user clicks back into the device controls or navigates to a device with the keyboard,
and when the panel closes. The commands use the same row
highlight as the device list. The commands use a short SwiftUI slide and fade transition;
the panel changes height with the disclosure so the header, commands and footer do not overlap,
including when Bluetooth is off. Reduce Motion disables the transition. The shortcuts work while the panel is open. Notifications
and launch-at-login are configured inside Settings, not separate footer toggles. If macOS
needs approval for the login item, Settings says so and links to Login Items. Launch at login
refreshes when the Settings window regains keyboard focus. Before registration, an unavailable login-item status does not display an error or disable
the switch. An unsuccessful attempt to change registration reports the actual error.

## Updates

Public builds check for updates daily in the background, including public prereleases
while the app is distributed as a prerelease. General → Updates lets
you turn checks off or choose **Check for Updates…** at any time. There is no updater setup
prompt. When a compatible release is available, Sparkle shows its release notes and lets
you install, defer, or skip it. **Install and Relaunch** downloads and verifies the
update, waits for current Bluetooth actions to finish, then installs it and reopens the
app. macOS may still ask for installation permission. If a scheduled check finds an update
that needs your attention, a short solid up arrow replaces the hand in the menu bar without
opening a window. The Bluetooth glyph and upper status indicator stay in place. Choose
**Update Available…** in the menu to open the release notes. Choosing **Remind Me Later**
keeps the reminder for the running session. Starting installation, skipping the release,
or turning off automatic checks hides it.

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
- Blocklist, settings and shortcut bindings persist. Manual grace and disconnect attempt counts are
  in memory and reset on app restart.
- Global pause with a user-selected duration remains deferred.
- Battery levels come from undocumented IOBluetooth properties. They are read defensively:
  if a macOS release drops them, battery is just hidden. Devices that don't report battery
  to macOS show none (the system menu doesn't show it either). Values for disconnected
  devices are not shown, because they are stale.
