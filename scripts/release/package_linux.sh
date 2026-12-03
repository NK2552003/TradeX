#!/usr/bin/env bash
# Build and package AlphaJournal for Linux x64:
# - Portable tarball (.tar.gz)
# - Debian / Ubuntu package (.deb)
# - Fedora / RHEL / openSUSE package (.rpm)
# - Universal AppImage (.AppImage)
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

META_JSON="$(python3 scripts/release/version_manager.py show)"
VERSION="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["version"])' "$META_JSON")"
BUILD_NUMBER="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["build_number"])' "$META_JSON")"
DEB_VERSION="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["deb_version"])' "$META_JSON")"
RPM_VERSION="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["rpm_version"])' "$META_JSON")"
RPM_RELEASE="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["rpm_release"])' "$META_JSON")"

ARCH="$(uname -m)"
if [[ "$ARCH" == "aarch64" || "$ARCH" == "arm64" ]]; then
  ARCH_SLUG="arm64"
  DEB_ARCH="arm64"
  RPM_ARCH="aarch64"
  APPIMAGE_ARCH="aarch64"
else
  ARCH_SLUG="x64"
  DEB_ARCH="amd64"
  RPM_ARCH="x86_64"
  APPIMAGE_ARCH="x86_64"
fi

echo "==> Packaging AlphaJournal ${VERSION}+${BUILD_NUMBER} for Linux (${ARCH_SLUG})"

mkdir -p "$DIST_DIR" "$SYMBOLS_OUT_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"
SYMBOLS_WORK="$ROOT_DIR/build/symbols/linux-${ARCH_SLUG}"
rm -rf "$SYMBOLS_WORK"
mkdir -p "$SYMBOLS_WORK"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "==> Preparing public client configuration"
  python3 scripts/prepare_client_config.py
  flutter pub get

  BUILD_ARGS=(
    build linux --release
    --tree-shake-icons
    "--build-name=${VERSION}"
    "--build-number=${BUILD_NUMBER}"
    "--dart-define=APP_SEMVER_VERSION=${VERSION}"
    "--dart-define=APP_BUILD_NUMBER=${BUILD_NUMBER}"
  )
  if [[ "$OBFUSCATE" -eq 1 ]]; then
    BUILD_ARGS+=(--obfuscate "--split-debug-info=${SYMBOLS_WORK}")
  fi

  echo "==> Running: flutter ${BUILD_ARGS[*]}"
  flutter "${BUILD_ARGS[@]}"
fi

BUNDLE_DIR="$ROOT_DIR/build/linux/${ARCH_SLUG}/release/bundle"
if [[ ! -d "$BUNDLE_DIR" ]]; then
  # Fallback for older/alternate Flutter arch path
  BUNDLE_DIR="$ROOT_DIR/build/linux/x64/release/bundle"
fi
if [[ ! -x "$BUNDLE_DIR/AlphaJournal" ]]; then
  echo "ERROR: Built Linux executable not found at $BUNDLE_DIR/AlphaJournal" >&2
  exit 1
fi

ICON_SRC="$ROOT_DIR/assets/icon/logo-512.png"
[[ -f "$ICON_SRC" ]] || ICON_SRC="$ROOT_DIR/assets/icon/icon.png"
DESKTOP_SRC="$ROOT_DIR/packaging/linux/com.nk2552003.alphajournal.desktop"
METAINFO_SRC="$ROOT_DIR/packaging/linux/com.nk2552003.alphajournal.metainfo.xml"

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/alphajournal-linux.XXXXXX")"
trap 'rm -rf "$WORK_TMP"' EXIT

