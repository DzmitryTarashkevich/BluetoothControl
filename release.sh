#!/bin/sh
# Create a universal distribution archive. Self-signed releases are not notarized.
#
# For self-signed releases set RELEASE_CHANNEL=self-signed and SIGN_IDENTITY
# to the fingerprint in release-signing-fingerprint. Public releases require
# APPCAST_URL and SPARKLE_PUBLIC_KEY; Developer ID also requires NOTARY_PROFILE.
set -eu

cd "$(dirname "$0")"
. ./scripts/sparkle.sh

die() {
    echo "error: $*" >&2
    exit 1
}

[ -n "${BUILD_NUMBER:-}" ] || die "BUILD_NUMBER is required; choose a positive build number"
require_build_number "$BUILD_NUMBER" BUILD_NUMBER
RELEASE_CHANNEL="${RELEASE_CHANNEL:-developer-id}"
[ -z "${RELEASE_PRERELEASE+x}" ] || die "RELEASE_PRERELEASE is no longer supported; use RELEASE_PRIVATE_PREVIEW=1 for a private feedless preview"
RELEASE_PRIVATE_PREVIEW="${RELEASE_PRIVATE_PREVIEW:-0}"
case "$RELEASE_PRIVATE_PREVIEW" in 0|1) ;; *) die "RELEASE_PRIVATE_PREVIEW must be 0 or 1" ;; esac
case "$RELEASE_CHANNEL" in
    self-signed)
        [ -n "${SIGN_IDENTITY:-}" ] && [ "$SIGN_IDENTITY" != "-" ] || die "self-signed release requires a persistent signing identity"
        [ -f release-signing-fingerprint ] || die "release-signing-fingerprint is required; establish and back up the release identity first"
        expected_identity="$(tr -d '[:space:]' < release-signing-fingerprint)"
        [ "$SIGN_IDENTITY" = "$expected_identity" ] || die "SIGN_IDENTITY does not match the pinned release fingerprint"
        [ "${#expected_identity}" -eq 40 ] || die "invalid release fingerprint"
        case "$expected_identity" in *[!0-9A-F]*) die "invalid release fingerprint" ;; esac
        if [ "$RELEASE_PRIVATE_PREVIEW" = 0 ]; then validate_sparkle_config; fi
        SIGN_TIMESTAMP=--timestamp=none
        REQUIRE_LIBRARY_VALIDATION=0
        ;;
    developer-id)
        [ -n "${SIGN_IDENTITY:-}" ] && [ "$SIGN_IDENTITY" != "-" ] || die "SIGN_IDENTITY is required (a Developer ID Application certificate)."
        [ -n "${NOTARY_PROFILE:-}" ] || die "NOTARY_PROFILE is required (a stored notarytool keychain profile)."
        validate_sparkle_config
        SIGN_TIMESTAMP=--timestamp
        REQUIRE_LIBRARY_VALIDATION=1
        ;;
    *) die "unknown RELEASE_CHANNEL: $RELEASE_CHANNEL" ;;
esac

matching_identities="$(security find-identity -v -p codesigning |
    awk -v identity="$SIGN_IDENTITY" -v channel="$RELEASE_CHANNEL" \
        'index($0, identity) && (channel != "developer-id" || /"Developer ID Application: /) { print $2 }')"
[ -n "$matching_identities" ] || die "signing identity not found or not trusted for code signing: $SIGN_IDENTITY"
[ "$(printf '%s\n' "$matching_identities" | wc -l | tr -d ' ')" -eq 1 ] || die "SIGN_IDENTITY matches more than one certificate; use its fingerprint"
signer_fingerprint="$matching_identities"

VERSION="$(sh ./scripts/release-version.sh)"

release_sdk="${SDKROOT:-}"
if [ -z "$release_sdk" ] && [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
    release_sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
expected_sdk="$(xcrun --sdk "${release_sdk:-macosx}" --show-sdk-version)"
APP_NAME="Bluetooth Control"
APP_PATH=".build/$APP_NAME.app"
DIST_DIR="dist"
if [ "$RELEASE_PRIVATE_PREVIEW" = 1 ]; then
    OUTPUT_DIR="$DIST_DIR"
    ZIP_PATH="$OUTPUT_DIR/BluetoothControl-$VERSION.zip"
else
    OUTPUT_DIR="$DIST_DIR/v$VERSION"
    ZIP_PATH="$OUTPUT_DIR/BluetoothControl.zip"
fi
[ ! -e "$ZIP_PATH" ] || die "release archive already exists: $ZIP_PATH"

if [ "$RELEASE_PRIVATE_PREVIEW" = 0 ]; then
    require_https "${UPDATE_DOWNLOAD_URL_PREFIX:-}" UPDATE_DOWNLOAD_URL_PREFIX
    [ -f "${RELEASE_NOTES:-}" ] || die "RELEASE_NOTES must name the public release notes file"
    case "$RELEASE_NOTES" in *.md|*.html|*.txt) ;; *) die "RELEASE_NOTES must be .md, .html or .txt" ;; esac
    PREVIOUS_APPCAST="${PREVIOUS_APPCAST:-}"
    if [ -z "$PREVIOUS_APPCAST" ] && [ -f "$DIST_DIR/appcast.xml" ]; then
        PREVIOUS_APPCAST="$DIST_DIR/appcast.xml"
    fi
    [ -z "$PREVIOUS_APPCAST" ] || [ -f "$PREVIOUS_APPCAST" ] || die "PREVIOUS_APPCAST does not exist"
    MINIMUM_AUTOUPDATE_VERSION="${MINIMUM_AUTOUPDATE_VERSION:-}"
    if [ -n "$MINIMUM_AUTOUPDATE_VERSION" ]; then
        require_build_number "$MINIMUM_AUTOUPDATE_VERSION" MINIMUM_AUTOUPDATE_VERSION
        [ "$MINIMUM_AUTOUPDATE_VERSION" -le "$BUILD_NUMBER" ] || die "MINIMUM_AUTOUPDATE_VERSION exceeds BUILD_NUMBER"
    fi
