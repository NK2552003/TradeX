#!/usr/bin/env bash
# Build and verify every AlphaJournal release image/package that can be produced on the current machine,
# then generate SHA256SUMS.txt, release-artifacts.json, app-update.json, and RELEASE_NOTES.md.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
INCLUDE_IOS=1
CLEAN_DIST=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist-dir) DIST_DIR="$2"; shift 2 ;;
    --skip-ios) INCLUDE_IOS=0; shift ;;
    --keep-dist) CLEAN_DIST=0; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [[ "$CLEAN_DIST" -eq 1 ]]; then
  rm -rf "$DIST_DIR"
fi
mkdir -p "$DIST_DIR"

META_JSON="$(python3 scripts/release/version_manager.py show)"
VERSION="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["version"])' "$META_JSON")"
TAG="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["tag"])' "$META_JSON")"
OS_NAME="$(uname -s)"

echo "================================================================="
echo " AlphaJournal Local Release Build & Verification (${TAG})"
echo " Host OS: ${OS_NAME} ($(uname -m))"
echo " Output : ${DIST_DIR}"
echo "================================================================="

if [[ "$OS_NAME" == "Darwin" ]]; then
  bash scripts/release/package_macos.sh --dist-dir "$DIST_DIR"
  if [[ "$INCLUDE_IOS" -eq 1 ]]; then
    echo "==> Attempting unsigned iOS .ipa build (best-effort on local macOS)"
    bash scripts/release/package_ios.sh --dist-dir "$DIST_DIR" || \
      echo "WARNING: Unsigned iOS build skipped due to local Xcode/iOS SDK error." >&2
  fi
elif [[ "$OS_NAME" == "Linux" ]]; then
  bash scripts/release/package_linux.sh --dist-dir "$DIST_DIR"
fi

# Android (cross-platform whenever Android SDK is installed)
if [[ -n "${ANDROID_HOME:-}" || -n "${ANDROID_SDK_ROOT:-}" || -d "${HOME}/Library/Android/sdk" || -d "${HOME}/Android/Sdk" ]]; then
  bash scripts/release/package_android.sh --dist-dir "$DIST_DIR"
else
  echo "INFO: Android SDK not detected locally; skipping Android packages."
fi

# Web (cross-platform)
bash scripts/release/package_web.sh --dist-dir "$DIST_DIR"

echo "==> Verifying release hygiene (no debug info, source maps, or secret leaks)"
python3 scripts/release/verify_release_hygiene.py "$DIST_DIR"

# Generate checksums, update manifest, and GitHub Release notes
echo "==> Generating SHA256SUMS.txt and release-artifacts.json"
python3 scripts/release/generate_checksums.py \
  --dist-dir "$DIST_DIR" \
  --tag "$TAG" \
  --unsigned-platform macos \
  --unsigned-platform windows \
  --unsigned-platform linux \
  --unsigned-platform android \
  --unsigned-platform ios

echo "==> Verifying SHA256SUMS.txt"
if command -v shasum >/dev/null 2>&1; then
  (cd "$DIST_DIR" && shasum -a 256 -c SHA256SUMS.txt)
elif command -v sha256sum >/dev/null 2>&1; then
  (cd "$DIST_DIR" && sha256sum -c SHA256SUMS.txt)
fi

echo "==> Generating dist/app-update.json"
python3 scripts/generate_app_update_manifest.py \
  --all-platforms \
  --tag "$TAG" \
  --artifacts-json "$DIST_DIR/release-artifacts.json" \
  --changelog CHANGELOG.md \
  --output "$DIST_DIR/app-update.json"

echo "==> Generating dist/RELEASE_NOTES.md"
python3 scripts/release/generate_changelog.py release-notes \
  --tag "$TAG" \
  --artifacts-json "$DIST_DIR/release-artifacts.json" \
  --out "$DIST_DIR/RELEASE_NOTES.md"

echo ""
echo "==> Local release verification summary (${DIST_DIR}):"
ls -lh "$DIST_DIR"
