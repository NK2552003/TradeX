#!/usr/bin/env bash
# Build and archive the AlphaJournal Flutter Web release bundle (.tar.gz and .zip).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
SKIP_BUILD=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist-dir) DIST_DIR="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

VERSION="$(python3 scripts/release/version_manager.py show --format semver)"
BUILD_NUMBER="$(python3 -c 'import json, subprocess; print(json.loads(subprocess.check_output(["python3", "scripts/release/version_manager.py", "show"]))["build_number"])')"

echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for Web"
mkdir -p "$DIST_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  python3 scripts/prepare_client_config.py
  python3 scripts/generate_app_update_manifest.py --platform web --check
  flutter pub get
  flutter build web --release \
    --build-name="$VERSION" \
    --build-number="$BUILD_NUMBER" \
    --dart-define="APP_SEMVER_VERSION=${VERSION}" \
    --dart-define="APP_BUILD_NUMBER=${BUILD_NUMBER}"
fi

WEB_DIR="$ROOT_DIR/build/web"
if [[ ! -d "$WEB_DIR" ]]; then
  echo "ERROR: Built web bundle not found at $WEB_DIR" >&2
  exit 1
fi

TAR_PATH="$DIST_DIR/AlphaJournal-${VERSION}-web.tar.gz"
ZIP_PATH="$DIST_DIR/AlphaJournal-${VERSION}-web.zip"

rm -f "$TAR_PATH" "$ZIP_PATH"
tar -czf "$TAR_PATH" -C "$WEB_DIR" .

python3 - "$WEB_DIR" "$ZIP_PATH" <<'PY'
import sys, zipfile
from pathlib import Path

web_dir = Path(sys.argv[1])
zip_path = Path(sys.argv[2])
with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    for item in sorted(web_dir.rglob("*")):
        if item.is_file():
            zf.write(item, item.relative_to(web_dir))
PY

ls -lh "$TAR_PATH" "$ZIP_PATH"
echo "==> Web packaging complete."
