#!/usr/bin/env python3
"""Canonical version parser, bumper, and cross-platform version formatter for AlphaJournal."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PUBSPEC = ROOT / "pubspec.yaml"
DEFAULT_REPO = "NK2552003/TradeX"

_GITHUB_REMOTE_RE = re.compile(
    r"(?:github\.com[:/])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$"
)


def resolve_repo(override: str | None = None, *, cwd: Path = ROOT) -> str:
    """Resolve `owner/repo` dynamically from override, GITHUB_REPOSITORY, or git origin."""
    if override and override.strip():
        return override.strip()
    env_repo = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if env_repo:
        return env_repo
    try:
        proc = subprocess.run(
            ["git", "remote", "get-url", "origin"],
            cwd=cwd,
            check=True,
            capture_output=True,
            text=True,
        )
        remote = proc.stdout.strip()
        match = _GITHUB_REMOTE_RE.search(remote)
        if match:
            return match.group(1)
    except (subprocess.CalledProcessError, FileNotFoundError):
        pass
    return DEFAULT_REPO

VERSION_LINE_RE = re.compile(r"^(version:\s*)([^\s#]+)(.*)$", re.MULTILINE)
SEMVER_RE = re.compile(
    r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?$"
)


@dataclass(frozen=True)
class AppVersion:
    major: int
    minor: int
    patch: int
    prerelease: tuple[str, ...]
    build_number: int

    @classmethod
    def parse(cls, raw: str, *, default_build: int = 1) -> "AppVersion":
        cleaned = raw.strip()
        if cleaned.startswith(("v", "V")):
            cleaned = cleaned[1:]
        version_part, sep, build_part = cleaned.partition("+")
        match = SEMVER_RE.fullmatch(version_part)
        if match is None:
            raise ValueError(f"Unsupported semantic version: {raw!r}")
        major, minor, patch = int(match.group(1)), int(match.group(2)), int(match.group(3))
        prerelease_raw = match.group(4)
        prerelease: tuple[str, ...] = ()
        if prerelease_raw is not None:
            parts = prerelease_raw.split(".")
            for part in parts:
                if not part or not re.fullmatch(r"[0-9A-Za-z-]+", part):
                    raise ValueError(f"Invalid prerelease identifier in {raw!r}")
                if part.isdigit() and len(part) > 1 and part.startswith("0"):
                    raise ValueError(f"Leading zero in numeric prerelease identifier: {raw!r}")
            prerelease = tuple(parts)
        if sep:
            if not build_part.isdigit():
                raise ValueError(f"Build number must be a non-negative integer: {build_part!r}")
            build_number = int(build_part)
        else:
            build_number = default_build
        if build_number < 0:
            raise ValueError("Build number must be non-negative")
        return cls(
            major=major,
            minor=minor,
            patch=patch,
            prerelease=prerelease,
            build_number=build_number,
        )

    @property
    def core(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"

    @property
    def semver(self) -> str:
        if not self.prerelease:
            return self.core
        return f"{self.core}-{'.'.join(self.prerelease)}"

    @property
    def pubspec_version(self) -> str:
        return f"{self.semver}+{self.build_number}"

    @property
    def tag(self) -> str:
        return f"v{self.semver}"

    @property
    def is_prerelease(self) -> bool:
        return bool(self.prerelease)

    @property
    def channel(self) -> str:
        if not self.prerelease:
            return "stable"
        first = self.prerelease[0].lower()
        if first.startswith("alpha"):
            return "alpha"
        if first.startswith("beta"):
            return "beta"
        if first.startswith("rc"):
            return "rc"
        return "preview"

    @property
    def windows_numeric_version(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}.{self.build_number}"

    @property
    def deb_version(self) -> str:
        if not self.prerelease:
            return f"{self.core}-{self.build_number}"
        pre = ".".join(self.prerelease).replace("-", ".")
        return f"{self.core}~{pre}-{self.build_number}"

    @property
    def rpm_version(self) -> str:
        return self.core

    @property
    def rpm_release(self) -> str:
        if not self.prerelease:
            return str(self.build_number)
        pre = ".".join(self.prerelease).replace("-", ".")
        return f"0.{self.build_number}.{pre}"

    @property
    def sort_key(self) -> tuple:
        pre_key = tuple(
            (0, int(p)) if p.isdigit() else (1, p) for p in self.prerelease
        )
        return (
            self.major,
            self.minor,
            self.patch,
            1 if not self.prerelease else 0,
            pre_key,
            self.build_number,
        )

    def bump(
        self,
        mode: str,
        *,
        preid: str = "beta",
        build_number: int | None = None,
    ) -> "AppVersion":
        next_build = build_number if build_number is not None else self.build_number + 1
        if next_build < 0:
            raise ValueError("Build number must be non-negative")
        if mode == "build":
            return AppVersion(
                self.major, self.minor, self.patch, self.prerelease, next_build
            )
        if mode == "major":
            return AppVersion(self.major + 1, 0, 0, (), next_build)
        if mode == "minor":
            return AppVersion(self.major, self.minor + 1, 0, (), next_build)
        if mode == "patch":
            if self.prerelease:
                return AppVersion(self.major, self.minor, self.patch, (), next_build)
            return AppVersion(self.major, self.minor, self.patch + 1, (), next_build)
        if mode == "promote-stable":
            return AppVersion(self.major, self.minor, self.patch, (), next_build)
        if mode == "prerelease":
            clean_preid = preid.strip()
            if not re.fullmatch(r"[0-9A-Za-z-]+", clean_preid):
                raise ValueError(f"Invalid prerelease identifier: {preid!r}")
            if not self.prerelease:
                return AppVersion(
                    self.major, self.minor, self.patch + 1, (clean_preid, "1"), next_build
                )
            if self.prerelease[0] == clean_preid:
                if len(self.prerelease) == 1:
                    return AppVersion(
                        self.major, self.minor, self.patch, (clean_preid, "1"), next_build
                    )
                if self.prerelease[-1].isdigit():
                    incremented = str(int(self.prerelease[-1]) + 1)
                    return AppVersion(
                        self.major,
                        self.minor,
                        self.patch,
                        (*self.prerelease[:-1], incremented),
                        next_build,
                    )
                return AppVersion(
                    self.major,
                    self.minor,
                    self.patch,
                    (*self.prerelease, "1"),
                    next_build,
                )
            return AppVersion(
                self.major, self.minor, self.patch, (clean_preid, "1"), next_build
            )
        raise ValueError(f"Unsupported bump mode: {mode!r}")

    def to_dict(self, repo: str = DEFAULT_REPO) -> dict:
        return {
            "version": self.semver,
            "core_version": self.core,
            "build_number": self.build_number,
            "pubspec_version": self.pubspec_version,
            "tag": self.tag,
            "channel": self.channel,
            "is_prerelease": self.is_prerelease,
            "windows_numeric_version": self.windows_numeric_version,
            "deb_version": self.deb_version,
            "rpm_version": self.rpm_version,
            "rpm_release": self.rpm_release,
            "release_url": f"https://github.com/{repo}/releases/tag/{self.tag}",
            "release_title": (
                f"AlphaJournal {self.tag} ({self.channel.capitalize()})"
                if self.is_prerelease
                else f"AlphaJournal {self.tag}"
            ),
        }


def read_pubspec_app_version(pubspec_path: Path = PUBSPEC) -> AppVersion:
    content = pubspec_path.read_text(encoding="utf-8")
    match = VERSION_LINE_RE.search(content)
    if match is None:
        raise ValueError(f"{pubspec_path} is missing a version field")
    return AppVersion.parse(match.group(2), default_build=0)


def write_pubspec_app_version(
    version: AppVersion, pubspec_path: Path = PUBSPEC
) -> AppVersion:
    content = pubspec_path.read_text(encoding="utf-8")
    if VERSION_LINE_RE.search(content) is None:
        raise ValueError(f"{pubspec_path} is missing a version field")
    updated = VERSION_LINE_RE.sub(
        rf"\g<1>{version.pubspec_version}\g<3>",
        content,
        count=1,
    )
    pubspec_path.write_text(updated, encoding="utf-8")
    return version


def format_github_outputs(data: dict) -> str:
    lines = []
    for key, value in data.items():
        if isinstance(value, bool):
            serialized = "true" if value else "false"
        else:
            serialized = str(value)
        lines.append(f"{key}={serialized}")
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Manage AlphaJournal canonical version in pubspec.yaml",
    )
    parser.add_argument(
        "--pubspec",
        type=Path,
        default=PUBSPEC,
        help="Path to pubspec.yaml",
    )
    parser.add_argument(
        "--repo",
        default=DEFAULT_REPO,
        help="GitHub repository slug (owner/name)",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    show_p = sub.add_parser("show", help="Print current version metadata")
    show_p.add_argument(
        "--format",
        choices=("json", "github-output", "semver", "tag", "pubspec"),
        default="json",
    )

    set_p = sub.add_parser("set", help="Set an explicit semantic version")
    set_p.add_argument("version", help="SemVer (e.g. 1.0.0-beta or 1.0.0-beta+1)")
    set_p.add_argument("--build-number", type=int, default=None)
    set_p.add_argument("--dry-run", action="store_true")

    bump_p = sub.add_parser("bump", help="Bump version according to SemVer")
    bump_p.add_argument(
        "mode",
        choices=("build", "prerelease", "patch", "minor", "major", "promote-stable"),
    )
    bump_p.add_argument("--preid", default="beta")
    bump_p.add_argument("--build-number", type=int, default=None)
    bump_p.add_argument("--dry-run", action="store_true")

    verify_p = sub.add_parser(
        "verify-tag", help="Verify a git tag matches pubspec.yaml"
    )
    verify_p.add_argument("tag", help="Git tag (e.g. v1.0.0-beta)")

    args = parser.parse_args(argv)
    current = read_pubspec_app_version(args.pubspec)

    if args.command == "show":
        data = current.to_dict(repo=args.repo)
        if args.format == "json":
            print(json.dumps(data, indent=2))
        elif args.format == "github-output":
            sys.stdout.write(format_github_outputs(data))
        elif args.format == "semver":
            print(current.semver)
        elif args.format == "tag":
            print(current.tag)
        elif args.format == "pubspec":
            print(current.pubspec_version)
        return 0

    if args.command == "set":
        target = AppVersion.parse(
            args.version,
            default_build=(
                args.build_number
                if args.build_number is not None
                else max(current.build_number, 1)
            ),
        )
        if args.build_number is not None:
            target = AppVersion(
                target.major,
                target.minor,
                target.patch,
                target.prerelease,
                args.build_number,
            )
        if not args.dry_run:
            write_pubspec_app_version(target, args.pubspec)
        print(json.dumps(target.to_dict(repo=args.repo), indent=2))
        return 0

    if args.command == "bump":
        target = current.bump(
            args.mode, preid=args.preid, build_number=args.build_number
        )
        if not args.dry_run:
            write_pubspec_app_version(target, args.pubspec)
        print(json.dumps(target.to_dict(repo=args.repo), indent=2))
        return 0

    if args.command == "verify-tag":
        tag_version = AppVersion.parse(args.tag, default_build=current.build_number)
        if tag_version.semver != current.semver:
            print(
                f"Tag {args.tag!r} ({tag_version.semver}) does not match pubspec.yaml ({current.semver})",
                file=sys.stderr,
            )
            return 1
        print(f"Verified tag {args.tag} matches pubspec.yaml ({current.pubspec_version})")
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
