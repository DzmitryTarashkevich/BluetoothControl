#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ -n "${VERSION:-}" ]; then
    value=$VERSION
elif [ -f VERSION ]; then
    value=$(cat VERSION)
else
    value=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
fi
case "$value" in
    ''|*[!0-9.]*) echo "error: release version must contain one to three numeric components" >&2; exit 1 ;;
esac
if ! printf '%s\n' "$value" | awk -F. 'NF < 1 || NF > 3 { exit 1 } { for (i = 1; i <= NF; i++) if ($i !~ /^[0-9]+$/) exit 1 }'; then
    echo "error: release version must contain one to three numeric components" >&2
    exit 1
fi
printf '%s\n' "$value"
