#!/usr/bin/env bash
# Build an unsigned iOS .ipa archive (--no-codesign) for beta distribution / re-signing.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
SYMBOLS_OUT_DIR="${SYMBOLS_OUT_DIR:-$ROOT_DIR/build/release-symbols}"
SKIP_BUILD=0
OBFUSCATE=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist-dir) DIST_DIR="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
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

echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for iOS (unsigned .ipa)"
mkdir -p "$DIST_DIR" "$SYMBOLS_OUT_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"
SYMBOLS_WORK="$ROOT_DIR/build/symbols/ios"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  rm -rf "$SYMBOLS_WORK"
  mkdir -p "$SYMBOLS_WORK"
  python3 scripts/prepare_client_config.py
  flutter pub get

  BUILD_ARGS=(
    build ios --release --no-codesign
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

  flutter "${BUILD_ARGS[@]}"
fi

APP_PATH="$ROOT_DIR/build/ios/iphoneos/Runner.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: Built iOS Runner.app not found at $APP_PATH" >&2
  exit 1
fi

# Preserve external Xcode dSYM bundles privately and strip any debug files from Payload
IOS_PRODUCTS_DIR="$(dirname "$APP_PATH")"
if compgen -G "$IOS_PRODUCTS_DIR/*.dSYM" >/dev/null; then
  mkdir -p "$SYMBOLS_WORK/dSYMs"
  cp -R "$IOS_PRODUCTS_DIR"/*.dSYM "$SYMBOLS_WORK/dSYMs/"
fi

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/alphajournal-ipa.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT
mkdir -p "$STAGE_DIR/Payload"
cp -R "$APP_PATH" "$STAGE_DIR/Payload/Runner.app"
find "$STAGE_DIR/Payload" -type d \( -name '*.dSYM' -o -name '__MACOSX' \) -exec rm -rf {} +
find "$STAGE_DIR/Payload" -type f \( -name '*.symbols' -o -name '*.map' -o -name '.DS_Store' \) -delete

IPA_PATH="$DIST_DIR/AlphaJournal-${VERSION}-ios-unsigned.ipa"
rm -f "$IPA_PATH"
(cd "$STAGE_DIR" && zip -qry "$IPA_PATH" Payload)

if [[ -d "$SYMBOLS_WORK" ]] && [[ -n "$(ls -A "$SYMBOLS_WORK" 2>/dev/null)" ]]; then
  tar -czf "$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-ios-symbols.tar.gz" -C "$SYMBOLS_WORK" .
fi

HYGIENE_ARGS=("$IPA_PATH")
if [[ "${ENVIRONMENT:-}" == "production" || "${CI:-}" == "true" ]]; then
  HYGIENE_ARGS=(--require-production "${HYGIENE_ARGS[@]}")
fi
python3 scripts/release/verify_release_hygiene.py "${HYGIENE_ARGS[@]}"

ls -lh "$IPA_PATH"
echo "==> iOS unsigned IPA packaging complete."
