#!/usr/bin/env bash
set -euo pipefail

APP_DIR="LiveSubtitles.app"
mkdir -p "$APP_DIR/Contents/MacOS"
cp Resources/Info.plist "$APP_DIR/Contents/Info.plist"

swiftc -O Sources/main.swift \
  -o "$APP_DIR/Contents/MacOS/LiveSubtitles" \
  -framework AppKit \
  -framework AVFoundation \
  -framework Speech

codesign --force --deep --sign - "$APP_DIR"
echo "Built $APP_DIR successfully. Run: open $APP_DIR"
