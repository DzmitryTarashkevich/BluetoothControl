#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
output=$(BUILD_NUMBER=1 RELEASE_PRERELEASE=1 RELEASE_CHANNEL=self-signed SIGN_IDENTITY=- sh ./release.sh 2>&1) && { echo 'obsolete preview flag unexpectedly accepted'; exit 1; }
printf '%s\n' "$output" | grep -F 'RELEASE_PRERELEASE is no longer supported' >/dev/null ||
    { echo 'obsolete preview flag did not give migration guidance'; exit 1; }
output=$(BUILD_NUMBER=1 RELEASE_PRIVATE_PREVIEW=1 RELEASE_CHANNEL=self-signed SIGN_IDENTITY=- sh ./release.sh 2>&1) && { echo 'ad-hoc signer unexpectedly accepted'; exit 1; }
printf '%s\n' "$output" | grep -F 'self-signed release requires a persistent signing identity' >/dev/null
output=$(BUILD_NUMBER=1 RELEASE_PRIVATE_PREVIEW=1 RELEASE_CHANNEL=self-signed SIGN_IDENTITY=0000000000000000000000000000000000000000 sh ./release.sh 2>&1) && { echo 'unexpected signer accepted'; exit 1; }
if [ -f release-signing-fingerprint ]; then
    printf '%s\n' "$output" | grep -F 'SIGN_IDENTITY does not match the pinned release fingerprint' >/dev/null
else
    printf '%s\n' "$output" | grep -F 'release-signing-fingerprint is required' >/dev/null
fi
output=$(APPCAST_URL=https://example.com/appcast.xml SPARKLE_PUBLIC_KEY= NO_INSTALL=1 sh ./build.sh 2>&1) &&
    { echo 'partial updater configuration unexpectedly accepted'; exit 1; }
printf '%s\n' "$output" | grep -F 'APPCAST_URL and SPARKLE_PUBLIC_KEY must be set together' >/dev/null

# A stable self-signed release must not silently ship with its updater disabled.
if [ -f release-signing-fingerprint ]; then
    work=$(mktemp -d "$PWD/.build/release-preflight.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    mkdir "$work/bin"
    printf '#!/bin/sh\necho STUB_SWIFT_INVOKED >&2\nexit 87\n' > "$work/bin/swift"
    chmod +x "$work/bin/swift"
    test_version="99.99.$$"
    output=$(PATH="$work/bin:$PATH" VERSION="$test_version" BUILD_NUMBER=1 RELEASE_PRIVATE_PREVIEW=0 RELEASE_CHANNEL=self-signed \
        SIGN_IDENTITY="$(cat release-signing-fingerprint)" APPCAST_URL= SPARKLE_PUBLIC_KEY= sh ./release.sh 2>&1) &&
        { echo 'stable self-signed release without updater unexpectedly accepted'; exit 1; }
    printf '%s\n' "$output" | grep -F 'APPCAST_URL and SPARKLE_PUBLIC_KEY must be set together' >/dev/null ||
        { printf '%s\n' "$output" >&2; exit 1; }
    # Existing private previews may still be built without a feed.
    output=$(PATH="$work/bin:$PATH" VERSION="$test_version" BUILD_NUMBER=1 RELEASE_PRIVATE_PREVIEW=1 RELEASE_CHANNEL=self-signed \
        SIGN_IDENTITY="$(cat release-signing-fingerprint)" APPCAST_URL= SPARKLE_PUBLIC_KEY= sh ./release.sh 2>&1) &&
        { echo 'stub compiler unexpectedly succeeded'; exit 1; }
    printf '%s\n' "$output" | grep -F 'STUB_SWIFT_INVOKED' >/dev/null ||
        { printf '%s\n' "$output" >&2; exit 1; }
fi
echo 'Release preflight checks passed.'
