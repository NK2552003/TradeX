#!/usr/bin/env python3
"""Generate the public, database-free AlphaJournal update manifest."""

from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "pubspec.yaml"
MANIFEST = ROOT / "web" / "app-update.json"
DEFAULT_CHANGELOG = ROOT / "CHANGELOG.md"
DEFAULT_REPO = "NK2552003/TradeX"
ANDROID_PLAY_STORE_URL = (
    "https://play.google.com/store/apps/details?id=com.nk2552003.alphajournal"
)
PLATFORMS = ("web", "android", "ios", "macos", "windows", "linux")

VERSION_PATTERN = re.compile(r"^version:\s*([^\s#]+)", re.MULTILINE)
SEMANTIC_VERSION_PATTERN = re.compile(
    r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$"
)

RELEASE_DIR = Path(__file__).resolve().parent / "release"
if str(RELEASE_DIR) not in sys.path:
    sys.path.insert(0, str(RELEASE_DIR))


def semantic_version_key(version: str) -> tuple:
    match = SEMANTIC_VERSION_PATTERN.fullmatch(version)
    if match is None:
        raise ValueError(f"Unsupported semantic version: {version}")
    prerelease = match.group(4)
    core_parts = match.group(1), match.group(2), match.group(3)
    if any(len(part) > 1 and part.startswith("0") for part in core_parts):
        raise ValueError(f"Unsupported semantic version: {version}")
    prerelease_parts = (prerelease or "").split(".")
    if prerelease is not None and any(
        not part or (part.isdigit() and len(part) > 1 and part.startswith("0"))
        for part in prerelease_parts
    ):
        raise ValueError(f"Unsupported semantic version: {version}")
    prerelease_key = tuple(
        (0, int(part)) if part.isdigit() else (1, part)
        for part in prerelease_parts
        if part
    )
    return (
        int(core_parts[0]),
        int(core_parts[1]),
        int(core_parts[2]),
        1 if prerelease is None else 0,
        prerelease_key,
    )


def version_channel(version: str) -> tuple[str, bool]:
    match = SEMANTIC_VERSION_PATTERN.fullmatch(version)
    if match is None:
        raise ValueError(f"Unsupported semantic version: {version}")
    prerelease = match.group(4)
    if not prerelease:
        return "stable", False
    first = prerelease.split(".")[0].lower()
    if first.startswith("alpha"):
        return "alpha", True
    if first.startswith("beta"):
        return "beta", True
    if first.startswith("rc"):
        return "rc", True
    return "preview", True


def read_pubspec_version(source: str) -> tuple[str, int]:
    match = VERSION_PATTERN.search(source)
    if match is None:
        raise ValueError("pubspec.yaml is missing a version field")
    raw = match.group(1)
    version, separator, build = raw.partition("+")
    semantic_version_key(version)
    if separator and not build.isdigit():
        raise ValueError(f"Build number must be numeric: {build}")
    return version, int(build or "0")


def _default_platform_summary(platform: str, is_prerelease: bool) -> str:
    if platform == "web":
        return "AlphaJournal web updates are applied by securely reloading the latest deployed build."
    if platform == "macos":
        if is_prerelease:
            return "Download the latest AlphaJournal macOS beta disk image (.dmg) or portable .zip from GitHub Releases."
        return "Download the latest AlphaJournal macOS disk image (.dmg) or portable .zip."
    if platform == "windows":
        if is_prerelease:
            return "Download the latest AlphaJournal Windows beta installer (.exe), portable .zip, or .msix from GitHub Releases."
        return "Download the latest AlphaJournal Windows installer (.exe), portable .zip, or .msix."
    if platform == "linux":
        if is_prerelease:
            return "Download the latest AlphaJournal Linux beta package (.AppImage, .deb, .rpm, or .tar.gz) from GitHub Releases."
        return "Download the latest AlphaJournal Linux package (.AppImage, .deb, .rpm, or .tar.gz)."
    if platform == "android":
        return "Update AlphaJournal through Google Play for the latest features and fixes."
    if platform == "ios":
        if is_prerelease:
            return "Download the latest AlphaJournal iOS beta archive (.ipa) or release notes from GitHub Releases."
        return "Update AlphaJournal through the App Store when the iOS listing is available."
    return "Install the latest AlphaJournal release for fixes and improvements."


def _read_manifest(source_path: Path | None = None) -> dict:
    path = source_path or MANIFEST
    if not path.exists():
        return {"schema_version": 1, "platforms": {}}
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError("app-update.json must contain an object")
    if value.get("schema_version") != 1:
        raise ValueError("app-update.json has an unsupported schema_version")
    if not isinstance(value.get("platforms"), dict):
        raise ValueError("app-update.json must contain a platforms object")
    return value


