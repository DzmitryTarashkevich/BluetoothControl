#!/bin/sh
# Verify a release can use an externally held Ed25519 key without Keychain access.
set -eu
cd "$(dirname "$0")/../.."
umask 077
work=$(mktemp -d "$PWD/.build/sparkle-key-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
swift -e 'import CryptoKit; import Foundation; let k = Curve25519.Signing.PrivateKey(); try k.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8); print(k.publicKey.rawRepresentation.base64EncodedString())' "$work/key" > "$work/public"
public_key=$(cat "$work/public")
check() {
    SPARKLE_PRIVATE_KEY_FILE="$work/key" SPARKLE_KEY_ACCOUNT=nonexistent-test-account \
        SPARKLE_PUBLIC_KEY="$1" sh -c '. ./scripts/sparkle.sh; PREVIOUS_APPCAST=; MINIMUM_AUTOUPDATE_VERSION=; prepare_public_appcast'
}
check "$public_key"
if check 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' > "$work/output" 2>&1; then
    echo 'error: mismatched Sparkle key was accepted' >&2
    exit 1
fi
grep -Fq 'does not match SPARKLE_PUBLIC_KEY' "$work/output" || { cat "$work/output" >&2; exit 1; }
echo 'External Sparkle key preflight passed.'
