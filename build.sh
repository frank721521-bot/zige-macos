#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="字格.app"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
RELEASE_ZIP="$BUILD_DIR/Zige-macOS-Universal.zip"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

COMMON_FLAGS=(
  -O
  -swift-version 5
  -framework AppKit
  -framework WebKit
  -framework Carbon
  -framework ServiceManagement
)

echo "==> Compiling arm64 binary..."
swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macosx13.0 "$ROOT_DIR/Sources/main.swift" -o "$BUILD_DIR/ZigeApp-arm64"

echo "==> Compiling x86_64 binary..."
swiftc "${COMMON_FLAGS[@]}" -target x86_64-apple-macosx13.0 "$ROOT_DIR/Sources/main.swift" -o "$BUILD_DIR/ZigeApp-x86_64"

echo "==> Creating Universal binary (arm64 + x86_64)..."
lipo -create "$BUILD_DIR/ZigeApp-arm64" "$BUILD_DIR/ZigeApp-x86_64" -output "$MACOS_DIR/ZigeApp"
rm -f "$BUILD_DIR/ZigeApp-arm64" "$BUILD_DIR/ZigeApp-x86_64"

echo "==> Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$RES_DIR/AppIcon.icns"

echo "==> Copying Info.plist and offline HTML..."
cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/index.html" "$RES_DIR/index.html"

echo "==> Ad-hoc signing $APP_NAME..."
codesign --force --deep --sign - --identifier com.zige.menubar "$APP_DIR"

echo "==> Packaging release archive..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$RELEASE_ZIP"

echo "==> Build complete!"
lipo -info "$MACOS_DIR/ZigeApp"
ls -lh "$MACOS_DIR/ZigeApp" "$RELEASE_ZIP"
