<div align="center">
  <img src="Resources/AppIconArtwork.png" width="112" alt="Bluetooth Control app icon">
  <h1>Bluetooth Control</h1>
  <p><strong>Control your Bluetooth devices.</strong></p>
  <p>A familiar Bluetooth menu for macOS with auto-connect rules, keyboard shortcuts, and sleep and wake controls.</p>
  <p><a href="https://github.com/DzmitryTarashkevich/BluetoothControl/releases">Download for Mac</a> · macOS 14+ · Apple silicon and Intel</p>
  <img src="docs/images/bluetooth-menu.jpg" width="308" alt="Bluetooth Control menu with example devices. Headphones have auto-connect blocked and a keyboard shortcut assigned.">
</div>

## What you can do

- **Control auto-connect.** Keep your headphones paired and connect them on your terms.
- **Connect and disconnect with a shortcut.** Assign a key combination to the devices you use most.
- **Set rules for sleep and wake.** Turn Bluetooth off while your Mac sleeps and choose which devices reconnect when it wakes.

## Install and get started

1. Download the ZIP from [GitHub Releases](https://github.com/DzmitryTarashkevich/BluetoothControl/releases), unzip it, and move **Bluetooth Control.app** to **Applications**.
2. Open the app and allow Bluetooth access. Click the Bluetooth Control icon in the menu bar to see your paired devices.
3. Hover over your headphones and click the hand icon to block auto-connect. To connect them yourself, click their name. Click it again to disconnect.

## Using Bluetooth Control

Click the gear at the bottom right of the menu to open the app’s **Settings**. Turn on **General → Launch at login** to start the app when you log in.

### Auto-connect and temporary exceptions

Use the hand icon beside a device to change its rule, or the hand icon in the header to block auto-connect for all devices. When you turn off the all-devices rule, your individual rules apply again.

Turn on **General → Notify when auto-connect is blocked** to get a notification with **Connect once** and **Allow for 1 hour**. For a one-hour exception directly in the menu, turn on **General → Enable 1-hour auto-connect option**, then hover over the blocked device and click the pause icon. Click it again to end the allowance early.

### Keyboard shortcuts

Go to **Settings → Shortcuts → Per device → Add shortcut**. Select a device, click **Click to record**, then press your key combination. Use the same shortcut to connect or disconnect that device from any app. You can also assign shortcuts to open the menu, toggle Bluetooth, or connect or disconnect the last-used device.

Keyboard shortcuts work without Accessibility permission.

### Sleep and wake

The **Sleep & Wake** tab in **Settings** has three independent options.

- **Turn Bluetooth off during sleep** disconnects all Bluetooth devices while the Mac sleeps. On wake, Bluetooth turns back on if it was on before sleep.
- **Restore connections after wake** reconnects devices that were connected just before sleep.
- **Always connect specific devices after wake** connects the devices you select after every wake.

These settings are off by default and work while the app is running. The two wake connection options can be used together. They skip blocked devices unless you enable **Allow blocked devices to connect after wake**. Turning Bluetooth off during sleep may prevent Apple Watch from unlocking your Mac.

## How it works

macOS starts the connection first. When a blocked device auto-connects, Bluetooth Control detects it and disconnects it, so you may see a brief connection. Your device stays paired. If it was already connected when you enabled blocking, it stays connected until it disconnects.

To connect a blocked device on purpose, use the Bluetooth Control menu or your assigned shortcut. A connection started in Control Center, System Settings, or from the device itself can look like an auto-connection to the app and be disconnected.

## Updates and help

- **Check for updates** in **Settings → General → Updates**. Release builds check automatically by default. Automatic installation is off by default, and you can turn it on in the same settings.
- **Device missing?** Check that Bluetooth is on and the device is paired in macOS. If the app shows **Open Privacy Settings**, use it to grant Bluetooth access.
- **Still stuck?** [Open an issue](https://github.com/DzmitryTarashkevich/BluetoothControl/issues) with your macOS version and what happened. You can export diagnostics from **Settings → General → Troubleshooting**.

## Development

With the macOS Command Line Tools installed, run `NO_INSTALL=1 sh build.sh` to build a local app bundle. See the [build and release guide](docs/BUILD.md) for signing, tests, and packaging, and the [product specification](SPEC.md) for detailed behavior.

Bluetooth Control is free and open source. See the [GNU General Public License](LICENSE) and [copyright notice](COPYRIGHT).
