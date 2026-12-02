#!/usr/bin/env python3
"""Generate SHA256SUMS.txt and release-artifacts.json for AlphaJournal release bundles."""

from __future__ import annotations

import argparse
import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path

from version_manager import AppVersion, read_pubspec_app_version, resolve_repo

IGNORED_NAMES = {
    "SHA256SUMS.txt",
    "release-artifacts.json",
    "app-update.json",
    "RELEASE_NOTES.md",
    ".DS_Store",
}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def human_size(size_bytes: int) -> str:
    if size_bytes < 1024:
        return f"{size_bytes} B"
    units = ("KB", "MB", "GB")
    value = float(size_bytes)
    for unit in units:
        value /= 1024.0
        if value < 1024.0 or unit == units[-1]:
            return f"{value:.2f} {unit}"
    return f"{size_bytes} B"


def classify_artifact(filename: str) -> dict:
    lower = filename.lower()
    signed = "unsigned" not in lower

    # macOS
    if "-macos-" in lower:
        arch = "arm64" if "arm64" in lower else ("x64" if "x64" in lower else "universal")
        if lower.endswith(".dmg"):
            return {
                "platform": "macos",
                "arch": arch,
                "format": "dmg",
                "label": f"macOS Disk Image ({arch}, .dmg)",
                "primary": True,
                "signed": False if "unsigned" in lower else signed,
            }
        if lower.endswith(".zip"):
            return {
                "platform": "macos",
                "arch": arch,
                "format": "zip",
                "label": f"macOS Portable App ({arch}, .zip)",
                "primary": False,
                "signed": False if "unsigned" in lower else signed,
            }

    # Windows
    if "-windows-" in lower:
        arch = "arm64" if "arm64" in lower else "x64"
        if lower.endswith("-setup.exe") or lower.endswith(".exe"):
            return {
                "platform": "windows",
                "arch": arch,
                "format": "exe",
                "label": f"Windows Installer ({arch}, .exe)",
                "primary": True,
                "signed": signed,
            }
        if lower.endswith(".msix"):
            return {
                "platform": "windows",
                "arch": arch,
                "format": "msix",
                "label": f"Windows App Package ({arch}, .msix)",
                "primary": False,
                "signed": signed,
            }
        if lower.endswith(".zip"):
            return {
                "platform": "windows",
                "arch": arch,
                "format": "zip",
                "label": f"Windows Portable Archive ({arch}, .zip)",
                "primary": False,
                "signed": signed,
            }

    # Linux
    if "-linux-" in lower:
        arch = "arm64" if "arm64" in lower else "x64"
        if lower.endswith(".appimage"):
            return {
                "platform": "linux",
                "arch": arch,
                "format": "appimage",
                "label": f"Linux Universal AppImage ({arch}, .AppImage)",
                "primary": True,
                "signed": signed,
            }
        if lower.endswith(".deb"):
            return {
                "platform": "linux",
                "arch": arch,
                "format": "deb",
                "label": f"Debian / Ubuntu Package ({arch}, .deb)",
                "primary": False,
                "signed": signed,
            }
        if lower.endswith(".rpm"):
            return {
                "platform": "linux",
                "arch": arch,
                "format": "rpm",
                "label": f"Fedora / RHEL / openSUSE Package ({arch}, .rpm)",
                "primary": False,
                "signed": signed,
            }
        if lower.endswith(".tar.gz"):
            return {
                "platform": "linux",
                "arch": arch,
                "format": "tar.gz",
                "label": f"Linux Portable Tarball ({arch}, .tar.gz)",
                "primary": False,
                "signed": signed,
            }

    # Android
    if "-android" in lower:
        if lower.endswith(".aab"):
            return {
                "platform": "android",
                "arch": "universal",
                "format": "aab",
                "label": "Android Play App Bundle (.aab)",
                "primary": False,
                "signed": signed,
            }
        if "universal" in lower and lower.endswith(".apk"):
            return {
                "platform": "android",
                "arch": "universal",
                "format": "apk",
                "label": "Android Universal APK (.apk)",
                "primary": True,
                "signed": signed,
            }
        for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
            if abi in lower and lower.endswith(".apk"):
                return {
                    "platform": "android",
                    "arch": abi,
                    "format": "apk",
                    "label": f"Android APK ({abi})",
                    "primary": False,
                    "signed": signed,
                }
        if lower.endswith(".apk"):
            return {
                "platform": "android",
                "arch": "universal",
                "format": "apk",
                "label": "Android APK (.apk)",
                "primary": True,
                "signed": signed,
            }

    # iOS
    if "-ios" in lower and lower.endswith(".ipa"):
        return {
            "platform": "ios",
            "arch": "arm64",
            "format": "ipa",
            "label": (
                "iOS Unsigned Archive (.ipa)"
                if "unsigned" in lower
                else "iOS App Archive (.ipa)"
            ),
            "primary": True,
            "signed": "unsigned" not in lower,
        }

    # Web
    if "-web" in lower:
        if lower.endswith(".tar.gz"):
            return {
                "platform": "web",
                "arch": "universal",
                "format": "tar.gz",
                "label": "Web Static Bundle (.tar.gz)",
                "primary": True,
                "signed": True,
            }
        if lower.endswith(".zip"):
            return {
                "platform": "web",
                "arch": "universal",
                "format": "zip",
                "label": "Web Static Bundle (.zip)",
                "primary": False,
                "signed": True,
            }

    return {
        "platform": "other",
        "arch": "universal",
        "format": Path(filename).suffix.lstrip(".") or "bin",
        "label": filename,
        "primary": False,
        "signed": signed,
    }


