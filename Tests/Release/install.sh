#!/bin/sh
set -eu

cd "$(dirname "$0")/../.."
ROOT="$PWD/.build/release-install-test.$$"
APP_NAME="Bluetooth Control.app"
APP_ID="io.github.dzmitrytarashkevich.bluetoothcontrol"
STUBS="$ROOT/stubs"
APPS="$ROOT/Applications"
BACKUPS="$ROOT/backups"
DEST="$APPS/$APP_NAME"
STAGE="$ROOT/staged.app"
TRACE="$ROOT/codesign.trace"

cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$STUBS" "$APPS" "$BACKUPS"

cat > "$STUBS/codesign" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_TRACE"
for path do
    [ -d "$path" ] || continue
    [ ! -f "$path/Contents/reject-stage" ] || exit 1
    if [ "$path" = "${TEST_DEST:-}" ] && [ -f "$path/Contents/reject-installed" ]; then
        exit 1
    fi
done
exit 0
STUB
cat > "$STUBS/ditto" <<'STUB'
#!/bin/sh
[ "$#" -eq 2 ] || exit 2
[ "${TEST_DITTO_FAIL:-0}" != 1 ] || exit 1
cp -R "$1" "$2"
STUB
cat > "$STUBS/mv" <<'STUB'
#!/bin/sh
if [ "${TEST_MV_FAIL_QUARANTINE:-0}" = 1 ] && [ "$#" -eq 2 ] && [ "$1" = "$TEST_DEST" ]; then
    case "$2" in */failed.bundle) exit 1 ;; esac
fi
exec /bin/mv "$@"
STUB
chmod +x "$STUBS/codesign" "$STUBS/ditto" "$STUBS/mv"
PATH="$STUBS:$PATH"
export PATH
TEST_DEST="$DEST"
TEST_TRACE="$TRACE"
export TEST_DEST
export TEST_TRACE

make_app() {
    path=$1
    payload=$2
    rm -rf "$path"
    mkdir -p "$path/Contents/MacOS"
    cat > "$path/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$APP_ID</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
</dict></plist>
PLIST
    printf '%s\n' "$payload" > "$path/Contents/MacOS/payload"
}

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }
only_installed_app_remains() {
    count=$(find "$APPS" -mindepth 1 -maxdepth 1 | wc -l | tr -d '[:space:]')
    [ "$count" = 1 ] && [ -d "$DEST" ] || fail "temporary install candidate remains in fixture Applications directory"
}

SCRIPT="scripts/install-app.sh"
[ -f "$SCRIPT" ] || fail "missing $SCRIPT"

# Successful install retains the prior bundle with ownership and cleanup metadata.
make_app "$DEST" old-version
make_app "$STAGE" new-version
sh "$SCRIPT" "$STAGE" "$DEST" "$BACKUPS"
[ "$(cat "$DEST/Contents/MacOS/payload")" = new-version ] || fail "new bundle was not installed"
previous=$(find "$BACKUPS" -type d -name previous.bundle -print)
[ -n "$previous" ] || fail "previous installed bundle was not retained"
[ "$(cat "$previous/Contents/MacOS/payload")" = old-version ] || fail "retained backup is not the prior installed bundle"
backup_dir=$(dirname "$previous")
[ -f "$backup_dir/README.txt" ] || fail "backup owner metadata is missing"
grep -Eiq 'owner' "$backup_dir/README.txt" || fail "backup owner is not recorded"
grep -Eiq 'purpose' "$backup_dir/README.txt" || fail "backup purpose is not recorded"
grep -Eiq 'cleanup|remove|verification' "$backup_dir/README.txt" || fail "backup cleanup condition is not recorded"
only_installed_app_remains
pass "successful install retains a documented rollback bundle and cleans candidates"

