#!/usr/bin/env bash
# Build and package all AlphaJournal Android artifacts:
# - Universal APK
# - Split-per-ABI APKs (arm64-v8a, armeabi-v7a, x86_64)
# - Google Play Android App Bundle (.aab)
#
# Usage:
#   ENVIRONMENT=production bash scripts/release/package_android.sh --dist-dir dist
#   ENVIRONMENT=production bash scripts/release/package_android.sh --dist-dir dist --aab-only
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
SYMBOLS_OUT_DIR="${SYMBOLS_OUT_DIR:-$ROOT_DIR/build/release-symbols}"
OBFUSCATE=1
AAB_ONLY=0
BUILD_NUMBER_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist-dir) DIST_DIR="$2"; shift 2 ;;
    --no-obfuscate) OBFUSCATE=0; shift ;;
    --aab-only) AAB_ONLY=1; shift ;;
    --build-number) BUILD_NUMBER_OVERRIDE="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

if [[ "${CI:-}" == "true" && "$OBFUSCATE" -ne 1 ]]; then
  echo "ERROR: --no-obfuscate is forbidden in CI release builds." >&2
  exit 1
fi

IS_PRODUCTION=0
if [[ "${ENVIRONMENT:-}" == "production" || "${CI:-}" == "true" ]]; then
  IS_PRODUCTION=1
fi

if [[ "$IS_PRODUCTION" -eq 1 && "${ALLOW_DEBUG_SIGNED_RELEASE:-}" != "true" && ! -f "$ROOT_DIR/android/key.properties" ]]; then
  echo "ERROR: android/key.properties is required for production Android releases." >&2
  echo "       Configure your upload keystore in android/key.properties, or set" >&2
  echo "       ALLOW_DEBUG_SIGNED_RELEASE=true for local unsigned pre-release testing." >&2
  exit 1
fi

VERSION="$(python3 scripts/release/version_manager.py show --format semver)"
BUILD_NUMBER="${BUILD_NUMBER_OVERRIDE:-$(python3 -c 'import json, subprocess; print(json.loads(subprocess.check_output(["python3", "scripts/release/version_manager.py", "show"]))["build_number"])')}"