def collect_artifacts(
    dist_dir: Path,
    *,
    version: AppVersion,
    repo: str | None = None,
    unsigned_platforms: set[str] | None = None,
) -> dict:
    resolved_repo = resolve_repo(repo)
    unsigned_platforms = unsigned_platforms or set()
    files = sorted(
        path
        for path in dist_dir.iterdir()
        if path.is_file()
        and not path.name.startswith(".")
        and path.name not in IGNORED_NAMES
    )
    entries = []
    for path in files:
        meta = classify_artifact(path.name)
        size = path.stat().st_size
        checksum = sha256_file(path)
        is_signed = meta["signed"] and meta["platform"] not in unsigned_platforms
        entries.append(
            {
                "filename": path.name,
                "platform": meta["platform"],
                "arch": meta["arch"],
                "format": meta["format"],
                "label": meta["label"],
                "primary": meta["primary"],
                "signed": is_signed,
                "size_bytes": size,
                "size_human": human_size(size),
                "sha256": checksum,
                "url": f"https://github.com/{resolved_repo}/releases/download/{version.tag}/{path.name}",
            }
        )

    return {
        "schema_version": 1,
        "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "repository": resolved_repo,
        "tag": version.tag,
        "version": version.semver,
        "build_number": version.build_number,
        "channel": version.channel,
        "prerelease": version.is_prerelease,
        "release_url": f"https://github.com/{resolved_repo}/releases/tag/{version.tag}",
        "artifacts": entries,
    }


def write_checksum_outputs(dist_dir: Path, metadata: dict) -> tuple[Path, Path]:
    sums_path = dist_dir / "SHA256SUMS.txt"
    json_path = dist_dir / "release-artifacts.json"
    lines = [
        f"{item['sha256']}  {item['filename']}"
        for item in metadata["artifacts"]
    ]
    sums_path.write_text(("\n".join(lines) + "\n") if lines else "", encoding="utf-8")
    json_path.write_text(
        json.dumps(metadata, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    return sums_path, json_path


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Compute SHA-256 checksums and release-artifacts.json for dist/"
    )
    parser.add_argument("--dist-dir", type=Path, required=True)
    parser.add_argument("--tag", default=None, help="Release tag (defaults to pubspec tag)")
    parser.add_argument("--build-number", type=int, default=None)
    parser.add_argument("--repo", default=None)
    parser.add_argument(
        "--unsigned-platform",
        action="append",
        default=[],
        help="Mark a platform as unsigned in metadata (repeatable)",
    )
    args = parser.parse_args(argv)

    pubspec_version = read_pubspec_app_version()
    if args.tag:
        version = AppVersion.parse(
            args.tag,
            default_build=(
                args.build_number
                if args.build_number is not None
                else pubspec_version.build_number
            ),
        )
    else:
        version = pubspec_version

    metadata = collect_artifacts(
        args.dist_dir,
        version=version,
        repo=args.repo,
        unsigned_platforms=set(args.unsigned_platform),
    )
    sums_path, json_path = write_checksum_outputs(args.dist_dir, metadata)
    print(
        f"Generated {sums_path.name} and {json_path.name} for {len(metadata['artifacts'])} artifact(s)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
