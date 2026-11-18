# Bluetooth Control — verification checklist

These tests need physical Bluetooth devices and menu clicks, so they're manual.

Run these commands in Terminal from the root of your checkout. Set
`TEST_DEVICE_ADDRESS` to the address of your own test device.

Launch the app and watch the event log in one terminal window:

```sh
sh build.sh
pkill -f BluetoothControl            # build.sh auto-launches; stop before setting test env
: > .build/btgate.log
open "/Applications/Bluetooth Control.app" --env BTGATE_LOGFILE="$PWD/.build/btgate.log"
tail -f .build/btgate.log
```

`tail -f` streams the log and will hang — that's normal; press `Ctrl+C` to exit.

Pick a paired Bluetooth device that you can turn on and off.

Row UI: a device-type glyph in a chip (accent = connected, neutral = disconnected; spinner
while busy), a clickable device name, and a `hand.tap` control. Auto-connect blocking shows the hand
in accent; allowed reveals a secondary hand on hover/focus. A temporary allowance uses
secondary rather than accent. Hover/focus actions overlay the trailing row content without
moving the battery, shortcut, or active indicators; check both with and without timed pass.
Do not expect the old red/green prohibition icons.

Header: the row begins with the app title, without an app icon, followed by the `hand.tap` global mode button. The button is accent when global auto-connect blocking is on, secondary otherwise. Clicking toggles the global policy without changing individual settings. Bluetooth off hides the device list.

Compare the wake warning with device and Bluetooth action pop-ups in light and dark appearances: all use the same system material, with legible text and rounded corners.

With wake connections enabled and the wake exception off, enabling global auto-connect blocking from the open menu shows the wake-paused action pop-up beside (not behind) the menu. Repeat with the menu closed via the global shortcut; the pop-up remains in its usual top-right position.

Footer: Quit, system Bluetooth settings, app Settings. Left/right status-item clicks open
the same panel. Notification and launch-at-login controls are in app Settings.

