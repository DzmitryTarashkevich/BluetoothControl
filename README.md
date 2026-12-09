<div align="center">
  <h1><sup><img src="Resources/AppIconArtwork.png" width="72" align="middle" alt="App icon"></sup> Bluetooth Control</h1>
  <p>A lightweight menu bar app that gives you more control over Bluetooth on your Mac.</p>
  <p><a href="https://github.com/DzmitryTarashkevich/BluetoothControl/releases/download/v0.1.2/BluetoothControl-0.1.2.zip"><img src="docs/images/download-macos.png" width="200" alt="Download Bluetooth Control for macOS"></a></p>
  <p>
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/bluetooth-menu.png">
      <img src="docs/images/bluetooth-menu-light.png" width="410" alt="Bluetooth Control opens below its menu bar icon. The Headphones row shows a shortcut and a stop sign for blocked auto-connect. More appears at the bottom.">
    </picture>
  </p>
  <p>
    <a href="https://github.com/DzmitryTarashkevich/BluetoothControl/releases/latest"><img src="https://img.shields.io/github/v/release/DzmitryTarashkevich/BluetoothControl?style=for-the-badge&amp;label=release&amp;color=3d6a97" alt="Latest release"></a>
    <a href="#install"><img src="https://img.shields.io/badge/macOS%2014%2B-3d6a97?style=for-the-badge&amp;logo=apple&amp;logoColor=white" alt="Requires macOS 14 or later"></a>
    <a href="COPYRIGHT"><img src="https://img.shields.io/badge/GPLv3%2B-555555?style=for-the-badge&amp;logo=gnu&amp;logoColor=white" alt="GNU GPL version 3 or later"></a>
    <a href="https://github.com/sponsors/DzmitryTarashkevich"><img src="https://img.shields.io/badge/sponsor-%2330363D.svg?style=for-the-badge&amp;logo=GitHub-Sponsors&amp;logoColor=%23EA4AAA" alt="Support on GitHub Sponsors"></a>
    <a href="https://ko-fi.com/dzmitrytarashkevich"><img src="https://img.shields.io/badge/Ko--fi-%23F16061.svg?style=for-the-badge&amp;logo=ko-fi&amp;logoColor=white" alt="Support on Ko-fi"></a>
  </p>
</div>

## Features

- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-block-dark.png"><img src="docs/images/feature-block-light.png" width="24" height="24" align="absmiddle" alt=""></picture> [Block auto-connect](#block-auto-connect) for paired devices and connect them only when you want.
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-shortcuts-dark.png"><img src="docs/images/feature-shortcuts-light.png" width="24" height="24" align="absmiddle" alt=""></picture> [Keyboard shortcuts](#keyboard-shortcuts) to toggle connections.
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-sleep-dark.png"><img src="docs/images/feature-sleep-light.png" width="24" height="24" align="absmiddle" alt=""></picture> [Turn Bluetooth off during sleep](#sleep--wake) and reconnect on wake.
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-status-dark.png"><img src="docs/images/feature-status-light.png" width="24" height="24" align="absmiddle" alt=""></picture> [Show status in the menu bar icon](#menu-bar-status).
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-stack-inline-dark.png"><img src="docs/images/readme-stack-inline-light.png" width="24" height="24" align="absmiddle" alt=""></picture> [Action pop-ups](#action-pop-ups) show progress and results for connection and Bluetooth power actions.
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-pair-dark.png"><img src="docs/images/feature-pair-light.png" width="24" height="24" align="absmiddle" alt=""></picture> [Pair a Bluetooth device](#pair-a-bluetooth-device) from the menu bar.
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-apple-dark.png"><img src="docs/images/feature-apple-light.png" width="24" height="24" align="absmiddle" alt=""></picture> A familiar macOS-style UI with extra Bluetooth controls.

## Install