# Stage a clean release bundle stripped of debug artifacts and ELF debug sections
# (leaving Flutter's AOT libapp.so and engine libflutter_linux_gtk.so untouched).
CLEAN_BUNDLE="$WORK_TMP/clean-bundle"
mkdir -p "$CLEAN_BUNDLE"
cp -a "$BUNDLE_DIR/." "$CLEAN_BUNDLE/"
find "$CLEAN_BUNDLE" -type f \( \
  -name '*.debug' -o \
  -name '*.symbols' -o \
  -name '*.map' -o \
  -name '*.dwo' -o \
  -name '*.dwp' -o \
  -name '.DS_Store' \
\) -delete
if command -v strip >/dev/null 2>&1; then
  strip --strip-debug "$CLEAN_BUNDLE/AlphaJournal" 2>/dev/null || true
  if [[ -d "$CLEAN_BUNDLE/lib" ]]; then
    while IFS= read -r -d '' so_file; do
      so_name="$(basename "$so_file")"
      case "$so_name" in
        libapp.so|libflutter_linux_gtk.so) continue ;;
      esac
      strip --strip-debug "$so_file" 2>/dev/null || true
    done < <(find "$CLEAN_BUNDLE/lib" -maxdepth 1 -type f -name '*.so*' -print0)
  fi
fi
BUNDLE_DIR="$CLEAN_BUNDLE"

# 1. Portable Tarball (.tar.gz)
echo "==> Building Linux portable tarball (.tar.gz)"
TAR_STAGE="$WORK_TMP/tarball/AlphaJournal"
mkdir -p "$TAR_STAGE"
cp -a "$BUNDLE_DIR/." "$TAR_STAGE/"
cp "$ICON_SRC" "$TAR_STAGE/com.nk2552003.alphajournal.png"
cp "$DESKTOP_SRC" "$TAR_STAGE/com.nk2552003.alphajournal.desktop"
cat > "$TAR_STAGE/install-user.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="${HOME}/.local/share/alphajournal"
BIN_DIR="${HOME}/.local/bin"
APPS_DIR="${HOME}/.local/share/applications"
ICONS_DIR="${HOME}/.local/share/icons/hicolor/512x512/apps"

mkdir -p "$APP_DIR" "$BIN_DIR" "$APPS_DIR" "$ICONS_DIR"
cp -a "$SRC_DIR/." "$APP_DIR/"
ln -sf "$APP_DIR/AlphaJournal" "$BIN_DIR/alphajournal"
cp "$SRC_DIR/com.nk2552003.alphajournal.png" "$ICONS_DIR/com.nk2552003.alphajournal.png"
sed "s|^Exec=.*|Exec=${APP_DIR}/AlphaJournal %u|" \
  "$SRC_DIR/com.nk2552003.alphajournal.desktop" \
  > "$APPS_DIR/com.nk2552003.alphajournal.desktop"
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APPS_DIR" || true
echo "Installed AlphaJournal to ${APP_DIR}. Launch via 'alphajournal' or your application menu."
EOF
chmod 0755 "$TAR_STAGE/install-user.sh"
TAR_PATH="$DIST_DIR/AlphaJournal-${VERSION}-linux-${ARCH_SLUG}.tar.gz"
tar -czf "$TAR_PATH" -C "$WORK_TMP/tarball" AlphaJournal

# 2. Debian / Ubuntu Package (.deb)
if command -v dpkg-deb >/dev/null 2>&1; then
  echo "==> Building Debian/Ubuntu package (.deb)"
  DEB_ROOT="$WORK_TMP/deb"
  mkdir -p \
    "$DEB_ROOT/DEBIAN" \
    "$DEB_ROOT/opt/alphajournal" \
    "$DEB_ROOT/usr/bin" \
    "$DEB_ROOT/usr/share/applications" \
    "$DEB_ROOT/usr/share/metainfo" \
    "$DEB_ROOT/usr/share/icons/hicolor/512x512/apps"

  cp -a "$BUNDLE_DIR/." "$DEB_ROOT/opt/alphajournal/"
  ln -s /opt/alphajournal/AlphaJournal "$DEB_ROOT/usr/bin/alphajournal"
  cp "$DESKTOP_SRC" "$DEB_ROOT/usr/share/applications/com.nk2552003.alphajournal.desktop"
  cp "$METAINFO_SRC" "$DEB_ROOT/usr/share/metainfo/com.nk2552003.alphajournal.metainfo.xml"
  cp "$ICON_SRC" "$DEB_ROOT/usr/share/icons/hicolor/512x512/apps/com.nk2552003.alphajournal.png"

  INSTALLED_SIZE_KB="$(du -sk "$DEB_ROOT/opt/alphajournal" | awk '{print $1}')"
  cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: alphajournal
