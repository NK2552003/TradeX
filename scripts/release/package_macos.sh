#!/usr/bin/env bash
# Build and package AlphaJournal for macOS as a local unsigned/ad-hoc .dmg and .zip.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
SYMBOLS_OUT_DIR="${SYMBOLS_OUT_DIR:-$ROOT_DIR/build/release-symbols}"
SKIP_BUILD=0
OBFUSCATE=1
ARCH_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist-dir) DIST_DIR="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --no-obfuscate) OBFUSCATE=0; shift ;;
    --arch) ARCH_OVERRIDE="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [[ "${CI:-}" == "true" && "$OBFUSCATE" -ne 1 ]]; then
  echo "ERROR: --no-obfuscate is forbidden in CI release builds." >&2
  exit 1
fi

VERSION="$(python3 scripts/release/version_manager.py show --format semver)"
BUILD_NUMBER="$(python3 -c 'import json, subprocess; print(json.loads(subprocess.check_output(["python3", "scripts/release/version_manager.py", "show"]))["build_number"])')"

HOST_ARCH="$(uname -m)"
if [[ -n "$ARCH_OVERRIDE" ]]; then
  ARCH="$ARCH_OVERRIDE"
elif [[ "$HOST_ARCH" == "arm64" ]]; then
  ARCH="arm64"
else
  ARCH="x64"
fi

echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for macOS (${ARCH})"

mkdir -p "$DIST_DIR" "$SYMBOLS_OUT_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"
SYMBOLS_WORK="$ROOT_DIR/build/symbols/macos-${ARCH}"
rm -rf "$SYMBOLS_WORK"
mkdir -p "$SYMBOLS_WORK"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "==> Preparing public client configuration"
  python3 scripts/prepare_client_config.py
  flutter pub get

  BUILD_ARGS=(
    build macos --release
    --tree-shake-icons
    "--build-name=${VERSION}"
    "--build-number=${BUILD_NUMBER}"
    "--dart-define=APP_SEMVER_VERSION=${VERSION}"
    "--dart-define=APP_BUILD_NUMBER=${BUILD_NUMBER}"
  )
  for push_key in FIREBASE_API_KEY FIREBASE_APP_ID FIREBASE_IOS_APP_ID FIREBASE_MESSAGING_SENDER_ID FIREBASE_PROJECT_ID FIREBASE_IOS_BUNDLE_ID; do
    if [[ -n "${!push_key:-}" ]]; then
      BUILD_ARGS+=("--dart-define=${push_key}=${!push_key}")
    fi
  done
  if [[ "$OBFUSCATE" -eq 1 ]]; then
    BUILD_ARGS+=(--obfuscate "--split-debug-info=${SYMBOLS_WORK}")
  fi

  echo "==> Running: flutter ${BUILD_ARGS[*]}"
  flutter "${BUILD_ARGS[@]}"
fi

APP_PATH="$ROOT_DIR/build/macos/Build/Products/Release/AlphaJournal.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: Built app not found at $APP_PATH" >&2
  exit 1
fi

