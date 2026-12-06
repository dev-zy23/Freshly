#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 dev-zy23
# See LICENSE for terms and NOTICE for the project license statement.

set -euo pipefail
CHECK_PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK_OUTPUT="$CHECK_PROJECT/.build/ui-check.noindex"
CHECK_NAME="Library UI Check"
CHECK_ORIGINAL_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$CHECK_PROJECT/packaging/Info.plist")"
CHECK_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$CHECK_PROJECT/packaging/Info.plist").ui-check"
CHECK_APP="$CHECK_OUTPUT/$CHECK_NAME.app"

python3 - "$CHECK_APP/Contents/MacOS/VisualLibrary" <<'PY'
import ctypes
import subprocess
import sys
library = ctypes.CDLL('/usr/lib/libproc.dylib')
for item in subprocess.run(['pgrep', '-x', 'VisualLibrary'], capture_output=True, text=True).stdout.split():
    buffer = ctypes.create_string_buffer(4096)
    library.proc_pidpath(int(item), buffer, len(buffer))
    if buffer.value.decode() == sys.argv[1]:
        sys.exit('Close the isolated UI check app before rebuilding it.')
PY

"$CHECK_PROJECT/scripts/build-app.sh" "$CHECK_OUTPUT"
if [[ -e "$CHECK_OUTPUT/$CHECK_NAME.app" ]]; then
    CHECK_PREVIOUS_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$CHECK_OUTPUT/$CHECK_NAME.app/Contents/Info.plist")"
    [[ "$CHECK_PREVIOUS_ID" == "$CHECK_IDENTIFIER" ]] || exit 1
    rm -rf "$CHECK_OUTPUT/$CHECK_NAME.app"
fi
mv "$CHECK_OUTPUT/$CHECK_ORIGINAL_NAME.app" "$CHECK_OUTPUT/$CHECK_NAME.app"
CHECK_APP="$CHECK_OUTPUT/$CHECK_NAME.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $CHECK_NAME" "$CHECK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $CHECK_NAME" "$CHECK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $CHECK_IDENTIFIER" "$CHECK_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :UIValidationBuild bool true' "$CHECK_APP/Contents/Info.plist"

python3 - "$CHECK_APP/Contents/Resources/UIValidationFixtures" <<'PY'
from pathlib import Path
import math
import struct
import sys
import wave
import zlib

root = Path(sys.argv[1])
(root / '收集箱').mkdir(parents=True, exist_ok=True)
(root / '示例项目' / '2026-09-01').mkdir(parents=True, exist_ok=True)
(root / '示例项目' / '2026-09-02').mkdir(parents=True, exist_ok=True)
(root / '接收作品集').mkdir(parents=True, exist_ok=True)
(root / '.ui-validation-library').write_text('Synthetic UI fixtures only\n')
def chunk(kind, data):
    return struct.pack('!I', len(data)) + kind + data + struct.pack('!I', zlib.crc32(kind + data) & 0xffffffff)
colors = [(45,145,244), (234,95,98), (61,172,128), (250,190,69), (154,104,217), (54,180,190), (238,133,75), (93,119,195)]
for i, color in enumerate(colors, 1):
    width, height = (640, 960) if i == 8 else (800, 600)
    pixels = b''.join(b'\0' + bytes(color) * width for _ in range(height))
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('!IIBBBBB', width, height, 8, 2, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(pixels)) + chunk(b'IEND', b'')
    (root / '收集箱' / f'{i:02d}-sample.png').write_bytes(png)

# One second of quiet synthetic audio, with fades to avoid start/end clicks.
rate = 22_050
samples = bytearray()
for frame in range(rate):
    fade = min(1.0, frame / (rate * 0.05), (rate - 1 - frame) / (rate * 0.05))
    value = 0.04 * fade * math.sin(2 * math.pi * 220 * frame / rate)
    samples.extend(struct.pack('<h', round(value * 32_767)))
with wave.open(str(root / '收集箱' / '09-quiet-tone.wav'), 'wb') as audio:
    audio.setnchannels(1)
    audio.setsampwidth(2)
    audio.setframerate(rate)
    audio.writeframes(samples)
PY

/usr/bin/codesign --force --sign - --timestamp=none --identifier "$CHECK_IDENTIFIER" \
    --entitlements "$CHECK_PROJECT/packaging/Application.entitlements" "$CHECK_APP"
/usr/bin/codesign --verify --deep --strict "$CHECK_APP"
printf 'Isolated UI check: %s\n' "$CHECK_APP"
