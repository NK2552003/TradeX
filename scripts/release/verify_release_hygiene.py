#!/usr/bin/env python3
"""Verify AlphaJournal release bundles contain no debug info, source maps, or secret leaks.

Scans directories, standalone files, and release archives (.zip, .tar.gz, .tgz,
.ipa, .apk, .aab, .msix) to guarantee that public release outputs never include:
- Source maps (*.map, *.js.deps, or JS `//# sourceMappingURL=` comments)
- Native/Dart debug symbols (*.symbols, *.pdb, *.dSYM, *.debug, *.ilk, *.exp, mapping.txt)
- Keystores / signing material (*.jks, *.keystore, *.p12, *.pfx, key.properties)
- Raw .env files, OS junk (.DS_Store, Thumbs.db, __MACOSX)
- Server secrets or test-only billing keys inside bundled client.env files
"""

from __future__ import annotations

import argparse
import re
import sys
import tarfile
import zipfile
from pathlib import Path

FORBIDDEN_DIR_SUFFIXES = (".dsym",)
FORBIDDEN_DIR_NAMES = {"__macosx"}

FORBIDDEN_EXACT_NAMES = {
    ".env",
    ".env.local",
    ".env.production",
    ".env.development",
    ".env.staging",
    ".env.test",
    "key.properties",
    "mapping.txt",
    ".ds_store",
    "thumbs.db",
    ".last_build_id",
}

FORBIDDEN_FILE_SUFFIXES = (
    ".map",
    ".js.deps",
    ".symbols",
    ".pdb",
    ".ilk",
    ".exp",
    ".iobj",
    ".ipdb",
    ".debug",
    ".dwo",
    ".dwp",
    ".so.sym",
    ".jks",
    ".keystore",
    ".p12",
    ".pfx",
    "-symbols.tar.gz",
    "-symbols.tgz",
    "-symbols.zip",
)

ZIP_LIKE_SUFFIXES = (".zip", ".ipa", ".apk", ".aab", ".msix")
TAR_LIKE_SUFFIXES = (".tar.gz", ".tgz", ".tar")

FORBIDDEN_CLIENT_ENV_KEYS = {
    "SUPABASE_SERVICE_ROLE_KEY",
    "SERVICE_ROLE_KEY",
    "OPENAI_API_KEY",
    "OPEN_AI_KEY",
    "GEMINI_API_KEY",
    "OPENROUTER_API_KEY",
    "CLAUDE_API_KEY",
    "ANTHROPIC_API_KEY",
    "RAZORPAY_KEY_SECRET",
    "RAZORPAY_SECRET_KEY",
    "RAZORPAY_WEBHOOK_SECRET",
    "GOOGLE_CLIENT_SECRET",
    "REVENUECAT_SECRET_KEY",
    "REVENUECAT_WEBHOOK_SECRET",
    "FIREBASE_PRIVATE_KEY",
    "DATABASE_URL",
    "POSTGRES_PASSWORD",
    "ADMIN_KEY",
}

PRODUCTION_FORBIDDEN_ENV_KEYS = {
    "REVENUECAT_TEST_API_KEY",
    "RAZORPAY_TEST_KEY_ID",
}

SOURCE_MAP_URL_RE = re.compile(rb"^[ \t]*//[#@][ \t]*sourceMappingURL=", re.MULTILINE)
SOURCE_MAP_LINE_STRIP_RE = re.compile(rb"\r?\n?[ \t]*//[#@][ \t]*sourceMappingURL=[^\r\n]*")
MAX_JS_INSPECT_BYTES = 25 * 1024 * 1024