def _load_artifacts_by_platform(artifacts_json: Path | None) -> dict[str, list[dict]]:
    if artifacts_json is None or not artifacts_json.exists():
        return {}
    payload = json.loads(artifacts_json.read_text(encoding="utf-8"))
    raw_items = payload.get("artifacts", []) if isinstance(payload, dict) else []
    grouped: dict[str, list[dict]] = {}
    for item in raw_items:
        if not isinstance(item, dict):
            continue
        platform = item.get("platform")
        if platform not in PLATFORMS:
            continue
        url = item.get("url", "")
        if not isinstance(url, str) or not url.startswith("https://"):
            continue
        entry = {
            "filename": str(item.get("filename", "")),
            "label": str(item.get("label", item.get("filename", ""))),
            "format": str(item.get("format", "")),
            "arch": str(item.get("arch", "universal")),
            "url": url,
            "size_bytes": int(item.get("size_bytes", 0)),
            "sha256": str(item.get("sha256", "")),
            "primary": bool(item.get("primary", False)),
            "signed": bool(item.get("signed", False)),
        }
        grouped.setdefault(platform, []).append(entry)
    return grouped


def _extract_changelog_highlights(
    changelog_path: Path | None, version: str, max_items: int = 6
) -> list[str]:
    if changelog_path is None or not changelog_path.exists():
        return []
    try:
        from generate_changelog import extract_highlights
    except ImportError:
        return []
    return extract_highlights(
        changelog_path.read_text(encoding="utf-8"),
        version,
        max_items=max_items,
    )


def generate_manifest(
    *,
    platforms: Iterable[str],
    minimum_version: str | None = None,
    minimum_build_number: int | None = None,
    reset_minimum: bool = False,
    tag: str | None = None,
    repo: str = DEFAULT_REPO,
    artifacts_json: Path | None = None,
    changelog_path: Path | None = None,
    output_path: Path | None = None,
    write: bool = True,
) -> dict:
    selected = tuple(dict.fromkeys(platforms))
    unknown = sorted(set(selected) - set(PLATFORMS))
    if unknown:
        raise ValueError(f"Unsupported platforms: {', '.join(unknown)}")

    version, build_number = read_pubspec_version(
        PUBSPEC.read_text(encoding="utf-8"),
    )
    channel, is_prerelease = version_channel(version)
    release_tag = tag or f"v{version}"
    release_url = f"https://github.com/{repo}/releases/tag/{release_tag}"
    checksums_url = (
        f"https://github.com/{repo}/releases/download/{release_tag}/SHA256SUMS.txt"
    )

    if minimum_version is not None:
        semantic_version_key(minimum_version)
    if minimum_build_number is not None and minimum_build_number < 0:
        raise ValueError("Minimum build number must be non-negative")

    target = output_path or MANIFEST
    previous_manifest = _read_manifest(target) if target.exists() else None
    manifest = _read_manifest()
    artifacts_by_platform = _load_artifacts_by_platform(artifacts_json)
    highlights = _extract_changelog_highlights(changelog_path, version)
    try:
        from version_manager import resolve_repo
        resolved_repo = resolve_repo(repo)
    except ImportError:
        resolved_repo = repo or DEFAULT_REPO
    release_url = f"https://github.com/{resolved_repo}/releases/tag/{release_tag}"
    checksums_url = (
        f"https://github.com/{resolved_repo}/releases/download/{release_tag}/SHA256SUMS.txt"
    )

    manifest["release_tag"] = release_tag
    manifest["channel"] = channel
    manifest["prerelease"] = is_prerelease
    manifest["release_notes_url"] = release_url
    manifest["web_release_notes_url"] = "https://alphajournal.in/help/release-notes"
    manifest["checksums_url"] = checksums_url
    if highlights:
        manifest["changes"] = highlights

    releases = manifest["platforms"]
    latest_key = semantic_version_key(version)

    for platform in selected:
        release = releases.get(platform)
        if not isinstance(release, dict):
            release = {"enabled": True}
            releases[platform] = release
        release["latest_version"] = version
        release["latest_build_number"] = build_number
        release["channel"] = channel
        release["prerelease"] = is_prerelease
        release["release_tag"] = release_tag
        release["release_url"] = release_url

        if reset_minimum and minimum_version is None:
            release["minimum_supported_version"] = version
            release["minimum_build_number"] = (
                minimum_build_number
                if minimum_build_number is not None
                else build_number
            )
        else:
            release.setdefault("minimum_supported_version", version)
            release.setdefault("minimum_build_number", build_number)

        if minimum_version is not None:
            release["minimum_supported_version"] = minimum_version
        if minimum_build_number is not None:
            release["minimum_build_number"] = minimum_build_number

        release_minimum_version = release["minimum_supported_version"]
        release_minimum_build = release["minimum_build_number"]
        if not isinstance(release_minimum_version, str):
            raise ValueError(
                f"{platform} minimum_supported_version must be a string"
            )
        if not isinstance(release_minimum_build, int) or release_minimum_build < 0:
            raise ValueError(
                f"{platform} minimum_build_number must be non-negative"
            )
        minimum_key = semantic_version_key(release_minimum_version)
        if minimum_key > latest_key or (
            minimum_key == latest_key and release_minimum_build > build_number
        ):
            raise ValueError(
                f"{platform} minimum supported release exceeds latest release"
            )

        platform_downloads = artifacts_by_platform.get(platform)
        if platform_downloads:
            release["downloads"] = platform_downloads
            primary = next(
                (item for item in platform_downloads if item.get("primary")),
                platform_downloads[0],
            )
            if platform == "android":
                release["update_url"] = ANDROID_PLAY_STORE_URL
            elif platform != "web":
                release["update_url"] = primary["url"]
        elif platform == "android":
            if artifacts_json is not None:
                release.pop("downloads", None)
            release["update_url"] = ANDROID_PLAY_STORE_URL
        elif platform == "web":
            if artifacts_json is not None:
                release.pop("downloads", None)
            release.setdefault("update_url", "https://app.alphajournal.in")
        else:
            if artifacts_json is not None:
                release.pop("downloads", None)
            if tag is not None or not release.get("update_url"):
                release["update_url"] = release_url

        if tag is not None or not release.get("summary"):
            release["summary"] = _default_platform_summary(platform, is_prerelease)

        # Keep platform payloads compact; top-level `changes` is inherited by all platforms.
        release.pop("changes", None)

    semantic_new = {k: v for k, v in manifest.items() if k != "generated_at"}
    semantic_prev = (
        {k: v for k, v in previous_manifest.items() if k != "generated_at"}
        if isinstance(previous_manifest, dict)
        else None
    )
    if (
        semantic_prev == semantic_new
        and isinstance(previous_manifest.get("generated_at"), str)
        and previous_manifest["generated_at"]
    ):
        manifest["generated_at"] = previous_manifest["generated_at"]
    else:
        manifest["generated_at"] = (
            datetime.now(timezone.utc).replace(microsecond=0).isoformat()
        )
    if write:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(
            json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )
    return manifest


