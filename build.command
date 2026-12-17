#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
if [ -z "${SDK:-}" ]; then
    if [ -d "$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk" ]; then
        SDK="$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk"
    else
        SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
        if [ -z "$SDK" ] || [ ! -d "$SDK" ]; then
            SDK="$DEVELOPER_DIR/SDKs/MacOSX.sdk"
        fi
    fi
fi
ARCH="$(uname -m)"
if [ "$ARCH" != "arm64" ]; then
    echo "Error: API Tracker requires Apple Silicon (arm64). Detected $ARCH." >&2
    exit 1
fi
mkdir -p .cache/modules
"$DEVELOPER_DIR/usr/bin/swiftc" -sdk "$SDK" -target "arm64-apple-macosx13.0" -parse-as-library -module-cache-path "$PWD/.cache/modules" Sources/BrandMark.swift Tools/MakeIcon.swift -o .cache/MakeIcon
.cache/MakeIcon .cache/AppIcon.iconset Resources/AppIcon.icns
"$DEVELOPER_DIR/usr/bin/swiftc" -sdk "$SDK" -target "arm64-apple-macosx13.0" -parse-as-library -module-cache-path "$PWD/.cache/modules" Sources/*.swift -o .cache/APITracker
STAGING="$(mktemp -d /tmp/apitracker-build.XXXXXX)"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/API Tracker.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Write bytes into a fresh bundle to avoid inherited Finder/provider metadata.
python3 - "$PWD" "$APP" <<'PYBUILD'
import sys
from pathlib import Path
root, app = map(Path,sys.argv[1:])
for src,dst in [(".cache/APITracker","MacOS/APITracker"),("Resources/Info.plist","Info.plist"),("Resources/AppIcon.icns","Resources/AppIcon.icns")]:
    (app/"Contents"/dst).write_bytes((root/src).read_bytes())
# Provider masks for the app's own menu bar, plus the ready-to-use SVGs it
# exports for Paseo's usage plugin.
for src in sorted((root/"Resources").glob("*-mask.png")) + sorted((root/"Resources").glob("*.svg")):
    (app/"Contents/Resources"/src.name).write_bytes(src.read_bytes())
(app/"Contents/MacOS/APITracker").chmod(0o755)
PYBUILD
codesign --force --sign - -r='designated => identifier "app.apitracker.APITracker"' "$APP"
codesign --verify --strict "$APP"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$PWD/APITracker-app.zip"
ditto --norsrc --noextattr "$APP" "$PWD/API Tracker.app"
if [ "${SKIP_INSTALL:-0}" = "1" ]; then
    echo "Built API Tracker.app and APITracker-app.zip (skipped /Applications install)."
else
    ditto --norsrc --noextattr "$APP" "/Applications/API Tracker.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/API Tracker.app" 2>/dev/null || true
    touch "/Applications/API Tracker.app"
    echo "Built API Tracker.app and installed to /Applications/API Tracker.app"
fi