def scrub_web_directory(web_dir: Path) -> tuple[int, int]:
    """Remove debug files/symbols/maps and strip sourceMappingURL comments from a Flutter Web bundle."""
    import shutil

    removed_paths = 0
    cleaned_js = 0
    if not web_dir.is_dir():
        return removed_paths, cleaned_js

    # Remove forbidden debug directories first
    for item in sorted(web_dir.rglob("*"), reverse=True):
        if item.is_dir():
            lower_name = item.name.lower()
            if lower_name in FORBIDDEN_DIR_NAMES or lower_name.endswith(FORBIDDEN_DIR_SUFFIXES):
                shutil.rmtree(item, ignore_errors=True)
                removed_paths += 1

    # Remove forbidden debug files and strip sourceMappingURL comments from JS files
    for item in sorted(web_dir.rglob("*")):
        if not item.is_file():
            continue
        lower_name = item.name.lower()
        if (
            lower_name in FORBIDDEN_EXACT_NAMES
            or lower_name == ".gitkeep"
            or lower_name.endswith(FORBIDDEN_FILE_SUFFIXES)
        ):
            item.unlink(missing_ok=True)
            removed_paths += 1
            continue
        if _is_js_path(lower_name) and item.stat().st_size <= MAX_JS_INSPECT_BYTES:
            raw = item.read_bytes()
            cleaned = SOURCE_MAP_LINE_STRIP_RE.sub(b"", raw)
            if cleaned != raw:
                item.write_bytes(cleaned)
                cleaned_js += 1

    return removed_paths, cleaned_js


def _normalized_parts(virtual_path: str) -> list[str]:
    cleaned = virtual_path.replace("\\", "/")
    while cleaned.startswith("./"):
        cleaned = cleaned[2:]
    cleaned = cleaned.lstrip("/")
    return [part for part in cleaned.split("/") if part and part != "."]


def check_virtual_path(virtual_path: str, source_label: str) -> list[str]:
    """Return hygiene violation messages for a file/directory path."""
    violations: list[str] = []
    parts = _normalized_parts(virtual_path)
    if not parts:
        return violations

    for segment in parts[:-1]:
        lower_seg = segment.lower()
        if lower_seg in FORBIDDEN_DIR_NAMES or lower_seg.endswith(FORBIDDEN_DIR_SUFFIXES):
            violations.append(
                f"{source_label}: forbidden debug/metadata directory '{segment}' in '{virtual_path}'"
            )
            return violations

    leaf = parts[-1]
    lower_leaf = leaf.lower()
    if lower_leaf in FORBIDDEN_DIR_NAMES or lower_leaf.endswith(FORBIDDEN_DIR_SUFFIXES):
        violations.append(f"{source_label}: forbidden debug bundle '{virtual_path}'")
        return violations

    if lower_leaf in FORBIDDEN_EXACT_NAMES:
        violations.append(f"{source_label}: forbidden release file '{virtual_path}'")
        return violations

    for suffix in FORBIDDEN_FILE_SUFFIXES:
        if lower_leaf.endswith(suffix):
            violations.append(
                f"{source_label}: forbidden debug/secret artifact ({suffix}) '{virtual_path}'"
            )
            return violations

    return violations


def check_client_env_content(
    content: str,
    location: str,
    *,
    require_production: bool = False,
) -> list[str]:
    """Verify bundled client.env contains no server secrets or test-only keys in production."""
    violations: list[str] = []
    parsed: dict[str, str] = {}
    for raw_line in content.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        normalized_key = key.strip().upper()
        stripped_value = value.strip()
        parsed[normalized_key] = stripped_value

        base_key = normalized_key
        for prefix in ("NEXT_PUBLIC_", "VITE_", "REACT_APP_"):
            if base_key.startswith(prefix):
                base_key = base_key[len(prefix):]

        if base_key in FORBIDDEN_CLIENT_ENV_KEYS and stripped_value:
            violations.append(
                f"{location}: server secret key '{normalized_key}' must never be bundled in client.env"
            )

    is_prod = require_production or parsed.get("ENVIRONMENT", "").lower() == "production"
    if is_prod:
        for test_key in sorted(PRODUCTION_FORBIDDEN_ENV_KEYS):
            if parsed.get(test_key):
                violations.append(
                    f"{location}: test-only key '{test_key}' is forbidden in production client.env"
                )
        razorpay_id = parsed.get("RAZORPAY_KEY_ID", "")
        if razorpay_id.startswith("rzp_test_"):
            violations.append(
                f"{location}: test Razorpay key prefix ('rzp_test_') is forbidden in production client.env"
            )
        if parsed.get("ADSENSE_PREVIEW", "").lower() == "true":
            violations.append(
                f"{location}: ADSENSE_PREVIEW=true is forbidden in production client.env"
            )

    return violations


