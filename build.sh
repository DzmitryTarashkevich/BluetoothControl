#!/bin/sh
# Build Bluetooth Control into a signed .app and optionally install it to /Applications.
#
#   sh build.sh             # build + sign + install to /Applications
#   NO_INSTALL=1 sh build.sh # build + sign the staged .app only
#
# The bundle is intentionally NOT left in the project folder (otherwise
# LaunchServices sees two copies and shows two tray icons). The single working
# copy lives in /Applications. SMAppService (launch at login) also needs a
# stable path.
set -eu

cd "$(dirname "$0")"
. ./scripts/sparkle.sh
if [ -n "${APPCAST_URL:-}${SPARKLE_PUBLIC_KEY:-}" ]; then
    validate_sparkle_config
fi

BIN_NAME=BluetoothControl          # binary name = SPM target name = CFBundleExecutable
APP_NAME="Bluetooth Control"       # display name of the .app
APP_BUNDLE_ID="io.github.dzmitrytarashkevich.bluetoothcontrol"
DEST="/Applications/$APP_NAME.app"
STAGE=".build/$APP_NAME.app"      # temporary staging dir, not registered
if [ -z "${SIGN_IDENTITY:-}" ] && [ -f .signing-identity ]; then
    SIGN_IDENTITY="$(cat .signing-identity)"
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" = "-" ] || { [ -f release-signing-fingerprint ] && [ "$SIGN_IDENTITY" = "$(tr -d '[:space:]' < release-signing-fingerprint)" ]; }; then
    SIGN_TIMESTAMP="${SIGN_TIMESTAMP:---timestamp=none}"
else
    SIGN_TIMESTAMP="${SIGN_TIMESTAMP:---timestamp}"
fi
NO_INSTALL="${NO_INSTALL:-0}"
SWIFT_BUILD_ARGS="${SWIFT_BUILD_ARGS:-}"
VERSION="$(sh ./scripts/release-version.sh)"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || date -u +%Y%m%d%H%M%S)}"

