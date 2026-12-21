#!/usr/bin/env bash
# Verifies an unsigned Foyer IPA: layout, architecture and required Info.plist keys.
# Usage: scripts/verify-ipa.sh path/to/Foyer.ipa
set -euo pipefail

IPA="${1:?usage: verify-ipa.sh <ipa>}"
APP="Payload/Foyer.app"
fail() { echo "IPA CHECK FAILED: $*" >&2; exit 1; }

[[ -f "$IPA" ]] || fail "$IPA not found"
LISTING="$(unzip -Z1 "$IPA")" || fail "not a zip archive"
grep -qx "$APP/Info.plist" <<<"$LISTING" || fail "missing $APP/Info.plist"
grep -qx "$APP/Foyer" <<<"$LISTING" || fail "missing $APP/Foyer binary"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unzip -q "$IPA" "$APP/Info.plist" "$APP/Foyer" -d "$WORK"
PLIST="$WORK/$APP/Info.plist"

lipo -archs "$WORK/$APP/Foyer" | grep -qw arm64 || fail "binary is not arm64"

key() { plutil -extract "$1" raw -o - "$PLIST" 2>/dev/null || true; }
expect() { local got; got="$(key "$1")"; [[ "$got" == "$2" ]] || fail "$1 is '$got', expected '$2'"; }

expect MinimumOSVersion "27.0"
expect CFBundleIdentifier "io.github.hoondyr.foyer"
expect NSAppTransportSecurity.NSAllowsArbitraryLoads "true"
[[ -n "$(key NSLocalNetworkUsageDescription)" ]] || fail "NSLocalNetworkUsageDescription missing or empty"

expect UIBackgroundModes.0 "fetch"

echo "IPA OK"