def _has_source_map_reference(tail_bytes: bytes) -> bool:
    return bool(SOURCE_MAP_URL_RE.search(tail_bytes))


def _is_client_env_path(virtual_path: str) -> bool:
    lower = virtual_path.replace("\\", "/").lower()
    return lower == "client.env" or lower.endswith("/assets/config/client.env") or lower.endswith("/client.env")


def _is_js_path(virtual_path: str) -> bool:
    lower = virtual_path.lower()
    return lower.endswith(".js") or lower.endswith(".mjs")


def _is_allowed_aab_bundle_symbol(archive_name: str, entry_name: str) -> bool:
    """Allow Play Store native SYMBOL_TABLE metadata inside .aab bundles only.

    Flutter's `flutter build appbundle --release` enforces that AGP's extracted
    `BUNDLE-METADATA/com.android.tools.build.debugsymbols/<abi>/*.so.sym` files
    exist to verify native libraries were stripped. Google Play removes all
    `BUNDLE-METADATA/` entries before delivering APKs to end-user devices.
    """
    if not archive_name.lower().endswith(".aab"):
        return False
    normalized = entry_name.replace("\\", "/").lstrip("/")
    return normalized.startswith(
        "BUNDLE-METADATA/com.android.tools.build.debugsymbols/"
    ) and normalized.lower().endswith(".so.sym")


def inspect_zip_archive(
    archive_path: Path,
    *,
    require_production: bool = False,
) -> tuple[list[str], int]:
    violations: list[str] = []
    inspected = 0
    label = archive_path.name
    try:
        with zipfile.ZipFile(archive_path, "r") as zf:
            for info in zf.infolist():
                inspected += 1
                if not _is_allowed_aab_bundle_symbol(label, info.filename):
                    violations.extend(check_virtual_path(info.filename, label))
                if info.is_dir():
                    continue
                if _is_client_env_path(info.filename):
                    raw = zf.read(info).decode("utf-8", errors="replace")
                    violations.extend(
                        check_client_env_content(
                            raw,
                            f"{label}:{info.filename}",
                            require_production=require_production,
                        )
                    )
                elif _is_js_path(info.filename) and info.file_size <= MAX_JS_INSPECT_BYTES:
                    data = zf.read(info)
                    if _has_source_map_reference(data):
                        violations.append(
                            f"{label}: JS sourceMappingURL reference found in '{info.filename}'"
                        )
    except zipfile.BadZipFile:
        violations.append(f"{label}: invalid or corrupted zip archive")
    return violations, inspected


def inspect_tar_archive(
    archive_path: Path,
    *,
    require_production: bool = False,
) -> tuple[list[str], int]:
    violations: list[str] = []
    inspected = 0
    label = archive_path.name
    try:
        with tarfile.open(archive_path, "r:*") as tf:
            for member in tf.getmembers():
                inspected += 1
                violations.extend(check_virtual_path(member.name, label))
                if not member.isfile():
                    continue
                if _is_client_env_path(member.name):
                    handle = tf.extractfile(member)
                    if handle is not None:
                        raw = handle.read().decode("utf-8", errors="replace")
                        violations.extend(
                            check_client_env_content(
                                raw,
                                f"{label}:{member.name}",
                                require_production=require_production,
                            )
                        )
                elif _is_js_path(member.name) and member.size <= MAX_JS_INSPECT_BYTES:
                    handle = tf.extractfile(member)
                    if handle is not None:
                        data = handle.read()
                        if _has_source_map_reference(data):
                            violations.append(
                                f"{label}: JS sourceMappingURL reference found in '{member.name}'"
                            )
    except tarfile.TarError:
        violations.append(f"{label}: invalid or corrupted tar archive")
    return violations, inspected