# macOS 27's Command Line Tools currently omit the SwiftUI macro plugin.
# Callers may override this choice with SDKROOT.
if [ -z "${SDKROOT:-}" ] && [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
    export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi

if [ -n "${SDKROOT:-}" ]; then
    echo ">> using SDKROOT=$SDKROOT"
    # Record the actual SDK so macOS uses current native control styles. Keep the
    # deployment target in sync with Package.swift.
    SDK_VERSION="$(xcrun --sdk "$SDKROOT" --show-sdk-version)"
    SWIFT_BUILD_ARGS="$SWIFT_BUILD_ARGS -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker $SDK_VERSION"
fi

build_binaries() {
    echo ">> swift build -c release $* $SWIFT_BUILD_ARGS" >&2
    # SWIFT_BUILD_ARGS is a whitespace-separated set of SwiftPM flags.
    # shellcheck disable=SC2086
    swift build -c release "$@" $SWIFT_BUILD_ARGS >&2 || return
    # shellcheck disable=SC2086
    swift build -c release "$@" $SWIFT_BUILD_ARGS --show-bin-path
}

if [ "${UNIVERSAL_BUILD:-0}" = 1 ]; then
    # SwiftPM needs full Xcode when both architectures are requested together.
    arm64_dir="$(build_binaries --arch arm64)"
    x86_64_dir="$(build_binaries --arch x86_64)"
    bin_dir="$PWD/.build/universal-release"
    mkdir -p "$bin_dir"
    for executable in "$BIN_NAME" BatteryProbe; do
        lipo -create "$arm64_dir/$executable" "$x86_64_dir/$executable" -output "$bin_dir/$executable"
    done
else
    bin_dir="$(build_binaries)"
fi

echo ">> assembling bundle (staging)"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$bin_dir/$BIN_NAME" "$STAGE/Contents/MacOS/$BIN_NAME"
cp "$bin_dir/BatteryProbe" "$STAGE/Contents/MacOS/BatteryProbe"
if [ "${STRIP_RELEASE_DEBUG:-0}" = 1 ]; then
    # SwiftPM linker debug records contain absolute paths from the build machine.
    /usr/bin/strip -S "$STAGE/Contents/MacOS/$BIN_NAME" "$STAGE/Contents/MacOS/BatteryProbe"
fi
cp Resources/Info.plist "$STAGE/Contents/Info.plist"
mkdir -p "$STAGE/Contents/Frameworks"
SPARKLE="$STAGE/Contents/Frameworks/Sparkle.framework"
ditto "$SPARKLE_ARTIFACT_DIR/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$SPARKLE"
cp "$SPARKLE_ARTIFACT_DIR/LICENSE" "$STAGE/Contents/Resources/Sparkle-LICENSE.txt"
if [ -n "${APPCAST_URL:-}" ]; then
    plutil -insert SUFeedURL -string "$APPCAST_URL" "$STAGE/Contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$STAGE/Contents/Info.plist"
fi
if [ -n "${VERSION:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$STAGE/Contents/Info.plist"
fi
if [ -n "${BUILD_NUMBER:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$STAGE/Contents/Info.plist"
fi
# Optional icons (system SF Symbol used if absent):
#   Resources/AppIcon.icns           — app icon (Launchpad/Finder), see ICON.md
#   Resources/trayTemplate.png       — custom menu-bar icon (monochrome template)
#   Resources/trayHand.png           — high-resolution hand artwork for direct drawing
#   Resources/btSettingsTemplate.png — footer "system Bluetooth settings" icon (monochrome template)
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"
cp Resources/trayTemplate*.png "$STAGE/Contents/Resources/" 2>/dev/null || true
[ -f Resources/trayHand.png ] && cp Resources/trayHand.png "$STAGE/Contents/Resources/trayHand.png"
cp Resources/btSettingsTemplate*.png "$STAGE/Contents/Resources/" 2>/dev/null || true

echo ">> signing bundle with $SIGN_IDENTITY"
SPARKLE_VERSION="$SPARKLE/Versions/Current"
for component in "$SPARKLE_VERSION"/XPCServices/*.xpc "$SPARKLE_VERSION/Autoupdate" "$SPARKLE_VERSION/Updater.app" "$SPARKLE"; do
    codesign --force --sign "$SIGN_IDENTITY" --options runtime "$SIGN_TIMESTAMP" "$component"
done
if [ "${SIGN_NESTED:-1}" = "1" ]; then
    codesign --force --sign "$SIGN_IDENTITY" --options runtime ${SIGN_TIMESTAMP:---timestamp} "$STAGE/Contents/MacOS/BatteryProbe"
fi
sign_app() {
    codesign --force --sign "$SIGN_IDENTITY" --options runtime "$SIGN_TIMESTAMP" \
        --entitlements "$1" "$STAGE"
}
sign_app Resources/BluetoothControl.entitlements
app_signature="$(codesign -dvv "$STAGE" 2>&1)"
if printf '%s\n' "$app_signature" | grep -Fxq 'TeamIdentifier=not set'; then
    [ "${REQUIRE_LIBRARY_VALIDATION:-0}" = 0 ] ||
        sparkle_error "this build requires a signing identity with an Apple Team ID"
    # Self-signed and ad-hoc identities have no Apple Team ID. Library validation
    # would reject the bundled Sparkle dylib even when both signatures match.
    local_signing="$(mktemp -d "$PWD/.build/local-signing.XXXXXX")"
    trap 'rm -rf "$local_signing"' EXIT
    trap 'exit 1' HUP INT TERM
    cp Resources/BluetoothControl.entitlements "$local_signing/entitlements.plist"
    plutil -insert com\\.apple\\.security\\.cs\\.disable-library-validation -bool YES "$local_signing/entitlements.plist"
    sign_app "$local_signing/entitlements.plist"
    rm -rf "$local_signing"
    trap - EXIT HUP INT TERM
fi

codesign --verify --deep --strict "$STAGE"

if [ "$NO_INSTALL" = "1" ]; then
    echo "Staged signed bundle: $STAGE"
    exit 0
fi

echo ">> installing to /Applications"
echo ">> stopping installed app, if running"
osascript -e "tell application id \"$APP_BUNDLE_ID\" to quit" 2>/dev/null || true
pkill -x "$BIN_NAME" 2>/dev/null || true
if ! sh ./scripts/install-app.sh "$STAGE" "$DEST" "$PWD/.build/install-backups"; then
    echo "error: install failed; relaunching the previous application if restored" >&2
    if [ -d "$DEST" ] && codesign --verify --deep --strict "$DEST"; then
        open "$DEST"
    fi
    exit 1
fi

echo ">> relaunching"
set --
if [ "${BTGATE_OPEN_MENU_ON_LAUNCH:-0}" = "1" ]; then
    set -- "$@" --env BTGATE_OPEN_MENU_ON_LAUNCH=1
fi
if [ "${BTGATE_OPEN_SETTINGS_ON_LAUNCH:-0}" = "1" ]; then
    set -- "$@" --env BTGATE_OPEN_SETTINGS_ON_LAUNCH=1
fi
if [ -n "${BTGATE_SETTINGS_MAX_HEIGHT:-}" ]; then
    set -- "$@" --env "BTGATE_SETTINGS_MAX_HEIGHT=$BTGATE_SETTINGS_MAX_HEIGHT"
fi
if [ "${BTGATE_VISUAL_DARK:-0}" = "1" ]; then
    set -- "$@" --env BTGATE_VISUAL_DARK=1
fi
open "$@" "$DEST"

echo
echo "Installed and relaunched $DEST"
echo "Logs: ~/Library/Logs/Bluetooth Control/events-v2.log"