Version: ${DEB_VERSION}
Section: finance
Priority: optional
Architecture: ${DEB_ARCH}
Installed-Size: ${INSTALLED_SIZE_KB}
Depends: libgtk-3-0, libsecret-1-0, libgstreamer1.0-0, libgstreamer-plugins-base1.0-0
Maintainer: AlphaJournal <alphajournalin@gmail.com>
Homepage: https://alphajournal.in
Description: AlphaJournal trading journal and portfolio workspace
 AlphaJournal unifies trade journaling, linked Markdown notes, strategy
 playbooks, trading calculators, global and Indian market intelligence,
 community feeds, and AI-assisted review.
EOF

  cat > "$DEB_ROOT/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t /usr/share/icons/hicolor || true
EOF
  cat > "$DEB_ROOT/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t /usr/share/icons/hicolor || true
EOF
  chmod 0755 "$DEB_ROOT/DEBIAN/postinst" "$DEB_ROOT/DEBIAN/postrm"

  DEB_PATH="$DIST_DIR/AlphaJournal-${VERSION}-linux-${ARCH_SLUG}.deb"
  dpkg-deb --build --root-owner-group "$DEB_ROOT" "$DEB_PATH"
else
  echo "WARNING: dpkg-deb not installed; skipping .deb build" >&2
fi

# 3. Fedora / RHEL / openSUSE Package (.rpm)
if command -v rpmbuild >/dev/null 2>&1; then
  echo "==> Building RPM package (.rpm)"
  RPM_TOP="$WORK_TMP/rpmbuild"
  mkdir -p "$RPM_TOP"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
  cat > "$RPM_TOP/SPECS/alphajournal.spec" <<EOF
%define _build_id_links none
%global debug_package %{nil}

Name:           alphajournal
Version:        ${RPM_VERSION}
Release:        ${RPM_RELEASE}
Summary:        AlphaJournal trading journal and portfolio workspace
License:        Apache-2.0
URL:            https://alphajournal.in
AutoReqProv:    no

%description
AlphaJournal unifies trade journaling, linked Markdown notes, strategy
playbooks, trading calculators, global and Indian market intelligence,
community feeds, and AI-assisted review.

%install
mkdir -p %{buildroot}/opt/alphajournal
mkdir -p %{buildroot}/usr/bin
mkdir -p %{buildroot}/usr/share/applications
mkdir -p %{buildroot}/usr/share/metainfo
mkdir -p %{buildroot}/usr/share/icons/hicolor/512x512/apps
cp -a "${BUNDLE_DIR}/." %{buildroot}/opt/alphajournal/
ln -s /opt/alphajournal/AlphaJournal %{buildroot}/usr/bin/alphajournal
cp "${DESKTOP_SRC}" %{buildroot}/usr/share/applications/com.nk2552003.alphajournal.desktop
cp "${METAINFO_SRC}" %{buildroot}/usr/share/metainfo/com.nk2552003.alphajournal.metainfo.xml
cp "${ICON_SRC}" %{buildroot}/usr/share/icons/hicolor/512x512/apps/com.nk2552003.alphajournal.png

%files
/opt/alphajournal
/usr/bin/alphajournal
/usr/share/applications/com.nk2552003.alphajournal.desktop
/usr/share/metainfo/com.nk2552003.alphajournal.metainfo.xml
/usr/share/icons/hicolor/512x512/apps/com.nk2552003.alphajournal.png

%post
update-desktop-database /usr/share/applications >/dev/null 2>&1 || true

