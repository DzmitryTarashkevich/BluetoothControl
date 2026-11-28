<div align="center">
  <h1><sup><img src="Resources/AppIconArtwork.png" width="72" align="middle" alt="App icon"></sup> Bluetooth Control</h1>
  <p>A lightweight menu bar app that gives you more control over Bluetooth on your Mac.</p>
  <p><a href="https://github.com/DzmitryTarashkevich/BluetoothControl/releases/tag/v1.0-rc.5"><img src="docs/images/view-releases.png" width="172" alt="View latest release"></a></p>
  <p>
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/bluetooth-menu.png">
      <img src="docs/images/bluetooth-menu-light.png" width="410" alt="Bluetooth Control opens below its menu bar icon. The Headphones row shows a shortcut and a stop sign for blocked auto-connect. Settings appears at the bottom.">
    </picture>
  </p>
  <p>
    <a href="#install"><img src="https://img.shields.io/badge/macOS%2014%2B-3d6a97?style=for-the-badge&amp;logo=apple&amp;logoColor=white" alt="Requires macOS 14 or later"></a>
    <a href="COPYRIGHT"><img src="https://img.shields.io/badge/GPLv3%2B-555555?style=for-the-badge&amp;logo=gnu&amp;logoColor=white" alt="GNU GPL version 3 or later"></a>
    <a href="https://github.com/sponsors/DzmitryTarashkevich"><img src="https://img.shields.io/badge/sponsor-%2330363D.svg?style=for-the-badge&amp;logo=GitHub-Sponsors&amp;logoColor=%23EA4AAA" alt="Support on GitHub Sponsors"></a>
    <a href="https://ko-fi.com/dzmitrytarashkevich"><img src="https://img.shields.io/badge/Ko--fi-%23F16061.svg?style=for-the-badge&amp;logo=ko-fi&amp;logoColor=white" alt="Support on Ko-fi"></a>
  </p>
</div>

## What you can do

- **[Block auto-connect](#block-auto-connect)** for paired devices and connect them only when you want.
- **[Toggle Bluetooth connections](#shortcuts)** with global shortcuts.
- **[Turn Bluetooth off during sleep](#sleep--wake)** and reconnect on wake.
- **[Show Bluetooth status in the menu bar](#menu-bar-status)**.

## Install

1. Download the ZIP from the [latest release](https://github.com/DzmitryTarashkevich/BluetoothControl/releases/tag/v1.0-rc.5), unzip it, and move **Bluetooth Control.app** to **Applications**.
2. Open the app and allow Bluetooth access.

## Using Bluetooth Control

Hover over or click **Settings** at the bottom right of the menu, then choose **App Settings** for the app or **Bluetooth Settings** for macOS. Turn on **General → Launch at login** to start the app when you log in.

In the menu, use ↑/↓ to select a device, Return to connect or disconnect, and Esc to close the menu.

### Block auto-connect

Hover over a device and click <img src="docs/images/auto-connect-control.png" width="20" height="20" alt="the stop-hand icon"> **Block auto-connect**. Click the device name or use its shortcut to connect or disconnect it yourself. The stop-hand icon in the header is **Block auto-connect for all devices**. Click it again to return to your individual rules.

Turn on **General → Notify when auto-connect is blocked** to get a notification with **Connect once** after the device disconnects. That action connects the device for the current session and keeps auto-connect blocked for future connections.

> macOS has no per-device auto-connect switch. Bluetooth Control detects and drops unwanted connections just after they start, so a blocked device may connect briefly. Turning on blocking leaves an existing connection active until it disconnects. To connect a blocked device yourself, use Bluetooth Control.

### Shortcuts

Go to **Settings → Shortcuts → Per device → Add shortcut**. Select a device and press your key combination when recording starts. Use the same shortcut to connect or disconnect that device from any app. The **Shortcuts** tab also has **Toggle last device**, **Toggle blocking for all devices**, **Toggle menu**, and **Toggle Bluetooth**.

Keyboard shortcuts work without Accessibility permission.

### Sleep & Wake

The **Sleep & Wake** tab in **Settings** has three independent options.

- **Turn Bluetooth off during sleep** disconnects all Bluetooth devices while the Mac sleeps. On wake, Bluetooth turns back on if it was on before sleep.
- **Restore connections after wake** reconnects devices that were connected just before sleep.
- **Always connect specific devices after wake** connects the devices you select after every wake.

These settings are off by default and work while the app is running. The two wake connection options can be used together. They skip blocked devices unless you enable **Allow wake connections despite blocking**. Turning Bluetooth off during sleep may prevent Apple Watch from unlocking your Mac.

<img src="docs/images/sleep-and-wake.png" width="440" alt="Sleep &amp; Wake settings showing separate switches for Bluetooth power, restoring connections, and reconnecting specific devices.">

### Menu bar status

The number on the icon shows your connected devices. A warning appears for low battery or when the app blocks an auto-connect attempt. In **General**, hover over **Show Bluetooth status in menu bar** to see examples, including Bluetooth off; move the pointer away to return to the current status. Switch it off for a plain icon. Hover over the icon to see the count and the devices with low battery or the most recently blocked auto-connect. The auto-connect warning clears when the device reconnects through Bluetooth Control, including via **Connect once**.

**General → Show action pop-ups** gives you on-screen feedback when a shortcut or a wake connection runs.

## Updates and help

- **Check for Updates…** in **Settings → General → Updates**, where you can also find the app version and build number. Builds with an update feed check automatically by default. Automatic installation is off by default, and you can turn it on in the same settings.
- **Still stuck?** [Open an issue](https://github.com/DzmitryTarashkevich/BluetoothControl/issues) with your macOS version and what happened. Use **Settings → General → Troubleshooting → Export Diagnostics…** to save a report.

## Development

[![Release candidate archive verified](https://img.shields.io/badge/RC%20archive%20verified-3d6a97?style=for-the-badge&logo=github&logoColor=white)](https://github.com/DzmitryTarashkevich/BluetoothControl/releases/tag/v1.0-rc.5)

With the macOS Command Line Tools installed, run `NO_INSTALL=1 sh build.sh` to build a local app bundle. See the [build and release guide](docs/BUILD.md) for signing, tests, and packaging, and the [product specification](SPEC.md) for detailed behavior.

Bluetooth Control is free and open source. See the [GNU General Public License](LICENSE) and [copyright notice](COPYRIGHT).
