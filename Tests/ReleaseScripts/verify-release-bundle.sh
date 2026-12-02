#!/bin/sh
# Exercise the release verifier with an existing universal self-signed app bundle.
set -eu
cd "$(dirname "$0")/../.."
[ "$#" -eq 2 ] || { echo "usage: $0 SELF_SIGNED_APP EXPECTED_SDK" >&2; exit 2; }
app=$1
sdk=$2
work=$(mktemp -d "$PWD/.build/release-verifier-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
if env -u BUILD_NUMBER sh release.sh >"$work/output" 2>&1 || ! grep -Fq 'BUILD_NUMBER is required' "$work/output"; then
    echo 'error: release without an explicit build number was not rejected' >&2
    exit 1
fi
codesign -d --extract-certificates="$work/certificate-" "$app" >/dev/null 2>&1
signer=$(openssl x509 -inform DER -in "$work/certificate-0" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')
verify() { sh scripts/verify-release-bundle.sh "$@"; }
expect_failure() {
    expected=$1
    shift
    if verify "$@" >"$work/output" 2>&1; then
        echo "error: verification unexpectedly passed: $expected" >&2
        exit 1
    fi
    grep -Fq "$expected" "$work/output" || { cat "$work/output" >&2; exit 1; }
}

verify "$app" self-signed "$sdk" "$signer" >"$work/output" 2>&1 || { cat "$work/output" >&2; exit 1; }
expect_failure 'signing certificate' "$app" self-signed "$sdk" 0000000000000000000000000000000000000000
expect_failure 'Developer ID' "$app" developer-id "$sdk" "$signer"
expect_failure 'SDK' "$app" self-signed 1.0 "$signer"

ditto "$app" "$work/missing.app"
mv "$work/missing.app/Contents/MacOS/BatteryProbe" "$work/missing-helper"
expect_failure 'BatteryProbe' "$work/missing.app" self-signed "$sdk" "$signer"

ditto "$app" "$work/debug.app"
codesign -d --entitlements - --xml "$work/debug.app" >"$work/debug.plist" 2>/dev/null
plutil -insert com\\.apple\\.security\\.get-task-allow -bool YES "$work/debug.plist"
codesign --force --sign - --options runtime --entitlements "$work/debug.plist" "$work/debug.app" >/dev/null 2>&1
expect_failure 'get-task-allow' "$work/debug.app" self-signed "$sdk" "$signer"

printf '%s\n' '{"jobId":"test-id","status":"Accepted","issues":null}' >"$work/notary.json"
python3 scripts/verify-notary-log.py "$work/notary.json" test-id
for content in \
    '{"jobId":"other-id","status":"Accepted","issues":null}' \
    '{"jobId":"test-id","status":"Accepted","issues":[{"severity":"warning"}]}' \
    '{"jobId":"test-id","status":"Accepted","issues":[{"severity":"error"}]}' \
    '{"jobId":"test-id","status":"Accepted"}' \
    '{invalid json'; do
    printf '%s\n' "$content" >"$work/notary.json"
    if python3 scripts/verify-notary-log.py "$work/notary.json" test-id >/dev/null 2>&1; then
        echo 'error: invalid notary log was accepted' >&2
        exit 1
    fi
done
echo 'Release verifier: valid bundle accepted; invalid signer, SDK, helper and debugger entitlement rejected.'
echo 'Notary log verifier: clean accepted log accepted; mismatches, issues and malformed logs rejected.'
