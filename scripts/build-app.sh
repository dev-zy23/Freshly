#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 dev-zy23
# See LICENSE for terms and NOTICE for the project license statement.

set -euo pipefail

APP_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DISPLAY_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP_ROOT/packaging/Info.plist")"
APP_EXECUTABLE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP_ROOT/packaging/Info.plist")"
APP_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_ROOT/packaging/Info.plist")"
APP_OUTPUT_DIR="${1:-$APP_ROOT/dist}"
mkdir -p "$APP_OUTPUT_DIR"
APP_OUTPUT_DIR="$(cd "$APP_OUTPUT_DIR" && pwd)"
APP_APP_PATH="$APP_OUTPUT_DIR/$APP_DISPLAY_NAME.app"

cd "$APP_ROOT"
/usr/bin/swift build -c release --product "$APP_EXECUTABLE_NAME"
APP_BIN_DIR="$(/usr/bin/swift build -c release --show-bin-path)"
if [[ ! -x "$APP_BIN_DIR/$APP_EXECUTABLE_NAME" ]]; then
    printf 'Build did not produce the application executable.\n' >&2
    exit 1
fi

APP_STAGE_DIR="$(mktemp -d "$APP_OUTPUT_DIR/.application-package.XXXXXX")"
trap 'rm -rf "$APP_STAGE_DIR"' EXIT
APP_STAGE_APP="$APP_STAGE_DIR/$APP_DISPLAY_NAME.app"
mkdir -p "$APP_STAGE_APP/Contents/MacOS" "$APP_STAGE_APP/Contents/Resources"
/usr/bin/ditto "$APP_BIN_DIR/$APP_EXECUTABLE_NAME" "$APP_STAGE_APP/Contents/MacOS/$APP_EXECUTABLE_NAME"
/usr/bin/ditto "$APP_ROOT/packaging/Info.plist" "$APP_STAGE_APP/Contents/Info.plist"
chmod 755 "$APP_STAGE_APP/Contents/MacOS/$APP_EXECUTABLE_NAME"

for APP_LEGAL_FILE in LICENSE NOTICE; do
    /usr/bin/ditto "$APP_ROOT/$APP_LEGAL_FILE" "$APP_STAGE_APP/Contents/Resources/$APP_LEGAL_FILE"
done

if [[ -f "$APP_ROOT/packaging/AppIcon.icns" ]]; then
    /usr/bin/ditto "$APP_ROOT/packaging/AppIcon.icns" "$APP_STAGE_APP/Contents/Resources/AppIcon.icns"
else
    /usr/libexec/PlistBuddy -c 'Delete :CFBundleIconFile' "$APP_STAGE_APP/Contents/Info.plist"
fi

/usr/bin/plutil -lint "$APP_STAGE_APP/Contents/Info.plist" "$APP_ROOT/packaging/Application.entitlements"
/usr/bin/codesign --force --sign - --timestamp=none \
    --identifier "$APP_IDENTIFIER" \
    --entitlements "$APP_ROOT/packaging/Application.entitlements" \
    "$APP_STAGE_APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_STAGE_APP"

if [[ -e "$APP_APP_PATH" ]]; then
    APP_OLD_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$APP_OLD_IDENTIFIER" != "$APP_IDENTIFIER" ]]; then
        printf 'Refusing to replace an unrelated bundle: %s\n' "$APP_APP_PATH" >&2
        exit 1
    fi
    rm -rf "$APP_APP_PATH"
fi
mv "$APP_STAGE_APP" "$APP_APP_PATH"
printf 'Built: %s\n' "$APP_APP_PATH"
printf 'Verify: %s/scripts/smoke-app.sh "%s"\n' "$APP_ROOT" "$APP_APP_PATH"