if ! [[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
  echo "ERROR: Android versionCode (build_number) must be a positive integer, got '${BUILD_NUMBER}'." >&2
  exit 1
fi

if [[ "$AAB_ONLY" -eq 1 ]]; then
  echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for Android (Play Store AAB only)"
else
  echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for Android (Universal APK, Split APKs, AAB)"
fi

mkdir -p "$DIST_DIR" "$SYMBOLS_OUT_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"
SYMBOLS_OUT_DIR="$(cd "$SYMBOLS_OUT_DIR" && pwd)"
SYMBOLS_WORK="$ROOT_DIR/build/symbols/android"
rm -rf "$SYMBOLS_WORK"
mkdir -p "$SYMBOLS_WORK/universal" "$SYMBOLS_WORK/split" "$SYMBOLS_WORK/aab"

# Remove stale Android bundles for other versions from dist/ so uploads stay clean.
rm -f "$DIST_DIR"/AlphaJournal-*-android*.apk "$DIST_DIR"/AlphaJournal-*-android*.aab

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
for push_key in FIREBASE_API_KEY FIREBASE_APP_ID FIREBASE_MESSAGING_SENDER_ID FIREBASE_PROJECT_ID; do
  if [[ -n "${!push_key:-}" ]]; then
    COMMON_FLAGS+=("--dart-define=${push_key}=${!push_key}")
  fi
done

if [[ "$AAB_ONLY" -eq 0 ]]; then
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
fi

# 3. Android App Bundle (.aab)
echo "==> Building Android App Bundle (.aab)"
AAB_FLAGS=("${COMMON_FLAGS[@]}")
if [[ "$OBFUSCATE" -eq 1 ]]; then
  AAB_FLAGS+=(--obfuscate "--split-debug-info=${SYMBOLS_WORK}/aab")
fi
flutter build appbundle "${AAB_FLAGS[@]}"
AAB_OUT="$DIST_DIR/AlphaJournal-${VERSION}-android.aab"
cp "$ROOT_DIR/build/app/outputs/bundle/release/app-release.aab" "$AAB_OUT"

# Preserve R8/ProGuard de-obfuscation mapping strictly in private symbols directory
R8_MAPPING="$ROOT_DIR/build/app/outputs/mapping/release/mapping.txt"
MAPPING_OUT=""
if [[ -f "$R8_MAPPING" ]]; then
  cp "$R8_MAPPING" "$SYMBOLS_WORK/mapping.txt"
  MAPPING_OUT="$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-android-mapping.txt"
  cp "$R8_MAPPING" "$MAPPING_OUT"
fi

# Archive split debug symbols separately from public dist/
SYMBOLS_ARCHIVE="$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-android-symbols.tar.gz"
if [[ -d "$SYMBOLS_WORK" ]]; then
  tar -czf "$SYMBOLS_ARCHIVE" -C "$SYMBOLS_WORK" .
fi

echo "==> Verifying AAB native library stripping (DWARF) and 16 KB page alignment"
python3 - "$AAB_OUT" <<'PY'
import struct, sys, zipfile

aab_path = sys.argv[1]
errors = []
checked = 0
with zipfile.ZipFile(aab_path) as zf:
    for name in zf.namelist():
        if not (name.startswith("base/lib/") and name.endswith(".so")):
            continue
        checked += 1
        data = zf.read(name)
        if b".debug_info" in data or b".debug_line" in data:
            errors.append(f"Unstripped DWARF debug section found in {name}")
        if len(data) >= 64 and data[:4] == b"\x7fELF" and data[4] == 2:
            e_phoff = struct.unpack_from("<Q", data, 32)[0]
            e_phentsize = struct.unpack_from("<H", data, 54)[0]
            e_phnum = struct.unpack_from("<H", data, 56)[0]
            for i in range(e_phnum):
                off = e_phoff + i * e_phentsize
                p_type = struct.unpack_from("<I", data, off)[0]
                if p_type == 1:  # PT_LOAD
                    p_align = struct.unpack_from("<Q", data, off + 48)[0]
                    if p_align < 16384:
                        errors.append(
                            f"64-bit library {name} PT_LOAD alignment is {p_align} (< 16384)"
                        )
                        break

if checked == 0:
    errors.append("No native .so libraries found inside AAB")
if errors:
    for err in errors:
        print(f"ERROR: {err}", file=sys.stderr)
    sys.exit(1)
print(f"Verified {checked} native .so libraries: all DWARF-stripped and 16 KB aligned.")
PY

if [[ "$IS_PRODUCTION" -eq 1 && "${ALLOW_DEBUG_SIGNED_RELEASE:-}" != "true" ]]; then
  JARSIGNER_BIN=""
  for candidate in \
    "${JAVA_HOME:+${JAVA_HOME}/bin/jarsigner}" \
    "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/jarsigner" \
    "$(command -v jarsigner 2>/dev/null || true)"; do
    if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" -help >/dev/null 2>&1; then
      JARSIGNER_BIN="$candidate"
      break
    fi
  done
  if [[ -n "$JARSIGNER_BIN" ]]; then
    echo "==> Verifying release keystore signature on AAB"
    CERT_OUT="$("$JARSIGNER_BIN" -verify -certs "$AAB_OUT" 2>&1 || true)"
    if ! grep -q "jar verified." <<<"$CERT_OUT"; then
      echo "ERROR: AAB signature verification failed:" >&2
      echo "$CERT_OUT" >&2
      exit 1
    fi
    if grep -q "CN=Android Debug" <<<"$CERT_OUT"; then
      echo "ERROR: AAB is signed with the Android Debug certificate. Google Play will reject it." >&2
      exit 1
    fi
    echo "Verified release upload-key signature (not Android Debug)."
  fi
fi

ANDROID_ARTIFACTS=("$DIST_DIR"/AlphaJournal-"${VERSION}"-android*)
HYGIENE_ARGS=("${ANDROID_ARTIFACTS[@]}")
if [[ "$IS_PRODUCTION" -eq 1 ]]; then
  HYGIENE_ARGS=(--require-production "${HYGIENE_ARGS[@]}")
fi
python3 scripts/release/verify_release_hygiene.py "${HYGIENE_ARGS[@]}"

ls -lh "${ANDROID_ARTIFACTS[@]}"
echo ""
echo "==> Android packaging complete (${VERSION}+${BUILD_NUMBER}, versionCode=${BUILD_NUMBER})."
echo "    Play Console AAB        : ${AAB_OUT}"
if [[ -n "$MAPPING_OUT" ]]; then
  echo "    Play R8 mapping (upload): ${MAPPING_OUT}"
fi
echo "    Private symbols archive : ${SYMBOLS_ARCHIVE}"
