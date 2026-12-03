#!/usr/bin/env bash
# Builds "Remember Mac Input Device.app" into ./build.
# Pass --install to also copy it into /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/RememberMacInputDevice"

APP="build/Remember Mac Input Device.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/RememberMacInputDevice"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"   # ad-hoc signature, enough to run locally
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x RememberMacInputDevice 2>/dev/null || true
  rm -rf "/Applications/Remember Mac Input Device.app"
  cp -R "$APP" /Applications/
  open "/Applications/Remember Mac Input Device.app"
  echo "Installed to /Applications and launched"
fi
