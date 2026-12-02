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
    "--build-name=${VERSION}"
    "--build-number=${BUILD_NUMBER}"
    "--dart-define=APP_SEMVER_VERSION=${VERSION}"
    "--dart-define=APP_BUILD_NUMBER=${BUILD_NUMBER}"
  )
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

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/alphajournal-ipa.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT
mkdir -p "$STAGE_DIR/Payload"
cp -R "$APP_PATH" "$STAGE_DIR/Payload/Runner.app"

IPA_PATH="$DIST_DIR/AlphaJournal-${VERSION}-ios-unsigned.ipa"
rm -f "$IPA_PATH"
(cd "$STAGE_DIR" && zip -qry "$IPA_PATH" Payload)

if [[ -d "$SYMBOLS_WORK" ]] && [[ -n "$(ls -A "$SYMBOLS_WORK" 2>/dev/null)" ]]; then
  tar -czf "$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-ios-symbols.tar.gz" -C "$SYMBOLS_WORK" .
fi

ls -lh "$IPA_PATH"
echo "==> iOS unsigned IPA packaging complete."