# Collect any external Xcode dSYM bundles into private symbols archive and
# scrub debug symbols / OS junk from the app bundle BEFORE code signing.
RELEASE_PRODUCTS_DIR="$(dirname "$APP_PATH")"
if compgen -G "$RELEASE_PRODUCTS_DIR/*.dSYM" >/dev/null; then
  mkdir -p "$SYMBOLS_WORK/dSYMs"
  cp -R "$RELEASE_PRODUCTS_DIR"/*.dSYM "$SYMBOLS_WORK/dSYMs/"
fi
find "$APP_PATH" -type d \( -name '*.dSYM' -o -name '__MACOSX' \) -exec rm -rf {} +
find "$APP_PATH" -type f \( -name '*.symbols' -o -name '*.map' -o -name '.DS_Store' \) -delete
if command -v xattr >/dev/null 2>&1; then
  xattr -cr "$APP_PATH" 2>/dev/null || true
fi

# Detect actual built Mach-O architecture (universal arm64+x86_64 vs single arch)
if [[ -z "$ARCH_OVERRIDE" ]] && command -v lipo >/dev/null 2>&1; then
  BUILT_ARCHS="$(lipo -archs "$APP_PATH/Contents/MacOS/AlphaJournal" 2>/dev/null || true)"
  if [[ "$BUILT_ARCHS" == *"arm64"* && "$BUILT_ARCHS" == *"x86_64"* ]]; then
    ARCH="universal"
  elif [[ "$BUILT_ARCHS" == *"arm64"* ]]; then
    ARCH="arm64"
  elif [[ "$BUILT_ARCHS" == *"x86_64"* ]]; then
    ARCH="x64"
  fi
fi

# Apply Developer ID signing if explicitly configured; otherwise keep local ad-hoc signature.
if [[ -n "${MACOS_SIGN_IDENTITY:-}" ]]; then
  echo "==> Signing AlphaJournal.app with Developer ID identity"
  codesign --force --deep --options runtime --timestamp \
    --entitlements "$ROOT_DIR/macos/Runner/Release-Signed.entitlements" \
    --sign "$MACOS_SIGN_IDENTITY" "$APP_PATH"
  SIGNED_SUFFIX=""
else
  echo "==> Local unsigned/ad-hoc macOS build (no Developer ID certificate configured)"
  if ! codesign --verify --deep --strict "$APP_PATH" >/dev/null 2>&1; then
    echo "==> Applying ad-hoc signature so Apple Silicon macOS can launch the app"
    codesign --force --deep --sign - "$APP_PATH"
  fi
  SIGNED_SUFFIX=""
fi

DMG_NAME="AlphaJournal-${VERSION}-macos-${ARCH}${SIGNED_SUFFIX}.dmg"
ZIP_NAME="AlphaJournal-${VERSION}-macos-${ARCH}${SIGNED_SUFFIX}.zip"
DMG_PATH="$DIST_DIR/$DMG_NAME"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"

# Build portable .zip archive preserving symlinks without __MACOSX detritus
echo "==> Creating portable macOS ZIP: $ZIP_NAME"
rm -f "$ZIP_PATH"
ditto -c -k --norsrc --keepParent "$APP_PATH" "$ZIP_PATH"

# Stage DMG payload with Applications symlink, install note, and volume icon
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/alphajournal-dmg.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_PATH" "$STAGE_DIR/AlphaJournal.app"
ln -s /Applications "$STAGE_DIR/Applications"

REPO_SLUG="${GITHUB_REPOSITORY:-$(python3 -c 'import sys; sys.path.insert(0, "scripts/release"); from version_manager import resolve_repo; print(resolve_repo())')}"
if [[ -n "${MACOS_SIGN_IDENTITY:-}" ]]; then
  SIGNING_NOTE="2. This build is Developer ID signed."
else
  SIGNING_NOTE=$'2. This is an unsigned / ad-hoc signed build.\n   If macOS Gatekeeper warns that the developer cannot be verified:\n   - Right-click AlphaJournal.app in Applications and choose "Open", OR\n   - Open Terminal and run:\n       xattr -cr /Applications/AlphaJournal.app'
fi

cat > "$STAGE_DIR/README-Install.txt" <<EOF
AlphaJournal ${VERSION} (build ${BUILD_NUMBER}) - macOS (${ARCH})
=================================================================

1. Drag AlphaJournal.app into the Applications folder.
${SIGNING_NOTE}

Release notes & updates:
https://github.com/${REPO_SLUG}/releases/tag/v${VERSION}
EOF

# Generate .VolumeIcon.icns from the app iconset when iconutil is available
ICONSET_SRC="$ROOT_DIR/macos/Runner/Assets.xcassets/AppIcon.appiconset"
if command -v iconutil >/dev/null 2>&1 && [[ -d "$ICONSET_SRC" ]]; then
  ICONSET_TMP="$STAGE_DIR/.tmp.iconset"
  mkdir -p "$ICONSET_TMP"
  [[ -f "$ICONSET_SRC/app_icon_16.png" ]] && cp "$ICONSET_SRC/app_icon_16.png" "$ICONSET_TMP/icon_16x16.png"
  [[ -f "$ICONSET_SRC/app_icon_32.png" ]] && cp "$ICONSET_SRC/app_icon_32.png" "$ICONSET_TMP/icon_16x16@2x.png"
  [[ -f "$ICONSET_SRC/app_icon_32.png" ]] && cp "$ICONSET_SRC/app_icon_32.png" "$ICONSET_TMP/icon_32x32.png"
  [[ -f "$ICONSET_SRC/app_icon_64.png" ]] && cp "$ICONSET_SRC/app_icon_64.png" "$ICONSET_TMP/icon_32x32@2x.png"
  [[ -f "$ICONSET_SRC/app_icon_128.png" ]] && cp "$ICONSET_SRC/app_icon_128.png" "$ICONSET_TMP/icon_128x128.png"
  [[ -f "$ICONSET_SRC/app_icon_256.png" ]] && cp "$ICONSET_SRC/app_icon_256.png" "$ICONSET_TMP/icon_128x128@2x.png"
  [[ -f "$ICONSET_SRC/app_icon_256.png" ]] && cp "$ICONSET_SRC/app_icon_256.png" "$ICONSET_TMP/icon_256x256.png"
  [[ -f "$ICONSET_SRC/app_icon_512.png" ]] && cp "$ICONSET_SRC/app_icon_512.png" "$ICONSET_TMP/icon_256x256@2x.png"
  [[ -f "$ICONSET_SRC/app_icon_512.png" ]] && cp "$ICONSET_SRC/app_icon_512.png" "$ICONSET_TMP/icon_512x512.png"
  [[ -f "$ICONSET_SRC/app_icon_1024.png" ]] && cp "$ICONSET_SRC/app_icon_1024.png" "$ICONSET_TMP/icon_512x512@2x.png"
  if iconutil -c icns "$ICONSET_TMP" -o "$STAGE_DIR/.VolumeIcon.icns" 2>/dev/null; then
    if command -v SetFile >/dev/null 2>&1; then
      SetFile -a C "$STAGE_DIR" 2>/dev/null || true
    fi
  fi
  rm -rf "$ICONSET_TMP"
fi

echo "==> Creating compressed macOS DMG: $DMG_NAME"
rm -f "$DMG_PATH"
hdiutil create \
  -volname "AlphaJournal ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

echo "==> Verifying DMG integrity"
hdiutil verify "$DMG_PATH"

# Archive split debug symbols separately from public dist/
if [[ -d "$SYMBOLS_WORK" ]] && [[ -n "$(ls -A "$SYMBOLS_WORK" 2>/dev/null)" ]]; then
  tar -czf "$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-macos-${ARCH}-symbols.tar.gz" -C "$SYMBOLS_WORK" .
fi

HYGIENE_ARGS=("$ZIP_PATH" "$DMG_PATH")
if [[ "${ENVIRONMENT:-}" == "production" || "${CI:-}" == "true" ]]; then
  HYGIENE_ARGS=(--require-production "${HYGIENE_ARGS[@]}")
fi
python3 scripts/release/verify_release_hygiene.py "${HYGIENE_ARGS[@]}"

ls -lh "$DMG_PATH" "$ZIP_PATH"
echo "==> macOS packaging complete."