1. [Download Bluetooth Control for macOS](https://github.com/DzmitryTarashkevich/BluetoothControl/releases/download/v0.1.2/BluetoothControl-0.1.2.zip), unzip it, and move **Bluetooth Control.app** to **Applications**.
2. Open **Bluetooth Control** and allow Bluetooth access when prompted.
3. **Optional:**
   - Enable **Settings → General →** <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-power-inline-dark.png"><img src="docs/images/readme-power-inline-light.png" width="20" height="20" align="absmiddle" alt=""></picture> **Launch at login** to start Bluetooth Control automatically.
   - To replace the standard Bluetooth menu bar icon, hold **⌘** and drag it out of the menu bar.

## Using Bluetooth Control

### <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-block-heading-dark.png"><img src="docs/images/feature-block-heading-light.png" width="32" height="32" align="absmiddle" alt=""></picture>Block auto-connect

Hover over a device and click <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-hand-inline-dark.png"><img src="docs/images/readme-hand-inline-light.png" width="20" height="20" align="absmiddle" alt="Block auto-connect"></picture> to block auto-connect. Use the same icon in the menu header to block all devices while preserving individual rules. To connect a blocked device, click its row in the menu or use its shortcut.

> **Note:** macOS has no per-device auto-connect switch. Bluetooth Control detects and disconnects unwanted connections just after they start, so a blocked device may connect briefly. Existing connections stay active until they disconnect.

Options in **Settings → General → Auto-connect blocking**

- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-bell-inline-dark.png"><img src="docs/images/readme-bell-inline-light.png" width="20" height="20" align="absmiddle" alt=""></picture> **Notify when blocked** — show a notification after a blocked device disconnects. Choose **Connect once** to allow connection this time. If macOS notifications are off, choose **Open Notifications…** there.
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-audio-inline-dark.png"><img src="docs/images/readme-audio-inline-light.png" width="20" height="20" align="absmiddle" alt=""></picture> **Check audio output after a block** — add a fallback check: if macOS selects the wrong output after a block, try once to restore the previous output, if available.

### <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-shortcuts-heading-dark.png"><img src="docs/images/feature-shortcuts-heading-light.png" width="32" height="32" align="absmiddle" alt=""></picture>Keyboard Shortcuts

In **Settings → Shortcuts**, assign shortcuts to connect devices, toggle Bluetooth, block auto-connect for all devices, or open and close the menu. Shortcuts work without Accessibility permission.

**Keyboard navigation:** In the menu, use ↑/↓ to select a device, Return to connect or disconnect, and Esc to close it.

### <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-sleep-dark.png"><img src="docs/images/feature-sleep-light.png" width="32" height="32" align="absmiddle" alt=""></picture>Sleep & Wake

In **Settings → Sleep & Wake**, turn Bluetooth off during sleep, restore previous connections, or connect selected devices after wake. All options are off by default and require the app to be running.

Wake connections skip blocked devices unless <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-hand-inline-dark.png"><img src="docs/images/readme-hand-inline-light.png" width="20" height="20" align="absmiddle" alt="Block auto-connect"></picture> **Allow wake connections despite blocking** is enabled. Turning Bluetooth off during sleep may prevent Apple Watch unlock.

### <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-status-heading-dark.png"><img src="docs/images/feature-status-heading-light.png" width="32" height="32" align="absmiddle" alt=""></picture>Menu bar status

The menu bar icon shows connection status and warnings. Hover over **Settings → General → Show Bluetooth status in menu bar** to preview its states.

- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-idle-dark.png"><img src="docs/images/readme-idle-light.png" width="36" height="24" align="absmiddle" alt=""></picture> No devices connected
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-connected-dark.png"><img src="docs/images/readme-connected-light.png" width="36" height="24" align="absmiddle" alt=""></picture> 2 devices connected
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-battery-dark.png"><img src="docs/images/readme-battery-light.png" width="36" height="24" align="absmiddle" alt=""></picture> Low battery
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-blocked-dark.png"><img src="docs/images/readme-blocked-light.png" width="36" height="24" align="absmiddle" alt=""></picture> Auto-connect blocked
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-off-dark.png"><img src="docs/images/readme-off-light.png" width="36" height="24" align="absmiddle" alt=""></picture> Bluetooth off
- <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-permission-dark.png"><img src="docs/images/readme-permission-light.png" width="36" height="24" align="absmiddle" alt=""></picture> Bluetooth access not allowed

Warnings replace the count. Hover over the icon to see the count and the devices with low battery or the most recently blocked auto-connect.
The auto-connect warning clears when the device reconnects through Bluetooth Control, including via **Connect once**.

When the hand becomes an <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-update-dark.png"><img src="docs/images/readme-update-light.png" width="36" height="24" align="absmiddle" alt=""></picture> **up arrow**, open the menu and choose **Update Available…** to see what’s new.
Choose **Install and Relaunch** to download the update and reopen the app automatically.

### <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-stack-inline-dark.png"><img src="docs/images/readme-stack-inline-light.png" width="32" height="32" align="absmiddle" alt=""></picture>Action pop-ups

Enable **Show action pop-ups** in **Settings → General** for more visibility into background actions triggered by shortcuts or when your Mac wakes.

### <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-pair-dark.png"><img src="docs/images/feature-pair-light.png" width="32" height="32" align="absmiddle" alt=""></picture>Pair a Bluetooth device

Put the accessory in pairing mode, then choose **More →** <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-pair-dark.png"><img src="docs/images/feature-pair-light.png" width="20" height="20" align="absmiddle" alt=""></picture> **Pair Device…** or press **⌘N** in the Bluetooth Control menu to open the macOS pairing window.

If you block auto-connect, pairing through Bluetooth Control allows the first connection. Your blocking rules apply again after the accessory disconnects.

## Help

[Open an issue](https://github.com/DzmitryTarashkevich/BluetoothControl/issues) with your macOS version and a description of the problem. To include a report, use **Settings → General → Troubleshooting → Export Diagnostics…**

## Development

Build a local app with the macOS Command Line Tools:

```sh
NO_INSTALL=1 sh build.sh
```

See the [build and release guide](docs/BUILD.md) and [product specification](SPEC.md) for details.

Bluetooth Control is free and open source under the [GNU GPLv3 or later](LICENSE). See the [copyright notice](COPYRIGHT).