def inspect_file(
    file_path: Path,
    *,
    display_rel: str,
    root_label: str,
    require_production: bool = False,
) -> tuple[list[str], int]:
    violations = check_virtual_path(display_rel, root_label)
    inspected = 1
    lower_name = file_path.name.lower()

    if _is_client_env_path(display_rel):
        raw = file_path.read_text(encoding="utf-8", errors="replace")
        violations.extend(
            check_client_env_content(
                raw,
                f"{root_label}:{display_rel}",
                require_production=require_production,
            )
        )
    elif _is_js_path(display_rel):
        size = file_path.stat().st_size
        if size <= MAX_JS_INSPECT_BYTES:
            data = file_path.read_bytes()
            if _has_source_map_reference(data):
                violations.append(
                    f"{root_label}: JS sourceMappingURL reference found in '{display_rel}'"
                )

    if lower_name.endswith(ZIP_LIKE_SUFFIXES):
        sub_violations, sub_count = inspect_zip_archive(
            file_path, require_production=require_production
        )
        violations.extend(sub_violations)
        inspected += sub_count
    elif lower_name.endswith(TAR_LIKE_SUFFIXES):
        sub_violations, sub_count = inspect_tar_archive(
            file_path, require_production=require_production
        )
        violations.extend(sub_violations)
        inspected += sub_count

    return violations, inspected


def inspect_target(
    target: Path,
    *,
    require_production: bool = False,
) -> tuple[list[str], int]:
    if not target.exists():
        return [f"{target}: path does not exist"], 0

    if target.is_file():
        return inspect_file(
            target,
            display_rel=target.name,
            root_label=target.name,
            require_production=require_production,
        )

    violations: list[str] = []
    inspected = 0
    root_label = target.name or str(target)
    for item in sorted(target.rglob("*")):
        rel = item.relative_to(target).as_posix()
        if item.is_dir():
            inspected += 1
            violations.extend(check_virtual_path(rel, root_label))
            continue
        if item.is_file():
            file_violations, file_count = inspect_file(
                item,
                display_rel=rel,
                root_label=root_label,
                require_production=require_production,
            )
            violations.extend(file_violations)
            inspected += file_count
    return violations, inspected


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Audit AlphaJournal release artifacts for debug info, source maps, and secret leaks."
    )
    parser.add_argument(
        "paths",
        nargs="+",
        type=Path,
        help="Directories or release archive files to audit.",
    )
    parser.add_argument(
        "--require-production",
        action="store_true",
        help="Treat any bundled client.env as production (reject test billing keys and preview flags).",
    )
    parser.add_argument(
        "--scrub-web",
        action="store_true",
        help="Before auditing, scrub source maps, .symbols, .last_build_id, and JS sourceMappingURL comments from target directories.",
    )
    args = parser.parse_args(argv)

    if args.scrub_web:
        for target in args.paths:
            if target.is_dir():
                removed, cleaned = scrub_web_directory(target)
                print(
                    f"Scrubbed {target}: removed {removed} debug/map file(s), "
                    f"stripped sourceMappingURL from {cleaned} JS file(s)."
                )

    all_violations: list[str] = []
    total_inspected = 0
    for target in args.paths:
        violations, count = inspect_target(
            target, require_production=args.require_production
        )
        all_violations.extend(violations)
        total_inspected += count

    if all_violations:
        print(
            f"ERROR: Release hygiene check failed with {len(all_violations)} violation(s):",
            file=sys.stderr,
        )
        for violation in all_violations:
            print(f"  - {violation}", file=sys.stderr)
        return 1

    print(
        f"Release hygiene check passed across {len(args.paths)} target(s) "
        f"({total_inspected} file/archive entries inspected)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