def manifest_matches_pubspec(
    platforms: Iterable[str], *, manifest_path: Path | None = None
) -> bool:
    version, build_number = read_pubspec_version(
        PUBSPEC.read_text(encoding="utf-8"),
    )
    manifest = _read_manifest(manifest_path)
    for platform in platforms:
        release = manifest["platforms"].get(platform)
        if not isinstance(release, dict):
            return False
        if release.get("latest_version") != version:
            return False
        if release.get("latest_build_number") != build_number:
            return False
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Synchronize app-update.json with pubspec.yaml and release artifacts",
    )
    parser.add_argument(
        "--platform",
        action="append",
        choices=PLATFORMS,
        dest="platforms",
        help="Platform to publish. Repeat for multiple platforms.",
    )
    parser.add_argument(
        "--all-platforms",
        action="store_true",
        help="Publish the pubspec version for every platform.",
    )
    parser.add_argument("--minimum-version")
    parser.add_argument("--minimum-build-number", type=int)
    parser.add_argument(
        "--reset-minimum",
        action="store_true",
        help="Reset minimum_supported_version to the pubspec version.",
    )
    parser.add_argument("--tag", help="Release tag (e.g. v1.0.0-beta)")
    parser.add_argument("--repo", default=DEFAULT_REPO)
    parser.add_argument(
        "--artifacts-json",
        type=Path,
        default=None,
        help="Path to release-artifacts.json generated by generate_checksums.py",
    )
    parser.add_argument(
        "--changelog",
        type=Path,
        default=None,
        help="Path to CHANGELOG.md for extracting release highlights",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Optional destination path (defaults to web/app-update.json)",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Verify selected platform versions without writing.",
    )
    args = parser.parse_args(argv)
    selected = PLATFORMS if args.all_platforms else tuple(args.platforms or ("web",))
    if args.check:
        if manifest_matches_pubspec(selected, manifest_path=args.output):
            print("app-update.json matches pubspec.yaml")
            return 0
        print("app-update.json is stale for: " + ", ".join(selected))
        return 1

    generate_manifest(
        platforms=selected,
        minimum_version=args.minimum_version,
        minimum_build_number=args.minimum_build_number,
        reset_minimum=args.reset_minimum,
        tag=args.tag,
        repo=args.repo,
        artifacts_json=args.artifacts_json,
        changelog_path=args.changelog,
        output_path=args.output,
    )
    print(
        "Published AlphaJournal version metadata for: " + ", ".join(selected),
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