# Invalid staged signature must not change the installed app or create a backup.
rm -rf "$DEST" "$BACKUPS"/*
make_app "$DEST" old-version
make_app "$STAGE" rejected-stage
touch "$STAGE/Contents/reject-stage"
if sh "$SCRIPT" "$STAGE" "$DEST" "$BACKUPS" >/dev/null 2>&1; then
    fail "invalid staged signature was accepted"
fi
[ "$(cat "$DEST/Contents/MacOS/payload")" = old-version ] || fail "invalid stage changed the installed app"
[ -z "$(find "$BACKUPS" -type d -name previous.bundle -print)" ] || fail "invalid stage moved the installed app into backup"
only_installed_app_remains
pass "invalid staged signature leaves the installed app unchanged"

# A final-destination verification failure must restore the previous bundle.
rm -rf "$DEST" "$BACKUPS"/*
rm -f "$TRACE"
make_app "$DEST" old-version
make_app "$STAGE" rejected-installed
touch "$STAGE/Contents/reject-installed"
if sh "$SCRIPT" "$STAGE" "$DEST" "$BACKUPS" >/dev/null 2>&1; then
    fail "installed bundle verification failure was accepted"
fi
[ -d "$DEST" ] || fail "previous installed bundle was not restored"
[ "$(cat "$DEST/Contents/MacOS/payload")" = old-version ] || fail "rollback did not restore the prior bundle"
grep -F "$DEST" "$TRACE" >/dev/null || fail "rollback case never reached destination signature verification"
only_installed_app_remains
pass "final verification failure restores the previous bundle and cleans candidates"

# A candidate copy failure leaves the previous installed bundle untouched.
rm -rf "$DEST" "$BACKUPS"/*
make_app "$DEST" old-version
make_app "$STAGE" candidate-copy-failure
if TEST_DITTO_FAIL=1 sh "$SCRIPT" "$STAGE" "$DEST" "$BACKUPS" >/dev/null 2>&1; then
    fail "candidate copy failure was accepted"
fi
[ "$(cat "$DEST/Contents/MacOS/payload")" = old-version ] || fail "candidate copy failure changed the installed app"
only_installed_app_remains
pass "candidate copy failure leaves the previous installed bundle intact"

# Reject a staged bundle with a mismatched identifier before moving the old app.
rm -rf "$DEST" "$BACKUPS"/*
make_app "$DEST" old-version
make_app "$STAGE" wrong-bundle-id
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.example.wrong' "$STAGE/Contents/Info.plist"
if sh "$SCRIPT" "$STAGE" "$DEST" "$BACKUPS" >/dev/null 2>&1; then
    fail "staged bundle with a different bundle identifier was accepted"
fi
[ "$(cat "$DEST/Contents/MacOS/payload")" = old-version ] || fail "bundle identifier mismatch changed the installed app"
only_installed_app_remains
pass "different staged bundle identifier leaves the previous install intact"

# If failed-app quarantine itself fails, preserve and report the old backup in place.
rm -rf "$DEST" "$BACKUPS"/*
make_app "$DEST" old-version
make_app "$STAGE" rejected-installed
touch "$STAGE/Contents/reject-installed"
if TEST_MV_FAIL_QUARANTINE=1 sh "$SCRIPT" "$STAGE" "$DEST" "$BACKUPS" > "$ROOT/quarantine-failure.log" 2>&1; then
    fail "quarantine failure was reported as success"
fi
previous=$(find "$BACKUPS" -type d -name previous.bundle -print)
[ -n "$previous" ] || fail "quarantine failure lost the previous installed bundle"
case "$previous" in "$DEST"/*) fail "previous installed bundle was nested under failed destination" ;; esac
[ "$(cat "$previous/Contents/MacOS/payload")" = old-version ] || fail "quarantine failure did not preserve old bundle contents"
backup_dir=$(dirname "$previous")
[ -f "$backup_dir/README.txt" ] || fail "quarantine failure lost backup ownership metadata"
grep -F "$previous" "$ROOT/quarantine-failure.log" >/dev/null || fail "quarantine failure did not report the recovery path"
find "$APPS" -mindepth 2 -maxdepth 2 -name candidate.bundle -print | grep . >/dev/null && fail "quarantine failure left a candidate copy"
pass "quarantine failure reports and preserves the prior bundle at its backup path"