| # | Test | Steps | Expected |
|---|------|-------|----------|
| 1 | **Access / enumeration** | Launch; click the menu-bar icon | Bluetooth prompt → Allow; paired devices listed. Connected first, then MRU, then name. Log: `LAUNCH — N paired devices` |
| 2 | **Single icon** | Launch the app (even several times in a row) | Exactly one tray icon. A second launch exits immediately (log: `Another instance already running; exiting`), no crash |
| 3 | **Doesn't drop at startup** | Connect a device, block its auto-connect, **Quit**, launch again | Stays connected until its first disconnect. Log: `PERMIT session (connected at launch) …`. Sleep/wake keeps it connected too (wake sweep respects the session) |
| 4 | **Auto-disconnect** | Disconnect a device with auto-connect blocked. Power it on so macOS auto-connects | Brief connection then disconnect. Banner if notifications enabled. Log: `BLOCK … disconnecting` → `DISCONNECT ok` |
| 5 | **Block doesn't drop current session** | A connected, allowed device → enable auto-connect blocking | Stays connected (block only affects the future) |
| 6 | **Manual connect / row hit area** | Click a blocked device row's name, device glyph and shortcut badge in turn; test trailing controls separately | Every non-control area toggles connection, including blank space within that area. Manual connect stays allowed (grace window), log: `ALLOW (manual grace)`. Blocking/pause controls do not toggle the connection |
| 7 | **Notification actions** | Trigger a blocked connection and try Connect once and Allow for 1 hour separately, including in global mode | Connect once permits one session; Allow for 1 hour permits reconnects for an hour. Neither changes auto-connect blocking settings; after expiry the next auto-connect is blocked |
| 8 | **Allowed device left alone** | Take an *unblocked* device, connect from Control Center | Stays connected, no block banner or BLOCK log entry |
| 9 | **Global auto-connect blocking control** | Enable global mode with mixed individual settings; disable it again | Global mode blocks all, hides individual hands and preserves existing connections and settings; after disabling, previous individual hands return |
| 10 | **Notifications** | Disable Notify when blocked in app Settings, then trigger a block | No block banner; enforcement still disconnects the device |
| 11 | **Sleep / wake** | Block a device, sleep the Mac, wake | Within ~1–2s the device (if it reconnected) is disconnected; a device kept from launch/manual connect stays. **Repeat on battery** |
| 12 | **App Nap** | Leave the app unfocused 15–30 min, then auto-connect a blocked device | Still caught and disconnected. **Re-verify:** App Nap is now opted out only during a disconnect/connect |
| 13 | **Launch at login** | Enable in app Settings | Appears in System Settings → General → Login Items. Reboot → starts without Dock icon. Disable → removed. If approval is required, Settings shows a hint + Open Login Items… |
| 14 | **State persistence** | Block a device, **Quit**, launch again | Block restored. Log `LAUNCH … blocked=[…]` shows it |
| 15 | **Reconnect storm** | A device with auto-connect blocked that reconnects right after every disconnect (e.g. Anker PowerConf S3) | After 3 drops: `STORM backoff 15s`, then `STORM cooldown … disconnect deferred`, then `BLOCK (recheck: storm cooldown end)`. The device never remains connected |
| 16 | **Battery** | Connect a device that reports battery (including a BLE mouse), compare with System Settings | Row shows glyph + % (or L · R · Case); ≤20% is red and badges the menu-bar icon. After disconnect the value is cleared. |
| 16a | **BLE mouse icon** | Connect a mouse whose name does not contain “mouse” (for example LIFT), then disconnect it and restart the app | The device row shows a mouse icon while connected and retains it after disconnect and restart. |
| 17 | **Menu-bar states** | Turn on Settings → Preview all menu bar icons; observe the cycle, then close Settings; toggle status | All states cycle every second; indicators appear above the hand without masking the base, with matching visible height and lower edge; horizontal low-battery symbol replaces the count. Closing Settings restores live status. Status off shows the plain icon. Check readability and clipping at display scale. |
| 18 | **Diagnostics** | Settings → Troubleshooting → Export Diagnostics… | Text file with state, event log and this run's unified-log entries |
| 15 | **Optional timed control** | Enable the per-device timed-pass setting, hover/focus a blocked device row, start then cancel its pause; disable the setting | Pause glyph stays beside countdown; hand becomes secondary during allowance. Cancel/disable clears allowance without forcing immediate disconnect. Setting is off by default |
| 16 | **Hotkeys / HUD / power** | Assign a device shortcut; use with Bluetooth off, then switch Bluetooth off mid-connect; try a duplicate binding | Power-on then connect with a success HUD once the link is connected; switch-off settles busy/HUD state. Optional HUDs stack top-right independently. Duplicate rejected, existing binding retained; clear works for every binding |
| 17 | **Menu keyboard / layout** | Open by hotkey; use arrows, Return, Esc; reopen by mouse; toggle Bluetooth | Keyboard highlight clears on reopen; off hides list and resizes panel without a flash. Settings tabs retain title and show complete switches on first open |

Record the macOS version, hardware, build number, and result when reporting a problem.

## Notes
- `BTGATE_PREBLOCK=<addr>` blocks a device at launch. Example: add
  `--env BTGATE_PREBLOCK=$TEST_DEVICE_ADDRESS` to the `open` command.
- If the device list is empty: Bluetooth access wasn't granted — grant it in
  System Settings → Privacy & Security → Bluetooth.
- After a rebuild the Bluetooth prompt may reappear (the ad-hoc signature changes).
- Reset the stored blocklist: `defaults delete io.github.dzmitrytarashkevich.bluetoothcontrol blockedAddresses`

## Sparkle release verification

Before the first public release, install the older Developer ID build from a
browser-downloaded ZIP on a clean test Mac. Use a separate HTTPS test feed and test key.
Publish the newer build to that feed after confirming that General → Updates opens with
automatic checks enabled, automatic installation off, and no setup prompt on launch.

1. Check manually. Confirm that the standard Software Update dialog displays the new
   version, release notes, and an unchecked automatic-installation checkbox. Change the
   checkbox and confirm that General reflects it immediately. Test a manual check with
   background checks disabled.
2. With automatic installation on, let a background check find an ordinary signed update.
   Exercise a Bluetooth action while it prepares. Confirm that the app installs and relaunches
   after the action settles. Confirm that Bluetooth permission, battery display, and launch
   at login survive the replacement.
3. Publish a new version with `minimumAutoupdateVersion` set to the first build of that series.
   With automatic installation still on, confirm that the standard dialog asks for approval.
   Verify that a prerelease does not appear and a modified ZIP cannot install.
4. Extract the actual release ZIP. Verify the Developer ID and secure timestamps, Apple
   notarization acceptance and log, and the stapled ticket. Run
   `syspolicy_check distribution` on the extracted app. Verify both architectures and
   Hardened Runtime for the app, BatteryProbe, and Sparkle's nested code.
