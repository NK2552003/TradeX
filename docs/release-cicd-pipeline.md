# AlphaJournal Release, Versioning & Multi-Platform CI/CD Pipeline

This guide documents the end-to-end release lifecycle for **AlphaJournal** (`com.nk2552003.alphajournal`, GitHub repository `NK2552003/TradeX`): canonical versioning, changelog automation, cross-platform installer/image packaging, SHA-256 verification, GitHub Releases publishing, and in-app **Check for updates** synchronization.

## 1. Canonical Versioning (`pubspec.yaml`)

`pubspec.yaml` is the single source of truth for version and build metadata:

```yaml
version: 1.0.0-beta+1
```

| Format | Example for `1.0.0-beta+1` | Consumers |
| --- | --- | --- |
| SemVer | `1.0.0-beta` | Flutter `package_info_plus`, `app-update.json`, `CHANGELOG.md` |
| Git Tag | `v1.0.0-beta` | GitHub Releases, compare links |
| Release Channel | `beta` (`prerelease: true`) | GitHub Pre-release flag, in-app channel badge |
| Android | `versionName=1.0.0-beta`, `versionCode=1` | APK & AAB |
| macOS / iOS | `CFBundleShortVersionString=1.0.0-beta`, `CFBundleVersion=1` | `.app`, `.dmg`, `.ipa` |
| Windows Numeric | `1.0.0.1` | `Runner.rc`, Inno Setup `VersionInfoVersion`, MSIX `Identity@Version` |
| Debian (`.deb`) | `1.0.0~beta-1` | `DEBIAN/control` (`~` sorts before `1.0.0`) |
| RPM (`.rpm`) | `Version: 1.0.0`, `Release: 0.1.beta` | `rpmbuild` spec |

Manage versions with [`scripts/release/version_manager.py`](../scripts/release/version_manager.py):

```bash
python3 scripts/release/version_manager.py show
python3 scripts/release/version_manager.py set 1.0.0-beta --build-number 1
python3 scripts/release/version_manager.py bump prerelease --preid beta
python3 scripts/release/version_manager.py bump promote-stable
```

## 2. Multi-Platform Artifacts & Formats

Every release tag builds and attaches installers/archives for all supported systems:

| Platform | Artifacts Produced | Packaging Script | Notes |
| --- | --- | --- | --- |
| **macOS** | `AlphaJournal-<ver>-macos-<arch>.dmg`, `.zip` | `scripts/release/package_macos.sh` | Local unsigned / ad-hoc signed for beta (`xattr -cr /Applications/AlphaJournal.app` if Gatekeeper prompts); supports optional `MACOS_SIGN_IDENTITY` + `MACOS_CERT_P12_BASE64` |
| **Windows** | `AlphaJournal-<ver>-windows-x64-setup.exe`, `-portable.zip`, `.msix` | `scripts/release/package_windows.ps1` + `packaging/windows/alphajournal.iss` | Inno Setup 6 installer (`alphajournal://` handler, Start Menu/Desktop), portable ZIP, optional MSIX via `makeappx.exe`, optional Authenticode via `WINDOWS_CERT_PFX_BASE64` |
| **Linux** | `AlphaJournal-<ver>-linux-x64.AppImage`, `.deb`, `.rpm`, `.tar.gz` | `scripts/release/package_linux.sh` + `packaging/linux/*` | Universal AppImage, Debian/Ubuntu `.deb`, Fedora/RHEL/openSUSE `.rpm`, portable tarball with `install-user.sh` |
| **Android** | `AlphaJournal-<ver>-android-universal.apk`, `-arm64-v8a.apk`, `-armeabi-v7a.apk`, `-x86_64.apk`, `.aab` | `scripts/release/package_android.sh` | Universal APK and split APKs for direct testing; signed Play App Bundle for Google Play |
| **Web** | `AlphaJournal-<ver>-web.tar.gz`, `.zip` | `scripts/release/package_web.sh` | Static bundle + optional Cloudflare Pages deploy when `CLOUDFLARE_API_TOKEN` & `CLOUDFLARE_ACCOUNT_ID` are configured |
| **iOS** | `AlphaJournal-<ver>-ios-unsigned.ipa` | `scripts/release/package_ios.sh` | Best-effort unsigned archive (`--no-codesign`) for re-signing/QA |
| **Verification & Updates** | `SHA256SUMS.txt`, `release-artifacts.json`, `app-update.json` | `scripts/release/generate_checksums.py`, `scripts/generate_app_update_manifest.py` | Checksums, machine-readable artifact index, and in-app updater manifest |

Split debug symbols (`--obfuscate --split-debug-info=...`) are archived separately as private GitHub Actions workflow artifacts (`symbols-*`, 90-day retention) and never published to public GitHub Releases.

## 3. Automated GitHub Actions CI/CD Workflows

### A. One-Click Tag & Release Automation (`.github/workflows/tag-release.yml`)

Run **Actions → Tag & Release Automation → Run workflow**:

1. Computes the next version (`prerelease`, `patch`, `minor`, `major`, `promote-stable`, `current`, or `explicit`).
2. Updates `pubspec.yaml`, promotes `## [Unreleased]` in `CHANGELOG.md`, and updates `web/app-update.json`.
3. Runs static analysis, Flutter update tests, Python script tests, and Node security/web tests.
4. Commits release metadata to `main`, creates and pushes an annotated Git tag (`v<version>`).
5. Automatically invokes `.github/workflows/release.yml` via `workflow_call` (avoiding GitHub's `GITHUB_TOKEN` push-recursion block).
6. Supports `dry_run: true` to preview version, tag, and changelog diffs without pushing.

### B. Multi-Platform Release Pipeline (`.github/workflows/release.yml`)

Triggered automatically on any `v*` tag push (e.g., `git tag -a v1.0.0-beta -m "AlphaJournal v1.0.0-beta" && git push origin v1.0.0-beta`), via `tag-release.yml`, or via manual `workflow_dispatch`:

1. **`prepare`**: Verifies tag matches `pubspec.yaml` and runs quality/security gates.
2. **Parallel platform jobs**: `build-macos`, `build-windows`, `build-linux`, `build-android`, `build-web`, and `build-ios-unsigned`.
3. **`publish-release`**:
   - Downloads all built packages into `dist/`.
   - Computes `SHA256SUMS.txt` and `release-artifacts.json` and verifies every checksum.
   - Generates live `app-update.json` containing direct HTTPS download URLs, sizes, SHA-256 hashes, channel, tag, and changelog highlights.
   - Generates structured `RELEASE_NOTES.md` (download matrix, changelog, categorized commit log, install instructions, SHA-256 commands).
   - Creates or updates the GitHub Release (automatically marking `-alpha`/`-beta`/`-rc` tags as **Pre-release**) and uploads all attachments.
   - Syncs `dist/app-update.json` back to `web/app-update.json` on `main` (`[skip ci]`).
   - Optionally deploys `build/web` to Cloudflare Pages if Cloudflare secrets are configured.

## 4. Check for Updates Integration

In-app update checks live under [`lib/core/update/`](../lib/core/update/):

- Primary manifest URL: `https://alphajournal.in/app-update.json` (`APP_UPDATE_MANIFEST_URL`)
- Fallback manifest URL: `https://raw.githubusercontent.com/NK2552003/TradeX/main/web/app-update.json` (`APP_UPDATE_FALLBACK_MANIFEST_URL`)
- Strict HTTPS-only validation, 64 KiB streamed response cap, 8-second timeout, 6-hour success cache, 15-minute failure retry, concurrent deduplication, and zero Supabase calls.
- Supports SemVer prerelease ordering (`1.0.0-alpha < 1.0.0-beta < 1.0.0-beta.1 < 1.0.0-rc.1 < 1.0.0`), channel badges (`Beta` / `Stable`), changelog highlights, direct per-platform primary installer download, secondary package format buttons (e.g. `.dmg`/`.zip`, `.exe`/`.zip`/`.msix`, `.AppImage`/`.deb`/`.rpm`/`.tar.gz`, universal/split `.apk`), and `SHA256SUMS.txt` links.

## 5. Local Build & Verification

Test every package that can be built on your local machine before tagging:

```bash
bash scripts/release/build_local_release.sh
```

On macOS with Xcode and Android SDK installed, this builds and verifies:
- macOS `.dmg` (verified via `hdiutil verify`) & `.zip`
- Android Universal APK, Split APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`), and `.aab`
- Web `.tar.gz` & `.zip`
- Unsigned iOS `.ipa` (best-effort)
- `SHA256SUMS.txt` (verified via `shasum -a 256 -c`), `release-artifacts.json`, `app-update.json`, and `RELEASE_NOTES.md`.

## 6. Optional Repository Secrets for Signed Production Releases

All beta builds work with zero signing secrets. Add these secrets later to enable signed production binaries and automatic web deployment:

- **Public Client Config**: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_PUBLISHABLE_KEY`, `REVENUECAT_ANDROID_API_KEY`, `REVENUECAT_IOS_API_KEY`, `RAZORPAY_KEY_ID` (never add AI provider secrets or `service_role` keys!)
- **Android Play Signing**: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`
- **Google Play testing upload**: `PLAY_STORE_SERVICE_ACCOUNT_JSON` (service account JSON with app-level release permission in Play Console)
- **macOS Developer ID Signing**: `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `MACOS_SIGN_IDENTITY`
- **Windows Authenticode Signing**: `WINDOWS_CERT_PFX_BASE64`, `WINDOWS_CERT_PASSWORD`
- **Cloudflare Pages Web Deploy**: `CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`

To send a build to Play testing, run **Actions → Release Multi-Platform Builds → Run workflow**, enable `upload_to_play_store`, and select `internal` or `alpha` (closed testing). Production is intentionally not an automated target; promote a reviewed testing release from Play Console.

Before the first automated upload, create the Play Console app with package name `com.nk2552003.alphajournal`, enroll in Play App Signing, and upload the first signed AAB manually to a testing track. Then configure the upload keystore secrets above and add a Google Play service account JSON as `PLAY_STORE_SERVICE_ACCOUNT_JSON`. The automated workflow uploads only the AAB; it does not upload APKs or publish to production.
