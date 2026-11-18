#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
output=$(RELEASE_CHANNEL=self-signed SIGN_IDENTITY=- sh ./release.sh 2>&1) && { echo 'ad-hoc signer unexpectedly accepted'; exit 1; }
printf '%s\n' "$output" | grep -F 'self-signed release requires a persistent signing identity' >/dev/null
output=$(RELEASE_CHANNEL=self-signed SIGN_IDENTITY=0000000000000000000000000000000000000000 sh ./release.sh 2>&1) && { echo 'unexpected signer accepted'; exit 1; }
if [ -f release-signing-fingerprint ]; then
    printf '%s\n' "$output" | grep -F 'SIGN_IDENTITY does not match the pinned release fingerprint' >/dev/null
else
    printf '%s\n' "$output" | grep -F 'release-signing-fingerprint is required' >/dev/null
fi
output=$(APPCAST_URL=https://example.com/appcast.xml SPARKLE_PUBLIC_KEY= NO_INSTALL=1 sh ./build.sh 2>&1) &&
    { echo 'partial updater configuration unexpectedly accepted'; exit 1; }
printf '%s\n' "$output" | grep -F 'APPCAST_URL and SPARKLE_PUBLIC_KEY must be set together' >/dev/null
