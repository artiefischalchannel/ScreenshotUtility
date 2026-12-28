#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="$(plutil -extract CFBundleName raw "$ROOT_DIR/Resources/Info.plist")"
EXECUTABLE="$(plutil -extract CFBundleExecutable raw "$ROOT_DIR/Resources/Info.plist")"
ICON_NAME="$(plutil -extract CFBundleIconFile raw "$ROOT_DIR/Resources/Info.plist")"
CONFIGURATION="${CONFIGURATION:-release}"
DIST_DIR="${OUTPUT_DIR:-$ROOT_DIR/dist}"
APP_DIR="$DIST_DIR/$APP_NAME.app"
RELEASE_BUILD="${RELEASE_BUILD:-0}"
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/module-cache"
export SWIFTPM_HOME="$ROOT_DIR/.build/swiftpm-home"
export XDG_CACHE_HOME="$ROOT_DIR/.build/cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_HOME" "$XDG_CACHE_HOME" "$DIST_DIR"
cd "$ROOT_DIR"
BUILD_ARGS=(-c "$CONFIGURATION")
if [[ "$RELEASE_BUILD" == 1 ]]; then
  [[ "$CONFIGURATION" == release ]] || { echo 'Distribution builds must use release configuration.' >&2; exit 1; }
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi
swift build "${BUILD_ARGS[@]}" --product "$EXECUTABLE"
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
python3 Scripts/make-app-icon.py
STAGING="$(mktemp -d "$DIST_DIR/.snipgoat-build.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
BUNDLE="$STAGING/$APP_NAME.app"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$BUNDLE/Contents/MacOS/$EXECUTABLE"
cp Resources/Info.plist "$BUNDLE/Contents/Info.plist"
cp "Resources/$ICON_NAME.icns" "$BUNDLE/Contents/Resources/"
cp LICENSE "$BUNDLE/Contents/Resources/LICENSE.txt"
IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  if [[ "$RELEASE_BUILD" == 1 ]]; then
    IDENTITY="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ { print $2; exit }')"
  else
    IDENTITY="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2; exit }')"
  fi
fi
if [[ "$RELEASE_BUILD" == 1 ]]; then
  [[ -n "$IDENTITY" && "$IDENTITY" != - ]] || { echo 'A Developer ID Application certificate is required.' >&2; exit 1; }
  codesign --force --sign "$IDENTITY" --entitlements Resources/SnipGoat.entitlements.plist --options runtime --timestamp "$BUNDLE"
  codesign --verify --deep --strict -R '=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$BUNDLE"
  python3 - "$BUNDLE/Contents/MacOS/$EXECUTABLE" <<'ARCH'
import subprocess, sys
arches = set(subprocess.check_output(['lipo', '-archs', sys.argv[1]], text=True).split())
if arches != {'arm64', 'x86_64'}:
    raise SystemExit(f'Expected a universal app; found {sorted(arches)}')
ARCH
else
  codesign --force --sign "${IDENTITY:--}" --entitlements Resources/SnipGoat.entitlements.plist "$BUNDLE"
fi
rm -rf "$APP_DIR"
mv "$BUNDLE" "$APP_DIR"
echo "Built $APP_DIR"
