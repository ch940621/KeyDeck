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

# Pick persistent code-signing identity so macOS TCC Accessibility permissions persist across rebuilds!
SIGN_IDENTITY="${KEYDECK_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    if security find-identity -p codesigning 2>/dev/null | grep -q '"KeyDeck Local Signing"'; then
        SIGN_IDENTITY="KeyDeck Local Signing"
    else
        DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/{print $2; exit}' || true)"
        if [[ -n "$DEV_ID" ]]; then
            SIGN_IDENTITY="$DEV_ID"
        else
            SIGN_IDENTITY="-"
        fi
    fi
fi

if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "✍️  Ad-hoc signing $APP_BUNDLE (no persistent Code Signing cert found)..."
    codesign --force --deep --sign - "$APP_BUNDLE"
else
    echo "✍️  Signing $APP_BUNDLE with persistent identity: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" \
        --requirements "=designated => identifier \"com.local.keydeck\" and certificate leaf[subject.CN] = \"$SIGN_IDENTITY\"" \
        "$APP_BUNDLE"
fi

echo "✅ Built successfully: $APP_BUNDLE"