%postun
update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
EOF
  rpmbuild --define "_topdir ${RPM_TOP}" --target "${RPM_ARCH}" -bb "$RPM_TOP/SPECS/alphajournal.spec"
  BUILT_RPM="$(find "$RPM_TOP/RPMS" -name '*.rpm' | head -n 1)"
  if [[ -n "$BUILT_RPM" ]]; then
    cp "$BUILT_RPM" "$DIST_DIR/AlphaJournal-${VERSION}-linux-${ARCH_SLUG}.rpm"
  fi
else
  echo "WARNING: rpmbuild not installed; skipping .rpm build" >&2
fi

# 4. Universal AppImage (.AppImage)
APPIMAGETOOL_BIN="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
if [[ -n "$APPIMAGETOOL_BIN" && -x "$APPIMAGETOOL_BIN" ]]; then
  echo "==> Building Universal Linux AppImage (.AppImage)"
  APPDIR="$WORK_TMP/AlphaJournal.AppDir"
  mkdir -p \
    "$APPDIR/usr/bin" \
    "$APPDIR/usr/share/applications" \
    "$APPDIR/usr/share/metainfo" \
    "$APPDIR/usr/share/icons/hicolor/512x512/apps"

  cp -a "$BUNDLE_DIR/." "$APPDIR/usr/bin/"
  cp "$ICON_SRC" "$APPDIR/com.nk2552003.alphajournal.png"
  cp "$ICON_SRC" "$APPDIR/.DirIcon"
  cp "$ICON_SRC" "$APPDIR/usr/share/icons/hicolor/512x512/apps/com.nk2552003.alphajournal.png"
  sed 's|^Exec=.*|Exec=AlphaJournal %u|' "$DESKTOP_SRC" > "$APPDIR/com.nk2552003.alphajournal.desktop"
  cp "$APPDIR/com.nk2552003.alphajournal.desktop" "$APPDIR/usr/share/applications/com.nk2552003.alphajournal.desktop"
  cp "$METAINFO_SRC" "$APPDIR/usr/share/metainfo/com.nk2552003.alphajournal.metainfo.xml"

  cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
set -e
HERE="$(dirname "$(readlink -f "${0}")")"
export LD_LIBRARY_PATH="${HERE}/usr/bin/lib:${LD_LIBRARY_PATH:-}"
exec "${HERE}/usr/bin/AlphaJournal" "$@"
EOF
  chmod 0755 "$APPDIR/AppRun"

  APPIMAGE_PATH="$DIST_DIR/AlphaJournal-${VERSION}-linux-${ARCH_SLUG}.AppImage"
  ARCH="$APPIMAGE_ARCH" APPIMAGE_EXTRACT_AND_RUN=1 "$APPIMAGETOOL_BIN" --no-appstream "$APPDIR" "$APPIMAGE_PATH"
  chmod 0755 "$APPIMAGE_PATH"
else
  echo "WARNING: appimagetool not found (set APPIMAGETOOL=/path/to/appimagetool); skipping .AppImage build" >&2
fi

# Archive split debug symbols separately from public dist/
if [[ -d "$SYMBOLS_WORK" ]] && [[ -n "$(ls -A "$SYMBOLS_WORK" 2>/dev/null)" ]]; then
  tar -czf "$SYMBOLS_OUT_DIR/AlphaJournal-${VERSION}-linux-${ARCH_SLUG}-symbols.tar.gz" -C "$SYMBOLS_WORK" .
fi

HYGIENE_ARGS=("$DIST_DIR")
if [[ "${ENVIRONMENT:-}" == "production" || "${CI:-}" == "true" ]]; then
  HYGIENE_ARGS=(--require-production "${HYGIENE_ARGS[@]}")
fi
python3 scripts/release/verify_release_hygiene.py "${HYGIENE_ARGS[@]}"

ls -lh "$DIST_DIR"/AlphaJournal-"${VERSION}"-linux*
echo "==> Linux packaging complete."
