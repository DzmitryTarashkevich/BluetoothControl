#!/bin/sh
# Verify the actual release bundle before submission and after ZIP extraction.
set -eu
[ "$#" -eq 4 ] || { echo "usage: $0 APP_PATH CHANNEL EXPECTED_SDK SIGNER_FINGERPRINT" >&2; exit 2; }
app=$1
channel=$2
expected_sdk=$3
signer=$4
case "$channel" in self-signed|developer-id) ;; *) echo "error: unknown release channel" >&2; exit 1 ;; esac
case "$expected_sdk" in ''|*[!0-9.]*) echo "error: invalid expected SDK" >&2; exit 1 ;; esac
[ "${#signer}" -eq 40 ] || { echo "error: invalid signer fingerprint" >&2; exit 1; }
case "$signer" in *[!0-9A-F]*) echo "error: invalid signer fingerprint" >&2; exit 1 ;; esac
die() { echo "error: $*" >&2; exit 1; }

main="$app/Contents/MacOS/BluetoothControl"
helper="$app/Contents/MacOS/BatteryProbe"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
version="$sparkle/Versions/Current"
[ -f "$main" ] || die "BluetoothControl executable is missing"
[ -f "$helper" ] || die "BatteryProbe executable is missing"
[ -d "$sparkle" ] || die "Sparkle framework is missing"

work=$(mktemp -d "${PWD}/.build/verify-release.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
codesign --verify --deep --strict "$app" || die "bundle signature is invalid"

app_info=$(codesign -dvv "$app" 2>&1) || die "cannot inspect app signature"
team=$(printf '%s\n' "$app_info" | sed -n 's/^TeamIdentifier=//p')
authority=$(printf '%s\n' "$app_info" | sed -n 's/^Authority=//p' | head -1)
if [ "$channel" = developer-id ]; then
    printf '%s\n' "$app_info" | grep -q '^Authority=Developer ID Application: ' || die "app is not signed with Developer ID Application"
    [ -n "$team" ] && [ "$team" != 'not set' ] || die "Developer ID Team Identifier is missing"
fi

check_component() {
    component=$1
    [ -e "$component" ] || die "signed component is missing: $component"
    codesign --verify --strict "$component" || die "invalid signature: $component"
    info=$(codesign -dvv "$component" 2>&1) || die "cannot inspect signature: $component"
    printf '%s\n' "$info" | grep -Eq 'flags=.*\(.*runtime.*\)' || die "Hardened Runtime is missing: $component"
    if [ "$channel" = developer-id ]; then
        printf '%s\n' "$info" | grep -q '^Authority=Developer ID Application: ' || die "Developer ID signer is missing: $component"
        printf '%s\n' "$info" | grep -Fqx "TeamIdentifier=$team" || die "Developer ID Team Identifier differs: $component"
        printf '%s\n' "$info" | grep -q '^Timestamp=' || die "secure timestamp is missing: $component"
    fi
    codesign -d --entitlements - --xml "$component" >"$work/entitlements.plist" 2>/dev/null || die "cannot inspect entitlements: $component"
    if [ -s "$work/entitlements.plist" ]; then
        debug=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$work/entitlements.plist" 2>/dev/null || true)
        [ "$debug" != true ] || die "get-task-allow must not be enabled: $component"
    fi
    [ -n "$authority" ] || die "release signing certificate is missing: $component"
    printf '%s\n' "$info" | grep -Fqx "Authority=$authority" || die "signing authority differs: $component"
    codesign -d --extract-certificates="$work/certificate-" "$component" >/dev/null 2>&1 || die "cannot extract signing certificate: $component"
    fingerprint=$(openssl x509 -inform DER -in "$work/certificate-0" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':') || die "cannot inspect signing certificate: $component"
    [ "$fingerprint" = "$signer" ] || die "signing certificate differs from selected identity: $component"
}

check_component "$app"
cp "$work/entitlements.plist" "$work/app-entitlements.plist"
[ -s "$work/app-entitlements.plist" ] || die "app Bluetooth entitlement is missing"
bluetooth=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.bluetooth' "$work/app-entitlements.plist" 2>/dev/null || true)
[ "$bluetooth" = true ] || die "app Bluetooth entitlement is missing"
for key in $(/usr/libexec/PlistBuddy -c Print "$work/app-entitlements.plist" | sed -n 's/^[[:space:]]*\([^ =][^ =]*\) = .*/\1/p'); do
    case "$key" in
        com.apple.security.device.bluetooth) ;;
        com.apple.security.cs.disable-library-validation)
            [ "$channel" = self-signed ] || die "Developer ID build must retain library validation" ;;
        *) die "unexpected app entitlement: $key" ;;
    esac
done

check_component "$helper"
check_component "$version/Autoupdate"
check_component "$version/Updater.app"
check_component "$version/XPCServices/Downloader.xpc"
check_component "$version/XPCServices/Installer.xpc"
check_component "$sparkle"

for binary in "$main" "$helper"; do
    if LC_ALL=C /usr/bin/strings < "$binary" | LC_ALL=C grep -E '/(Users|home)/[^/[:space:]]+/' >/dev/null; then
        die "local home-directory paths are embedded in ${binary##*/}"
    fi
    for arch in arm64 x86_64; do
        lipo "$binary" -verify_arch "$arch" || die "missing $arch architecture: $binary"
        build_info=$(vtool -arch "$arch" -show-build "$binary") || die "cannot inspect SDK: $binary ($arch)"
        sdk=$(printf '%s\n' "$build_info" | awk '$1 == "sdk" { print $2; exit }')
        minimum=$(printf '%s\n' "$build_info" | awk '$1 == "minos" { print $2; exit }')
        [ "$sdk" = "$expected_sdk" ] || die "SDK $sdk does not match expected $expected_sdk: $binary ($arch)"
        [ "$minimum" = 14.0 ] || die "unexpected minimum macOS $minimum: $binary ($arch)"
    done
done
echo "Release bundle verified: $channel, arm64/x86_64, SDK $expected_sdk, signatures and entitlements."
