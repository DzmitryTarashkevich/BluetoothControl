# Bluetooth Control — verification checklist

These checks use physical Bluetooth devices and menu interactions. Run them manually on
an installation of the build being checked. Record the macOS version, Mac model, app
version and build number, test device model, and result when reporting a problem.

## Start a logged run

If Bluetooth Control is running, choose **Quit** in its menu before running these
commands so the log setting reaches a fresh process.

```sh
mkdir -p .build
log_path="$(mktemp "$PWD/.build/btgate.XXXXXX")"
open "/Applications/Bluetooth Control.app" \
  --env BTGATE_LOGFILE="$log_path"
tail -f "$log_path"
```

`tail -f` continues streaming. Press `Ctrl+C` to stop it. The startup entry is
`LAUNCH v… — … paired devices; connected=…; blocked=…`. For a test that needs a device
pre-blocked at launch, set `TEST_DEVICE_ADDRESS` to one of your paired device addresses
and add `--env BTGATE_PREBLOCK="$TEST_DEVICE_ADDRESS"` to the `open` command. See the example in [docs/BUILD.md](docs/BUILD.md#troubleshoot-with-logs).

Choose a paired device that can be turned on and off. For visual checks, inspect the
installed app at its intended display size in both light and dark appearances.

## Menu, rows, and appearance

| ID | Check | Steps | Expected |
|---|---|---|---|
| 1 | First launch and device list | On a Mac where Bluetooth permission has not yet been granted, launch and open its menu. Allow Bluetooth when macOS asks. Left-click and right-click the status item. | Paired devices appear. Connected devices sort first, then most recently used, then by name. Both left and right clicks open the same panel. The startup log includes the version, paired count, connected references, and blocked references. |
| 2 | One menu-bar item | With the app running, launch another instance with `open -n "/Applications/Bluetooth Control.app"`. | Only one menu-bar item remains. The second process exits normally and writes `Another instance already running; exiting` to the unified log. |
| 3 | Row and header controls | Inspect a connected and a disconnected device. Click a device name, its type glyph, and its shortcut badge. Test trailing controls separately. Then inspect the header. | The row shows a device-type glyph in a chip, a spinner while busy, and the open-hand stop-sign control for auto-connect blocking. The hand is accented when blocking is on. Non-control row areas toggle the connection. Hover or keyboard focus reveals row actions without shifting battery, shortcut, or blocking indicators. The header shows the app name and the global blocking control. Its accent state follows the global setting. Bluetooth off hides the device list. |
| 4 | Menu footer and commands | Open the menu. Hover over **More** for about 200 ms or click it. Move into and out of the revealed commands. | The footer contains **Quit** and **More**. **More** reveals **Pair Device…**, **App Settings…** and **Bluetooth Settings…** with a plus, gear and Bluetooth icon. Moving between the button and commands keeps them open. Leaving the area collapses them. **Pair Device…** is disabled when Bluetooth is off or permission is missing. |
| 5 | Panel keyboard and layout | Open the menu with its assigned shortcut. Use ↑/↓, Return, and Esc. Reopen it with the mouse, then toggle Bluetooth. With Caps Lock on, try ⌘, and ⌥⌘, from the menu. Open **App Settings…** and inspect each tab on first open. | Return connects or disconnects the highlighted device. Esc closes the panel. The highlight clears on a later open. Bluetooth off hides the list and resizes the panel without a flash. The two shortcuts open their respective settings with Caps Lock on. Settings keeps the **Bluetooth Control Settings** title and shows complete switches on first open. |
| 6 | Materials and wake-paused pop-up | Compare the wake-paused warning and device/Bluetooth action pop-ups in light and dark appearances. Enable a wake-connection option and **Show action pop-ups**, then enable global auto-connect blocking from the open menu. | Pop-ups use the system material with legible text and rounded corners. The wake-paused pop-up appears beside the open menu. Close the menu and repeat with a hotkey. The pop-up appears in its usual top-right position. |

## Connection policy and notifications

| ID | Check | Steps | Expected |
|---|---|---|---|
| 7 | Connected session survives blocking and relaunch | Connect a device, enable its auto-connect blocking, quit from the menu, and relaunch. Disconnect it, then cause a new automatic connection. | Enabling blocking does not drop the existing connection. A device connected at launch remains permitted until its first disconnect, including across sleep/wake. The next automatic connection is blocked. Logs identify a permitted session and then the block/disconnect. |
| 8 | Automatic connection is blocked | Enable **Notify when blocked**. With a device blocked, disconnect it and turn it on so macOS reconnects it. If it does not initiate a connection, use the [external connect trigger](#external-connect-trigger). | It briefly connects and is then disconnected. If macOS allows notifications, one block notification appears after confirmed disconnection, including when a follow-up attempt succeeds. The log shows `BLOCK (…) — […]; disconnecting` and `DISCONNECT ok` (the trigger and device reference vary). |
| 9 | Manual connection and grace period | With auto-connect blocking enabled for a device, click the row's non-control area to connect it. | The manual connection stays allowed for its current session. The log shows `PERMIT session (manual)` and may also show `ALLOW (manual grace)`. The blocking control itself still changes only future automatic connections. |
| 10 | Notification action | Trigger a blocked connection, expand its notification, and click **Connect once**. If the device takes several attempts to disconnect, verify no block notification appears until one succeeds. Disconnect and trigger another automatic connection. | **Connect once** permits the current session. The next automatic connection is blocked. Repeat with global blocking enabled. |
| 11 | Allowed device stays connected | Leave a device's auto-connect blocking off and connect it from Control Center. | The device stays connected, with no block notification or `BLOCK` log entry. |
| 12 | Global auto-connect blocking | Turn on global blocking with mixed individual settings, then turn it off. | Global mode blocks automatic connections for all devices, hides individual blocking controls, and keeps existing sessions connected. Turning it off restores the previous individual settings. |
| 13 | Notifications setting and permission | In **Settings → General → Auto-connect blocking**, turn off **Notify when blocked** and trigger a blocked connection. On a test account with notification access not yet decided, open Settings and choose **Allow Notifications…**; repeat with access denied, then use **Open Notifications…** and return to the same Settings window after allowing access. | Blocking works without a notification while the app setting is off. macOS permission is not requested just by launching the app. A denied permission is explained, the button opens the app's macOS notification settings, and the explanation clears after access is allowed. |
| 14 | State persistence | Block a device, quit, and relaunch. | Blocking is restored. The `LAUNCH` log entry's `blocked=` field includes that device reference. |
| 15 | Reconnect limit | Keep triggering connections for a blocked device within 30 seconds. Trigger another blocked device while the first is at the limit. | The first ten enforcement attempts run. The next logs `STORM limit 10 in 30s` and waits until the oldest attempt leaves the window. It tries again if still connected. The other device has its own limit. |
| 15a | Check output after a block | In **Settings → General → Auto-connect blocking**, turn on **Check audio output after a block**. Keep an output active, then trigger a blocked Bluetooth audio device. Test a fallback to any other output after the disconnect and a case where macOS returns to the original output itself. | When the original output is still available, the app requests one restoration after a fallback. It leaves a return by macOS alone, and the same scenario with the option off produces no restore request. |

## Settings, sleep, and wake

| ID | Check | Steps | Expected |
|---|---|---|---|
| 16 | Sleep radio control | In **App Settings… → Sleep & Wake**, enable **Turn Bluetooth off during sleep**. Sleep and wake the Mac, then repeat with Bluetooth initially off. | Bluetooth turns off for system sleep, not display sleep, and returns on wake only if it was on before sleep. The setting is off by default. If the control is unavailable on this macOS version, record that result. Confirm Apple Watch unlock behavior if relevant. |
| 17 | Restore previous connections | Connect one or more devices, enable **Restore connections after wake**, then sleep and wake the Mac. | Devices connected immediately before sleep are reconnected, even if they are not selected in the device list. Bluetooth turns on if needed. With the option off, those prior connections are not restored by this setting. |
| 18 | Always connect selected devices | Enable **Always connect specific devices after wake**, select devices, and wake the Mac. Test once with Bluetooth off before wake. | Selected devices connect after each wake. Bluetooth turns on if needed. This also works when no device was connected before sleep. Different devices may complete independently. |
| 19 | Blocked wake connections | With a selected or previously connected device blocked, wake with **Allow wake connections despite blocking** off, then repeat with it on. After a successful wake connection, disconnect the device and trigger a regular automatic reconnection without sleeping again. Try individual and global blocking. | Blocked devices are skipped by default and remain selected. Enabling the exception permits the wake connection, including if macOS connects the eligible device before the app starts its attempt. Other blocked devices remain subject to blocking. The later automatic reconnection is blocked. When global blocking pauses enabled wake connections, Settings explains the pause and, with action pop-ups enabled, the warning reads **Wake connections are paused while auto-connect is blocked for all devices.** |
| 20 | Wake enforcement after sleep | With auto-connect blocking enabled for one device and another device connected in a permitted session, sleep and wake the Mac. If needed, issue an [external connect trigger](#external-connect-trigger) as soon as the adapter is back on. Repeat the check while running on battery. | The app disconnects the blocked device when it makes an automatic or equivalent external connection. The permitted session stays connected if its Bluetooth link stays up across sleep. If Bluetooth powers off during sleep, that session ends and the next external connection is subject to blocking. Record the trigger and the elapsed time from the detected connection to confirmed disconnection. Optionally record the elapsed time from wake. No fixed 1–2 second deadline is required. |
| 21 | Cancel pending wake attempts | With wake connections configured, manually connect or disconnect another device, change a wake connection setting, begin another sleep, or turn Bluetooth off. Repeat once immediately after wake and once while a connection is in progress. | The app drops pending wake connections, removes unconfirmed wake allowances, and stops waiting for requests it has already sent to macOS. Sleep radio restoration remains independent of wake connection targets. |
| 22 | Sleep & Wake layout | Inspect each setting, its adjacent info button, and the selected-device list. Reduce the available window height if needed. | Each setting stays on one row. Explanations open from the info button. Device details scroll inside the tab rather than growing the Settings window. |
| 23 | Launch at login | In **App Settings… → General**, enable **Launch at login**. Inspect System Settings → General → Login Items, then restart and sign in before inspecting the app. If approval is required, approve it there and return to the existing Bluetooth Control Settings window. | Bluetooth Control appears in Login Items and starts without a Dock icon after sign-in. Then disable it and confirm it is removed. **Open Login Items…** is available while waiting for approval. On return from approving it, the approval hint clears without reopening Settings. |

**Check 23 verification note.** The transition from `requiresApproval` to `enabled` in the
open Settings window remains unverified. The live check covered removal and restoration of
the login item and refreshing the displayed status on return to the window.

## Shortcuts, battery, status, and diagnostics

| ID | Check | Steps | Expected |
|---|---|---|---|
| 24 | App Nap | Leave the app unfocused for 15–30 minutes, then cause an automatic connection for a blocked device. | The device is still detected and disconnected. App Nap is opted out only while a disconnect or manual connection is in flight. |
| 25 | Hotkeys, HUDs, and Bluetooth power | In **App Settings… → Shortcuts**, assign a device shortcut and a Bluetooth-power shortcut. Try connecting with Bluetooth off, turn Bluetooth off during a connection, and try assigning a duplicate shortcut. | Connecting with Bluetooth off powers it on first. The result appears after the link state settles. Turning Bluetooth off cancels the pending connect. Optional device and power pop-ups stack independently at the top right. A duplicate binding is rejected and the existing binding remains. Any binding can be cleared. |
| 26 | BLE mouse icon | Connect a mouse whose name does not contain “mouse” (for example, LIFT), disconnect it, and restart the app. | The device row shows the mouse icon while connected and retains it after disconnect and restart. |
| 27 | Battery | Connect a device that reports battery and compare with System Settings. Disconnect and reconnect it. | The row shows a battery glyph and percentage, or `L · R · Case` for supported earbuds. At or below 20%, the value is red and the menu-bar icon shows the low-battery indicator in place of the device count. The old reading clears on disconnect. Check that the reconnected device can report battery again. |
| 28 | Menu-bar status | In **App Settings… → General**, inspect **Show Bluetooth status in menu bar** enabled and disabled. Hover over the setting to preview its states. | Enabled status reflects connected count, low battery, a recent blocked connection, Bluetooth off, missing permission, or no devices as applicable. Disabled status shows the plain icon. Check readability and clipping at display scale. |
| 29 | Diagnostics export | Open **App Settings… → General → Troubleshooting**, click **Export Diagnostics…**, and save the report. | Finder reveals the owner-only text file. It includes app/macOS details, adapter and auto-connect state, wake settings, the event log, and this run's unified-log entries. Device references are anonymous and may change between runs. |

## Pair a Bluetooth device

To verify first-time pairing, use an unpaired accessory, including one previously forgotten
for this test. Enable global auto-connect
blocking, choose **More → Pair Device…**, and put the accessory in pairing mode. Select it
in the macOS window and click **Pair**. The accessory appears in the Bluetooth Control
menu. Its first connection stays active and the next automatic connection is blocked.
Start with another app active and System Settings closed. Check that a device in pairing
mode appears on the first open and that saved pairs stay hidden. The list should show
several rows at once while keeping **Done** and **Pair** visible on screen.
After each macOS update, repeat this check before signing off on compatibility with that
version. Confirm a saved pair is hidden, an unpaired accessory is visible, and its first
connection is allowed after pairing.
With another app frontmost, open the menu by clicking the status item and press **⌘N**.
Verify discovery starts without clicking the pairing window. Repeat with the global menu shortcut.
Click **Done** and verify the window closes without pairing. Reopen it and check the starting height.

## External connect trigger

For a blocking check, use **System Settings → Bluetooth → Connect** or run
`IOBluetoothDevice.openConnection()` for the paired device from a standalone command.
These requests reach the same blocking policy as a device-initiated connection. The
device row and **Connect once** in Bluetooth Control grant a manual allowance.

For wake timing, compile the command ahead of time and trigger it on the first `POWER on`
after `WAKE notification` when the app restores the adapter. Confirm `BLOCK (…)` followed
by `DISCONNECT ok` for the same device in the app log. A standalone command may report an
error if the app drops the link before the command finishes. Use the app log to verify
enforcement. Record the time from the detected connection to confirmed disconnection to
observe the app's response. You may also record the time from wake. The device's own
reconnect behavior remains a separate check.

## Reset and troubleshooting notes

- `BTGATE_PREBLOCK=<address>` blocks a device at launch. The logged-run example above
  shows how to pass it to `open`.
- If the device list is empty after launch, check **System Settings → Privacy & Security →
  Bluetooth** and allow Bluetooth Control.
- An ad-hoc rebuild can cause macOS to request Bluetooth permission again because the
  signature changes.
- To clear the stored blocklist for a test account, run
  `defaults delete io.github.dzmitrytarashkevich.bluetoothcontrol blockedAddresses`.
  This removes all saved per-device blocking choices for that account.

## Sparkle release verification

Use a separate HTTPS test feed and test key for update testing. Install an older signed
build from a browser-downloaded ZIP on a clean test Mac or VM, then publish the newer test
build to that feed. Confirm **App Settings… → General → Updates** opens with automatic
checks enabled, automatic installation off, and no setup prompt on launch.

1. Click **Check for Updates…** and confirm the standard Software Update dialog shows the
   new version and release notes, with automatic installation unchecked. Change the
   checkbox and confirm the **Automatically install updates** setting follows it. Turn off
   background checks and repeat a manual check.
   With background checks on and automatic installation off, let a scheduled check find
   the update while another app is active. Check that the arrow replaces the hand without
   opening a window or moving the Bluetooth glyph or upper indicator. Open the menu and
   choose **Update Available…**. Confirm that **Remind Me Later** keeps the arrow and
   **Skip This Version** clears it.
   On an older test build, initiate a manual check and click **Install and Relaunch** once.
   Confirm that the app downloads the update and reopens at the new build without asking
   for a second confirmation. Repeat from **Update Available…** after a scheduled check.
2. Enable automatic installation and let a background check find an ordinary signed
   update. Exercise a Bluetooth action while the update prepares. Confirm installation and
   relaunch wait until the action settles. Check that Bluetooth permission, battery
   display, and launch at login survive the replacement.
3. Set `MINIMUM_AUTOUPDATE_VERSION` to the first build of a significant new series and
   publish that update to the test feed. With automatic installation on, confirm the
   standard dialog asks for approval. Confirm a private test build is not offered by the
   public feed and a modified ZIP cannot install.
4. Before calling a public rollout ready, inspect the published appcast and confirm
   it points to the intended public version and its versioned Mac ZIP. Download the ZIP
   from the release and verify its SHA-256 against the checksum produced for that build.
5. Inspect the actual final release ZIP and extracted app. Verify that Bluetooth Control,
   BatteryProbe, and Sparkle's nested code have valid signatures from the expected signer,
   arm64 and x86_64 slices, Hardened Runtime, the expected SDK and entitlements, and no
   `get-task-allow` entitlement. The release script also rejects home-directory paths in
   the Bluetooth Control and BatteryProbe executables. For Developer ID, verify secure timestamps,
   Apple acceptance, the notary log, the stapled ticket and `syspolicy_check distribution`.
6. For the first Developer ID release and after changes to signing or packaging, download
   the final ZIP through a browser on a clean test Mac or VM. Move the app to Applications,
   launch it normally under standard Gatekeeper settings, and verify that it opens without
   **Open Anyway** or a file-access prompt. Record the Bluetooth permission behavior.
   If replacing a self-signed build, verify the upgrade from an app copy under Applications.
   Use the default log location for these checks.
