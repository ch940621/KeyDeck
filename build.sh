#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="KeyDeck"
BUILD_DIR="$ROOT_DIR/.build/release"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "🔨 Compiling $APP_NAME (release, arm64)..."
cd "$ROOT_DIR"
mkdir -p "$BUILD_DIR"
SOURCES="$(find "$ROOT_DIR/Sources/$APP_NAME" -name '*.swift' | sort)"

# shellcheck disable=SC2086
swiftc -O -target arm64-apple-macosx13.0 \
    -framework AppKit \
    -framework SwiftUI \
    -framework ApplicationServices \
    -framework Carbon \
    -framework QuartzCore \
    -framework ServiceManagement \
    -o "$BUILD_DIR/$APP_NAME" \
    $SOURCES

echo "📦 Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BUILD_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

if [[ ! -f "$ROOT_DIR/assets/AppIcon.icns" ]]; then
    echo "🎨 Generating AppIcon.icns..."
    swift "$ROOT_DIR/scripts/make_icon.swift" "$ROOT_DIR/assets/icon.png" "$ROOT_DIR/assets/AppIcon.icns"
fi
cp "$ROOT_DIR/assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

echo "✍️  Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ Built successfully: $APP_BUNDLE"
