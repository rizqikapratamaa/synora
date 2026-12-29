#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
SKIP_SIGN=0

for arg in "$@"; do
  case "$arg" in
    --debug) BUILD_CONFIG="debug" ;;
    --release) BUILD_CONFIG="release" ;;
    --skip-sign) SKIP_SIGN=1 ;;
    *)
      echo "Unknown argument: $arg" >&2
      echo "Usage: $0 [--debug|--release] [--skip-sign]" >&2
      exit 1
      ;;
  esac
done

echo "==> Building Synora ($BUILD_CONFIG)..."
cd "$ROOT_DIR"
swift build -c "$BUILD_CONFIG" --product Synora

BIN_PATH="$(swift build -c "$BUILD_CONFIG" --show-bin-path)/Synora"
APP_DIR="$ROOT_DIR/build/Synora.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Synora"
chmod +x "$MACOS_DIR/Synora"
cp "$ROOT_DIR/Synora/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Synora/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

if [[ "$SKIP_SIGN" -eq 0 ]] && command -v codesign >/dev/null 2>&1; then
  echo "==> Applying ad-hoc local signature (no Developer ID identity fabricated)..."
  codesign --force --deep --sign - "$APP_DIR"
fi

echo "==> Packaged native macOS app bundle at: $APP_DIR"
