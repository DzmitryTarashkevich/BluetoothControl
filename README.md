<div align="center">
  <h1><sup><img src="Resources/AppIconArtwork.png" width="72" align="middle" alt="App icon"></sup> Bluetooth Control</h1>
  <p>A lightweight Bluetooth menu for macOS with advanced controls for auto-connect, keyboard shortcuts, and sleep and wake.</p>
  <p><a href="https://github.com/DzmitryTarashkevich/BluetoothControl/releases/tag/v1.0-rc.3"><img src="docs/images/view-releases.png" width="172" alt="View latest release"></a></p>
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

- **[Control auto-connect](#auto-connect-and-manual-connections).** Keep devices paired, get notified when the app blocks a connection, and connect manually when needed.
- **[Connect with a shortcut](#keyboard-shortcuts).** Toggle your favorite device from any app.
- **[Set rules for sleep and wake](#sleep-and-wake).** Turn Bluetooth off during sleep and choose which devices reconnect when your Mac wakes.
- **[See Bluetooth status at a glance](#menu-bar-status).** The menu bar icon shows how many devices are connected and flags low battery or a blocked connection.

## Install

1. Download the ZIP from the [latest release](https://github.com/DzmitryTarashkevich/BluetoothControl/releases/tag/v1.0-rc.3), unzip it, and move **Bluetooth Control.app** to **Applications**.
2. Open the app and allow Bluetooth access.

## Using Bluetooth Control

Hover over or click **Settings** at the bottom right of the menu, then choose **App Settings** for the app or **Bluetooth Settings** for macOS. Turn on **General → Launch at login** to start the app when you log in.

### Auto-connect and manual connections

Hover over a device and click <img src="docs/images/auto-connect-control.png" width="20" height="20" alt="the stop-hand icon"> to block its auto-connect. Click the device name to connect or disconnect it yourself, or use its assigned shortcut. Use the same stop-hand icon in the header to block auto-connect for all devices. Turning it off restores your individual rules.

Turn on **General → Notify when auto-connect is blocked** to get a notification with **Connect once**. That action connects the device for the current session and keeps auto-connect blocked for future connections.

> macOS has no per-device auto-connect switch. Bluetooth Control detects and drops unwanted connections just after they start, so a blocked device may connect briefly. Turning on blocking leaves an existing connection active until it disconnects. To connect a blocked device yourself, use Bluetooth Control.

### Keyboard shortcuts

Go to **Settings → Shortcuts → Per device → Add shortcut**. Select a device, click **Click to record**, then press your key combination. Use the same shortcut to connect or disconnect that device from any app. You can also assign shortcuts to open the menu, toggle Bluetooth, or connect or disconnect the last-used device.

Keyboard shortcuts work without Accessibility permission.

### Sleep and wake

The **Sleep & Wake** tab in **Settings** has three independent options.

- **Turn Bluetooth off during sleep** disconnects all Bluetooth devices while the Mac sleeps. On wake, Bluetooth turns back on if it was on before sleep.
- **Restore connections after wake** reconnects devices that were connected just before sleep.
- **Always connect specific devices after wake** connects the devices you select after every wake.

These settings are off by default and work while the app is running. The two wake connection options can be used together. They skip blocked devices unless you enable **Allow blocked devices to connect after wake**. Turning Bluetooth off during sleep may prevent Apple Watch from unlocking your Mac.

<img src="docs/images/sleep-and-wake.png" width="440" alt="Sleep &amp; Wake settings showing separate switches for Bluetooth power, restoring connections, and reconnecting specific devices.">

### Menu bar status

The number on the icon shows your connected devices. A warning appears for low battery or when the app blocks an auto-connect attempt. In **General**, hover over **Show Bluetooth status in menu bar** to see examples, including Bluetooth off; move the pointer away to return to the current status. Switch it off for a plain icon.

**General → Show action pop-ups** gives you on-screen feedback when a shortcut or a wake connection runs.

## Updates and help

- **Check for updates** in **Settings → General → Updates**, where you can also find the app version and build number. Builds with an update feed check automatically by default. Automatic installation is off by default, and you can turn it on in the same settings.
- **Still stuck?** [Open an issue](https://github.com/DzmitryTarashkevich/BluetoothControl/issues) with your macOS version and what happened. You can export diagnostics from **Settings → General → Troubleshooting**.

## Development

[![Release candidate archive verified](https://img.shields.io/badge/RC%20archive%20verified-3d6a97?style=for-the-badge&logo=github&logoColor=white)](https://github.com/DzmitryTarashkevich/BluetoothControl/releases/tag/v1.0-rc.3)

With the macOS Command Line Tools installed, run `NO_INSTALL=1 sh build.sh` to build a local app bundle. See the [build and release guide](docs/BUILD.md) for signing, tests, and packaging, and the [product specification](SPEC.md) for detailed behavior.

Bluetooth Control is free and open source. See the [GNU General Public License](LICENSE) and [copyright notice](COPYRIGHT).