fi

echo ">> building universal release $VERSION ($BUILD_NUMBER)"
NO_INSTALL=1 \
SIGN_IDENTITY="$SIGN_IDENTITY" \
SIGN_TIMESTAMP="$SIGN_TIMESTAMP" \
REQUIRE_LIBRARY_VALIDATION="$REQUIRE_LIBRARY_VALIDATION" \
SIGN_NESTED=1 \
STRIP_RELEASE_DEBUG=1 \
VERSION="$VERSION" \
BUILD_NUMBER="$BUILD_NUMBER" \
SWIFT_BUILD_ARGS="--arch arm64 --arch x86_64" \
sh ./build.sh

sh ./scripts/verify-release-bundle.sh "$APP_PATH" "$RELEASE_CHANNEL" "$expected_sdk" "$signer_fingerprint"

if [ "$RELEASE_PRIVATE_PREVIEW" = 0 ]; then
    prepare_public_appcast
fi

WORK_DIR="$(mktemp -d "$PWD/.build/updater-release.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
trap 'exit 1' HUP INT TERM
WORK_ZIP="$WORK_DIR/${ZIP_PATH##*/}"
echo ">> creating release archive"
ditto -c -k --keepParent "$APP_PATH" "$WORK_ZIP"

if [ "$RELEASE_CHANNEL" = developer-id ]; then
    ditto -x -k "$WORK_ZIP" "$WORK_DIR/submitted"
    sh ./scripts/verify-release-bundle.sh "$WORK_DIR/submitted/$APP_NAME.app" "$RELEASE_CHANNEL" "$expected_sdk" "$signer_fingerprint"
    echo ">> submitting for notarization"
    xcrun notarytool submit "$WORK_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait \
        --output-format json > "$WORK_DIR/submission.json" ||
        [ -s "$WORK_DIR/submission.json" ] || die "notarization submission failed"
    submission_id="$(plutil -extract id raw -o - "$WORK_DIR/submission.json")" ||
        die "notarization did not return a submission ID"
    xcrun notarytool log "$submission_id" --keychain-profile "$NOTARY_PROFILE" "$WORK_DIR/notary-log.json"
    cat "$WORK_DIR/notary-log.json"
    [ "$(plutil -extract status raw -o - "$WORK_DIR/submission.json")" = Accepted ] ||
        die "Apple did not accept notarization submission $submission_id"
    python3 ./scripts/verify-notary-log.py "$WORK_DIR/notary-log.json" "$submission_id"

    echo ">> stapling notarization ticket"
    xcrun stapler staple "$APP_PATH"
    rm "$WORK_ZIP"
    ditto -c -k --keepParent "$APP_PATH" "$WORK_ZIP"
else
    echo ">> self-signed release: not notarized; Gatekeeper approval is required"
fi

ditto -x -k "$WORK_ZIP" "$WORK_DIR/extracted"
sh ./scripts/verify-release-bundle.sh "$WORK_DIR/extracted/$APP_NAME.app" "$RELEASE_CHANNEL" "$expected_sdk" "$signer_fingerprint"
if [ "$RELEASE_CHANNEL" = developer-id ]; then
    xcrun stapler validate "$WORK_DIR/extracted/$APP_NAME.app"
    syspolicy_check distribution "$WORK_DIR/extracted/$APP_NAME.app"
fi
if [ "$RELEASE_PRIVATE_PREVIEW" = 0 ]; then
    generate_public_appcast "$WORK_ZIP"
fi

mkdir -p "$OUTPUT_DIR"
mv -n "$WORK_ZIP" "$ZIP_PATH"
[ ! -e "$WORK_ZIP" ] || die "release archive already exists: $ZIP_PATH"
if [ -f "$WORK_DIR/appcast.xml" ]; then
    mv "$WORK_DIR/appcast.xml" "$OUTPUT_DIR/appcast.xml"
    echo ">> signed public feed: $OUTPUT_DIR/appcast.xml"
fi
echo ">> release archive: $ZIP_PATH"
shasum -a 256 "$ZIP_PATH"
