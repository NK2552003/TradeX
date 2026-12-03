#!/usr/bin/env bash
# Build and package all AlphaJournal Android artifacts:
# - Universal APK
# - Split-per-ABI APKs (arm64-v8a, armeabi-v7a, x86_64)
# - Google Play Android App Bundle (.aab)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
SYMBOLS_OUT_DIR="${SYMBOLS_OUT_DIR:-$ROOT_DIR/build/release-symbols}"
OBFUSCATE=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist-dir) DIST_DIR="$2"; shift 2 ;;
    --no-obfuscate) OBFUSCATE=0; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [[ "${CI:-}" == "true" && "$OBFUSCATE" -ne 1 ]]; then
  echo "ERROR: --no-obfuscate is forbidden in CI release builds." >&2
  exit 1
fi

VERSION="$(python3 scripts/release/version_manager.py show --format semver)"
BUILD_NUMBER="$(python3 -c 'import json, subprocess; print(json.loads(subprocess.check_output(["python3", "scripts/release/version_manager.py", "show"]))["build_number"])')"

echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for Android (Universal APK, Split APKs, AAB)"

mkdir -p "$DIST_DIR" "$SYMBOLS_OUT_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"
SYMBOLS_WORK="$ROOT_DIR/build/symbols/android"
rm -rf "$SYMBOLS_WORK"
mkdir -p "$SYMBOLS_WORK/universal" "$SYMBOLS_WORK/split" "$SYMBOLS_WORK/aab"

echo "==> Preparing public client configuration"
python3 scripts/prepare_client_config.py
flutter pub get

COMMON_FLAGS=(
  "--release"
  "--tree-shake-icons"
  "--build-name=${VERSION}"
  "--build-number=${BUILD_NUMBER}"
  "--dart-define=APP_SEMVER_VERSION=${VERSION}"
  "--dart-define=APP_BUILD_NUMBER=${BUILD_NUMBER}"
)

# 1. Universal APK
echo "==> Building Android Universal APK"
APK_FLAGS=("${COMMON_FLAGS[@]}")
if [[ "$OBFUSCATE" -eq 1 ]]; then
  APK_FLAGS+=(--obfuscate "--split-debug-info=${SYMBOLS_WORK}/universal")
fi
flutter build apk "${APK_FLAGS[@]}"
cp "$ROOT_DIR/build/app/outputs/flutter-apk/app-release.apk" \
   "$DIST_DIR/AlphaJournal-${VERSION}-android-universal.apk"

# 2. Split-per-ABI APKs
echo "==> Building Android Split-per-ABI APKs"
SPLIT_FLAGS=("${COMMON_FLAGS[@]}" --split-per-abi)
if [[ "$OBFUSCATE" -eq 1 ]]; then
  SPLIT_FLAGS+=(--obfuscate "--split-debug-info=${SYMBOLS_WORK}/split")
fi
flutter build apk "${SPLIT_FLAGS[@]}"
for ABI in arm64-v8a armeabi-v7a x86_64; do
  SRC="$ROOT_DIR/build/app/outputs/flutter-apk/app-${ABI}-release.apk"
  if [[ -f "$SRC" ]]; then
    cp "$SRC" "$DIST_DIR/AlphaJournal-${VERSION}-android-${ABI}.apk"
  else
    echo "WARNING: Split APK not found for ABI $ABI at $SRC" >&2
  fi
done

# 3. Android App Bundle (.aab)
echo "==> Building Android App Bundle (.aab)"
AAB_FLAGS=("${COMMON_FLAGS[@]}")
if [[ "$OBFUSCATE" -eq 1 ]]; then
  AAB_FLAGS+=(--obfuscate "--split-debug-info=${SYMBOLS_WORK}/aab")
fi
flutter build appbundle "${AAB_FLAGS[@]}"
cp "$ROOT_DIR/build/app/outputs/bundle/release/app-release.aab" \
   "$DIST_DIR/AlphaJournal-${VERSION}-android.aab"

# Preserve R8/ProGuard de-obfuscation mapping strictly in private symbols archive
R8_MAPPING="$ROOT_DIR/build/app/outputs/mapping/release/mapping.txt"
if [[ -f "$R8_MAPPING" ]]; then
  cp "$R8_MAPPING" "$SYMBOLS_WORK/mapping.txt"
fi

# Archive split debug symbols separately from public dist/
if [[ -d "$SYMBOLS_WORK" ]]; then
  tar -czf "$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-android-symbols.tar.gz" -C "$SYMBOLS_WORK" .
fi

HYGIENE_ARGS=("$DIST_DIR")
if [[ "${ENVIRONMENT:-}" == "production" || "${CI:-}" == "true" ]]; then
  HYGIENE_ARGS=(--require-production "${HYGIENE_ARGS[@]}")
fi
python3 scripts/release/verify_release_hygiene.py "${HYGIENE_ARGS[@]}"

ls -lh "$DIST_DIR"/AlphaJournal-"${VERSION}"-android*
echo "==> Android packaging complete."
