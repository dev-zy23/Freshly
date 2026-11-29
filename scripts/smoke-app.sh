#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 dev-zy23
# See LICENSE for terms and NOTICE for the project license statement.

set -euo pipefail

APP_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DISPLAY_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP_ROOT/packaging/Info.plist")"
APP_APP_PATH="${1:-$APP_ROOT/dist/$APP_DISPLAY_NAME.app}"
APP_INFO="$APP_APP_PATH/Contents/Info.plist"
APP_EXECUTABLE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP_INFO")"
APP_EXECUTABLE="$APP_APP_PATH/Contents/MacOS/$APP_EXECUTABLE_NAME"

if [[ ! -x "$APP_EXECUTABLE" ]]; then
    printf 'Missing executable: %s\n' "$APP_EXECUTABLE" >&2
    exit 1
fi
/usr/bin/plutil -lint "$APP_INFO"
APP_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_INFO")"
APP_EXPECTED_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_ROOT/packaging/Info.plist")"
[[ "$APP_IDENTIFIER" == "$APP_EXPECTED_IDENTIFIER" ]] || { printf 'Unexpected bundle identifier.\n' >&2; exit 1; }
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_INFO")"
for APP_LEGAL_FILE in LICENSE NOTICE; do
    /usr/bin/cmp -s "$APP_ROOT/$APP_LEGAL_FILE" "$APP_APP_PATH/Contents/Resources/$APP_LEGAL_FILE" || {
        printf 'Missing or mismatched license resource: %s\n' "$APP_LEGAL_FILE" >&2
        exit 1
    }
done
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_APP_PATH"

mkdir -p "$APP_ROOT/.build"
APP_ENTITLEMENTS_FILE="$(mktemp "$APP_ROOT/.build/application-entitlements.XXXXXX")"
trap 'rm -f "$APP_ENTITLEMENTS_FILE"' EXIT
/usr/bin/codesign -d --entitlements :- "$APP_APP_PATH" >"$APP_ENTITLEMENTS_FILE" 2>/dev/null
/usr/bin/plutil -lint "$APP_ENTITLEMENTS_FILE"
APP_SANDBOX="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$APP_ENTITLEMENTS_FILE")"
[[ "$APP_SANDBOX" == 'true' ]] || { printf 'App Sandbox is not enabled.\n' >&2; exit 1; }
for APP_NETWORK_KEY in com.apple.security.network.client com.apple.security.network.server; do
    APP_NETWORK_VALUE="$(/usr/libexec/PlistBuddy -c "Print :$APP_NETWORK_KEY" "$APP_ENTITLEMENTS_FILE" 2>/dev/null || true)"
    if [[ "$APP_NETWORK_VALUE" == 'true' ]]; then
        printf 'Unexpected network permission: %s\n' "$APP_NETWORK_KEY" >&2
        exit 1
    fi
done

for APP_CHECK_ATTEMPT in 1 2; do
    printf 'Self-check run %s/2\n' "$APP_CHECK_ATTEMPT"
    APP_SELF_CHECK_JSON="$("$APP_EXECUTABLE" --self-check)"
    printf '%s\n' "$APP_SELF_CHECK_JSON" | /usr/bin/python3 -c '
import json,pathlib,sys
data=json.load(sys.stdin)
assert isinstance(data,dict) and data.get("status")=="passed", "Self-check did not pass"
assert data.get("version")==sys.argv[1], "Self-check version does not match Info.plist"
for name in ("sqlite","imageIO","scanner","collectionPersistence"):
    assert data.get(name) is True, name+" was not verified"
assert data.get("networkRequired") is False, "Unexpected network dependency"
assert data.get("temporaryArtifactsRemoved") is True, "Temporary self-check artifacts were not removed"
if data.get("temporaryDirectory"):
    temporary=pathlib.Path(data["temporaryDirectory"])
    assert temporary.is_absolute() and temporary.name.startswith("visual-library-self-check-"), "Unexpected temporary path"
    assert not temporary.exists(), "Self-check left its test library behind"
print(json.dumps(data,ensure_ascii=False,indent=2))
' "$APP_VERSION"
done

if [[ $# -ge 2 ]]; then
    printf 'Scanning diagnostic library: %s\n' "$2"
    "$APP_EXECUTABLE" --diagnostic-library "$2"
fi
printf 'Bundle, signature, sandbox, network entitlement and repeated self-check/cleanup checks passed.\n'
