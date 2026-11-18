#!/bin/sh
# File transaction only; caller owns quitting, relaunch and visible acceptance.
set -eu
[ "$#" -eq 3 ] || { echo "usage: install-app.sh STAGED DEST BACKUP_ROOT" >&2; exit 2; }
stage=$1
destination=$2
backup_root=$3
[ -d "$stage/Contents" ] || { echo "error: staged bundle is missing" >&2; exit 1; }
codesign --verify --deep --strict "$stage"
expected_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$stage/Contents/Info.plist")
[ -n "$expected_id" ] || { echo "error: staged bundle has no identifier" >&2; exit 1; }
mkdir -p "$(dirname "$destination")" "$backup_root"
transaction=$(mktemp -d "$(dirname "$destination")/.BluetoothControl-install.XXXXXX")
backup=
moved_old=0
installed_new=0
succeeded=0
finish() {
    status=$?
    trap - EXIT HUP INT TERM
    if [ "$succeeded" -ne 1 ]; then
        if [ "$installed_new" -eq 1 ] && [ -e "$destination" ]; then
            if ! mv "$destination" "$transaction/failed.bundle"; then
                echo "error: failed replacement could not be moved away; recovery copy retained at $backup/previous.bundle" >&2
                status=1
            fi
        fi
        if [ "$moved_old" -eq 1 ]; then
            if [ -e "$destination" ]; then
                echo "error: destination is occupied; recovery copy retained at $backup/previous.bundle" >&2
                status=1
            elif mv "$backup/previous.bundle" "$destination"; then
                echo "Restored previous application: $destination" >&2
            else
                echo "error: recovery copy retained at $backup/previous.bundle" >&2
                status=1
            fi
        fi
    fi
    rm -rf "$transaction"
    if [ -n "$backup" ] && [ ! -e "$backup/previous.bundle" ]; then rm -rf "$backup"; fi
    exit "$status"
}
trap finish EXIT
trap 'exit 1' HUP INT TERM
candidate="$transaction/candidate.bundle"
ditto "$stage" "$candidate"
codesign --verify --deep --strict "$candidate"
if [ -e "$destination" ]; then
    existing_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")
    [ "$existing_id" = "$expected_id" ] || { echo "error: destination belongs to a different app" >&2; exit 1; }
    backup=$(mktemp -d "$backup_root/install.XXXXXX")
    {
        printf 'Owner: %s\n' "${INSTALL_OWNER:-build.sh}"
        printf 'Purpose: recover the previous installed application if replacement verification fails.\n'
        printf 'Cleanup condition: remove after successful user-visible verification of the replacement.\n'
        printf 'Source: %s\nCreated: %s\n' "$destination" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    } > "$backup/README.txt"
    mv "$destination" "$backup/previous.bundle"
    moved_old=1
fi
mv "$candidate" "$destination"
installed_new=1
codesign --verify --deep --strict "$destination"
actual_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist")
[ "$actual_id" = "$expected_id" ] || { echo "error: installed bundle identifier changed" >&2; exit 1; }
succeeded=1
printf 'Installed verified application: %s\n' "$destination"
if [ -n "$backup" ]; then printf 'Recovery backup: %s\n' "$backup"; fi
