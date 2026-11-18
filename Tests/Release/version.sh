#!/bin/sh
set -eu

cd "$(dirname "$0")/../.."
ROOT="$PWD/.build/release-version-test.$$"
SCRIPT="$PWD/scripts/release-version.sh"
cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$ROOT/scripts" "$ROOT/Resources"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }
[ -f "$SCRIPT" ] || fail "missing scripts/release-version.sh"

expect_version() {
    expected=$1
    shift
    actual=$("$@" 2>&1) || fail "version script rejected valid input: $actual"
    [ "$actual" = "$expected" ] || fail "expected version '$expected', got '$actual'"
}

expect_rejected() {
    value=$1
    if output=$(VERSION="$value" sh "$SCRIPT" 2>&1); then
        fail "invalid version '$value' was accepted as '$output'"
    fi
}

# An explicit VERSION environment value takes precedence.
expect_version 1.2.3 env VERSION=1.2.3 sh "$SCRIPT"
expect_rejected ee63872
expect_rejected 1.2.3.4
expect_rejected '1. 2'
pass "accepts numeric override and rejects hashes, extra segments, and spaces"

# Default in this checkout comes from the app's declared marketing version.
unset VERSION || true
plist_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
case "$plist_version" in
    ''|*[!0-9.]*|.*|*.|*..*) fail "Resources/Info.plist version is not numeric: $plist_version" ;;
esac
expect_version "$plist_version" sh "$SCRIPT"
pass "uses the current Resources/Info.plist numeric version by default"

# A repository VERSION file takes precedence over the plist when no override exists.
cp "$SCRIPT" "$ROOT/scripts/release-version.sh"
cp Resources/Info.plist "$ROOT/Resources/Info.plist"
printf '%s\n' '2.7' > "$ROOT/VERSION"
expect_version 2.7 sh "$ROOT/scripts/release-version.sh"
pass "uses a numeric VERSION file when present"
