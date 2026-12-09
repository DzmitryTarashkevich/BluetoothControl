#!/bin/sh
# Shared build and release settings for the pinned SwiftPM artifact.
SPARKLE_ARTIFACT_DIR="$PWD/.build/artifacts/sparkle/Sparkle"
SPARKLE_KEY_ACCOUNT="${SPARKLE_KEY_ACCOUNT:-bluetooth-control}"

sparkle_error() {
    echo "error: $*" >&2
    exit 1
}

require_https() {
    if ! printf '%s' "$1" | LC_ALL=C grep -Eq '^https://[[:alnum:]][[:alnum:].-]*(:[0-9]+)?/[^[:space:]?#]+$'; then
        sparkle_error "$2 must be an HTTPS URL"
    fi
}

validate_sparkle_config() {
    if [ -z "${APPCAST_URL:-}" ] || [ -z "${SPARKLE_PUBLIC_KEY:-}" ]; then
        sparkle_error "APPCAST_URL and SPARKLE_PUBLIC_KEY must be set together"
    fi
    require_https "$APPCAST_URL" APPCAST_URL
    if ! printf '%s' "$SPARKLE_PUBLIC_KEY" | LC_ALL=C grep -Eq '^[A-Za-z0-9+/]{43}=$'; then
        sparkle_error "SPARKLE_PUBLIC_KEY must be a base64-encoded Sparkle EdDSA public key"
    fi
}

require_build_number() {
    if ! printf '%s' "$1" | LC_ALL=C grep -Eq '^[1-9][0-9]{0,14}$'; then
        sparkle_error "$2 must be a positive integer of up to 15 digits"
    fi
}

sparkle_sign_update() {
    if [ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ]; then
        "$SPARKLE_ARTIFACT_DIR/bin/sign_update" --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" "$@"
    else
        "$SPARKLE_ARTIFACT_DIR/bin/sign_update" --account "$SPARKLE_KEY_ACCOUNT" "$@"
    fi
}

sparkle_generate_appcast() {
    if [ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ]; then
        "$SPARKLE_ARTIFACT_DIR/bin/generate_appcast" --ed-key-file "$SPARKLE_PRIVATE_KEY_FILE" "$@"
    else
        "$SPARKLE_ARTIFACT_DIR/bin/generate_appcast" --account "$SPARKLE_KEY_ACCOUNT" "$@"
    fi
}

appcast_value() {
    xmllint --nonet --xpath "string(/rss/channel/item[1]/$2)" "$1"
}

prepare_public_appcast() {
    # Inspect only a previously verified feed. generate_appcast keeps older items so
    # users who skip this release can still cross a major-version boundary later.
    if [ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ]; then
        actual_key="$(swift ./scripts/sparkle-public-key.swift "$SPARKLE_PRIVATE_KEY_FILE")" ||
            sparkle_error "cannot read SPARKLE_PRIVATE_KEY_FILE"
        [ "$actual_key" = "$SPARKLE_PUBLIC_KEY" ] || sparkle_error "private key does not match SPARKLE_PUBLIC_KEY"
    else
        [ "$("$SPARKLE_ARTIFACT_DIR/bin/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p)" = "$SPARKLE_PUBLIC_KEY" ] ||
            sparkle_error "the Keychain account $SPARKLE_KEY_ACCOUNT must match SPARKLE_PUBLIC_KEY"
    fi

    if [ -n "$PREVIOUS_APPCAST" ]; then
        sparkle_sign_update --verify "$PREVIOUS_APPCAST"
        previous_build="$(appcast_value "$PREVIOUS_APPCAST" "*[local-name()='version']")"
        require_build_number "$previous_build" "the previous public build number"
        [ "$BUILD_NUMBER" -gt "$previous_build" ] ||
            sparkle_error "BUILD_NUMBER must exceed the last public build ($previous_build)"
        previous_threshold="$(appcast_value "$PREVIOUS_APPCAST" "*[local-name()='minimumAutoupdateVersion']")"
        if [ -z "$MINIMUM_AUTOUPDATE_VERSION" ]; then
            MINIMUM_AUTOUPDATE_VERSION="$previous_threshold"
        elif [ -n "$previous_threshold" ] && [ "$MINIMUM_AUTOUPDATE_VERSION" -lt "$previous_threshold" ]; then
            sparkle_error "MINIMUM_AUTOUPDATE_VERSION cannot go below the last public threshold ($previous_threshold)"
        fi
    fi
}

generate_public_appcast() (
    archive="$1"
    appcast_dir="$(dirname "$archive")"
    if [ -n "$PREVIOUS_APPCAST" ]; then
        cp "$PREVIOUS_APPCAST" "$appcast_dir/appcast.xml"
    fi
    cp "$RELEASE_NOTES" "${archive%.zip}.${RELEASE_NOTES##*.}"
    set -- --versions "$BUILD_NUMBER" \
        --maximum-deltas 0 --maximum-versions 0 --embed-release-notes \
        --download-url-prefix "${UPDATE_DOWNLOAD_URL_PREFIX%/}/"
    if [ -n "$MINIMUM_AUTOUPDATE_VERSION" ]; then
        set -- "$@" --major-version "$MINIMUM_AUTOUPDATE_VERSION"
    fi
    sparkle_generate_appcast "$@" "$appcast_dir"
    appcast="$appcast_dir/appcast.xml"
    [ "$(appcast_value "$appcast" "*[local-name()='version']")" = "$BUILD_NUMBER" ] ||
        sparkle_error "the generated appcast is missing the new build"
    expected_url="${UPDATE_DOWNLOAD_URL_PREFIX%/}/${archive##*/}"
    [ "$(appcast_value "$appcast" "enclosure/@url")" = "$expected_url" ] ||
        sparkle_error "the generated appcast points to the wrong archive"
    sparkle_sign_update --verify "$appcast"
    signature="$(appcast_value "$appcast" "enclosure/@*[local-name()='edSignature']")"
    sparkle_sign_update --verify "$archive" "$signature"
)
