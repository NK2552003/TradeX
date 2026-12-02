#!/usr/bin/env python3
"""Changelog promotion, commit categorization, highlight extraction, and GitHub Release notes generator."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
from datetime import datetime, timezone
from pathlib import Path

from version_manager import DEFAULT_REPO, AppVersion, read_pubspec_app_version

ROOT = Path(__file__).resolve().parents[2]
CHANGELOG_PATH = ROOT / "CHANGELOG.md"

UNRELEASED_HEADER_RE = re.compile(r"^## \[Unreleased\]\s*$", re.MULTILINE)
RELEASE_HEADER_RE = re.compile(r"^## \[([^\]]+)\](?:\s*-\s*([^\n]+))?\s*$", re.MULTILINE)
REF_LINK_RE = re.compile(r"^\[([^\]]+)\]:\s*(\S+)\s*$", re.MULTILINE)

CONVENTIONAL_RE = re.compile(
    r"^(feat|fix|perf|security|refactor|style|docs|test|ci|build|chore)(?:\(([^)]+)\))?(!)?:\s*(.+)$",
    re.IGNORECASE,
)

SECRET_REDACTION_PATTERNS = (
    re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}(?:\.[A-Za-z0-9_-]+)?"),
    re.compile(r"\b(?:sk-|rzp_live_|sbp_|ghp_|gho_|github_pat_)[A-Za-z0-9_-]{8,}"),
    re.compile(r"(?i)\b(?:password|passwd|secret|token|api[_-]?key)\s*[:=]\s*\S{4,}"),
)

CATEGORY_LABELS = {
    "feat": "New Features",
    "fix": "Bug Fixes",
    "perf": "Performance",
    "security": "Security & Hardening",
    "style": "UI & Styling",
    "refactor": "Refactoring",
    "ci": "CI/CD & Packaging",
    "build": "Build & Tooling",
    "docs": "Documentation",
    "test": "Tests",
    "chore": "Maintenance",
}

PLATFORM_TITLES = {
    "macos": "macOS (Apple Silicon / Desktop)",
    "windows": "Windows (x64)",
    "linux": "Linux (x64)",
    "android": "Android (APK & Play App Bundle)",
    "ios": "iOS (Unsigned Archive)",
    "web": "Web (Static Bundle)",
    "other": "Other Attachments",
}


def sanitize_public_text(text: str) -> str:
    cleaned = text
    for pattern in SECRET_REDACTION_PATTERNS:
        cleaned = pattern.sub("[REDACTED]", cleaned)
    return cleaned


def extract_changelog_section(changelog_text: str, version: str) -> str:
    """Return the markdown body for `## [<version>]`."""
    matches = list(RELEASE_HEADER_RE.finditer(changelog_text))
    target_key = version.lstrip("vV")
    for match in matches:
        heading = match.group(1).strip()
        if heading.lower() == target_key.lower():
            start = match.end()
            next_h2 = re.search(r"^## ", changelog_text[start:], re.MULTILINE)
            end = start + next_h2.start() if next_h2 is not None else len(changelog_text)
            body = changelog_text[start:end].strip()
            # Strip trailing markdown reference links if present
            body = re.sub(r"(?:\n^\[[^\]]+\]:\s*\S+\s*$)+", "", body, flags=re.MULTILINE).strip()
            return body
    return ""


def extract_highlights(changelog_text: str, version: str, *, max_items: int = 6) -> list[str]:
    section = extract_changelog_section(changelog_text, version)
    if not section:
        section = extract_changelog_section(changelog_text, "Unreleased")
    highlights: list[str] = []
    skip_section = False
    for raw_line in section.splitlines():
        line = raw_line.strip()
        if line.startswith("### "):
            heading = line[4:].strip().lower()
            skip_section = heading in {"release and version operations"}
            continue
        if skip_section:
            continue
        if line.startswith("- "):
            bullet = line[2:].strip()
            bullet = re.sub(r"\*\*([^*]+)\*\*", r"\1", bullet)
            bullet = re.sub(r"`([^`]+)`", r"\1", bullet)
            bullet = sanitize_public_text(bullet)
            if len(bullet) > 180:
                clipped = bullet[:177].rsplit(" ", 1)[0].rstrip(" ,;:-")
                bullet = (clipped or bullet[:177].rstrip()) + "..."
            if bullet and bullet not in highlights:
                highlights.append(bullet)
            if len(highlights) >= max_items:
                break
    return highlights


def promote_changelog(
    changelog_text: str,
    *,
    version: AppVersion,
    release_date: str | None = None,
    repo: str = DEFAULT_REPO,
) -> str:
    """Promote [Unreleased] into a dated release entry, keeping [Unreleased] ready."""
    date_str = release_date or datetime.now(timezone.utc).strftime("%Y-%m-%d")
    if re.search(rf"^## \[{re.escape(version.semver)}\]", changelog_text, re.MULTILINE):
        return changelog_text

    unreleased_match = UNRELEASED_HEADER_RE.search(changelog_text)
    if unreleased_match is None:
        raise ValueError("CHANGELOG.md is missing a `## [Unreleased]` heading")

    # Find next H2 heading (either a prior release or `## Release entry template`)
    next_h2 = re.search(r"^## ", changelog_text[unreleased_match.end() :], re.MULTILINE)
    if next_h2 is not None:
        body_end = unreleased_match.end() + next_h2.start()
    else:
        body_end = len(changelog_text)

    unreleased_body = changelog_text[unreleased_match.end() : body_end].strip()
    if not unreleased_body:
        unreleased_body = "### Changed\n\n- Maintenance and release packaging updates."

    # Keep "Release and version operations" as a top-level reference section below releases if present
    ops_split = re.split(
        r"(?m)^### Release and version operations\s*$", unreleased_body, maxsplit=1
    )
    release_body = ops_split[0].strip()
    ops_tail = (
        "\n\n## Release and version operations\n\n" + ops_split[1].strip()
        if len(ops_split) > 1
        else ""
    )

    prefix = changelog_text[: unreleased_match.start()].rstrip()
    suffix = changelog_text[body_end:].lstrip()

    # Strip old reference links at the very end so we regenerate them cleanly
    existing_links = dict(REF_LINK_RE.findall(suffix))
    suffix_clean = re.sub(
        r"\n*(?:^\[[^\]]+\]:\s*\S+\s*\n?)+$", "", suffix, flags=re.MULTILINE
    ).rstrip()

    # Find previous release tag for compare link
    prior_releases = [
        m.group(1)
        for m in RELEASE_HEADER_RE.finditer(suffix_clean)
        if m.group(1).lower() != "unreleased"
    ]
    prev_tag = f"v{prior_releases[0]}" if prior_releases else None

    existing_links["Unreleased"] = (
        f"https://github.com/{repo}/compare/{version.tag}...HEAD"
    )
    if prev_tag:
        existing_links[version.semver] = (
            f"https://github.com/{repo}/compare/{prev_tag}...{version.tag}"
        )
    else:
        existing_links[version.semver] = (
            f"https://github.com/{repo}/releases/tag/{version.tag}"
        )

    links_block = "\n".join(
        f"[{label}]: {url}" for label, url in existing_links.items()
    )

    new_doc = (
        f"{prefix}\n\n"
        f"## [Unreleased]\n\n"
        f"## [{version.semver}] - {date_str}\n\n"
        f"{release_body}\n"
        f"{ops_tail}\n\n"
        f"{suffix_clean}\n\n"
        f"{links_block}\n"
    )
    # Normalize excess blank lines
    new_doc = re.sub(r"\n{3,}", "\n\n", new_doc)
    return new_doc


def _git_output(args: list[str], cwd: Path = ROOT) -> str:
    try:
        proc = subprocess.run(
            ["git", *args],
            cwd=cwd,
            check=True,
            capture_output=True,
            text=True,
        )
        return proc.stdout.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return ""


def collect_git_changes(
    *,
    current_ref: str = "HEAD",
    previous_tag: str | None = None,
    limit: int = 80,
    cwd: Path = ROOT,
) -> tuple[str | None, dict[str, list[str]]]:
    if previous_tag is None:
        tags = _git_output(["tag", "--sort=-v:refname"], cwd=cwd).splitlines()
        current_tags = set(
            _git_output(["tag", "--points-at", current_ref], cwd=cwd).splitlines()
        )
        for tag in tags:
            if tag and tag not in current_tags:
                previous_tag = tag
                break

    rev_range = f"{previous_tag}..{current_ref}" if previous_tag else current_ref
    log = _git_output(
        ["log", rev_range, f"-n{limit}", "--no-merges", "--pretty=format:%h\t%s"],
        cwd=cwd,
    )
    grouped: dict[str, list[str]] = {}
    for line in log.splitlines():
        if "\t" not in line:
            continue
        sha, subject = line.split("\t", 1)
        subject = sanitize_public_text(subject.strip())
        if not subject or subject.startswith("chore(release):"):
            continue
        match = CONVENTIONAL_RE.match(subject)
        if match:
            ctype = match.group(1).lower()
            scope = match.group(2)
            breaking = bool(match.group(3))
            desc = match.group(4).strip()
            label = CATEGORY_LABELS.get(ctype, "Other Changes")
            prefix = f"**{scope}:** " if scope else ""
            bang = "⚠️ BREAKING: " if breaking else ""
            entry = f"- {bang}{prefix}{desc} (`{sha}`)"
        else:
            label = "Other Changes"
            entry = f"- {subject} (`{sha}`)"
        grouped.setdefault(label, []).append(entry)
    return previous_tag, grouped


def render_release_notes(
    *,
    version: AppVersion,
    changelog_text: str,
    artifacts_meta: dict | None = None,
    previous_tag: str | None = None,
    git_changes: dict[str, list[str]] | None = None,
    commit_sha: str | None = None,
    repo: str = DEFAULT_REPO,
) -> str:
    date_str = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    lines: list[str] = []

    badge = f"`{version.channel.upper()}`"
    lines.append(f"# AlphaJournal {version.tag} ({badge})")
    lines.append("")
    meta_parts = [
        f"**Version:** `{version.pubspec_version}`",
        f"**Channel:** `{version.channel}`",
        f"**Release Date:** `{date_str}`",
    ]
    if commit_sha:
        meta_parts.append(f"**Commit:** `{commit_sha[:10]}`")
    lines.append(" · ".join(meta_parts))
    lines.append("")

    if version.is_prerelease:
        lines.extend(
            [
                "> [!NOTE]",
                f"> This is a **{version.channel} pre-release** (`{version.pubspec_version}`) containing the full AlphaJournal feature set for early testing across macOS, Windows, Linux, Android, iOS, and Web. Desktop and mobile installers in this beta build are currently unsigned/ad-hoc signed; see installation notes below.",
                "",
            ]
        )

    # Downloads matrix
    artifacts = (artifacts_meta or {}).get("artifacts", [])
    if artifacts:
        lines.append("## Downloads & Platform Matrix")
        lines.append("")
        by_platform: dict[str, list[dict]] = {}
        for item in artifacts:
            by_platform.setdefault(item.get("platform", "other"), []).append(item)

        order = ("macos", "windows", "linux", "android", "ios", "web", "other")
        for plat in order:
            items = by_platform.get(plat)
            if not items:
                continue
            lines.append(f"### {PLATFORM_TITLES.get(plat, plat.title())}")
            lines.append("")
            lines.append("| Package | Format | Arch | Size | Signing |")
            lines.append("| --- | --- | --- | --- | --- |")
            for item in items:
                fname = item["filename"]
                url = item["url"]
                fmt = item.get("format", "").upper()
                arch = item.get("arch", "universal")
                size = item.get("size_human", "")
                sign_label = "Signed" if item.get("signed") else "Unsigned / Ad-hoc"
                primary_mark = " **(Recommended)**" if item.get("primary") else ""
                lines.append(
                    f"| [`{fname}`]({url}){primary_mark} | `{fmt}` | `{arch}` | {size} | {sign_label} |"
                )
            lines.append("")

        lines.extend(
            [
                "### Checksums & Update Metadata",
                "",
                f"- [`SHA256SUMS.txt`](https://github.com/{repo}/releases/download/{version.tag}/SHA256SUMS.txt) — SHA-256 checksums for every attached binary",
                f"- [`app-update.json`](https://github.com/{repo}/releases/download/{version.tag}/app-update.json) — AlphaJournal in-app **Check for updates** manifest",
                f"- [`release-artifacts.json`](https://github.com/{repo}/releases/download/{version.tag}/release-artifacts.json) — Machine-readable artifact catalog",
                "",
            ]
        )

    # Changelog section
    changelog_body = extract_changelog_section(changelog_text, version.semver)
    if not changelog_body:
        changelog_body = extract_changelog_section(changelog_text, "Unreleased")
    if changelog_body:
        lines.append("## Release Highlights & Changelog")
        lines.append("")
        lines.append(sanitize_public_text(changelog_body))
        lines.append("")

    # Git commits breakdown
    if git_changes:
        lines.append("## What's Changed (Commits)")
        lines.append("")
        preferred_order = (
            "New Features",
            "Bug Fixes",
            "Performance",
            "Security & Hardening",
            "UI & Styling",
            "CI/CD & Packaging",
            "Build & Tooling",
            "Refactoring",
            "Tests",
            "Documentation",
            "Maintenance",
            "Other Changes",
        )
        seen = set()
        for category in preferred_order:
            items = git_changes.get(category)
            if not items:
                continue
            seen.add(category)
            lines.append(f"### {category}")
            lines.append("")
            lines.extend(items[:25])
            if len(items) > 25:
                lines.append(f"- _...and {len(items) - 25} more changes_")
            lines.append("")
        for category, items in git_changes.items():
            if category in seen or not items:
                continue
            lines.append(f"### {category}")
            lines.append("")
            lines.extend(items[:25])
            lines.append("")

    if previous_tag:
        lines.append(
            f"**Full Changelog:** https://github.com/{repo}/compare/{previous_tag}...{version.tag}"
        )
        lines.append("")
    else:
        lines.append(
            f"**Commit Tree:** https://github.com/{repo}/commits/{version.tag}"
        )
        lines.append("")

    # Installation instructions
    lines.extend(
        [
            "## Installation Notes",
            "",
            "- **macOS (Unsigned Local `.dmg`):** Open the `.dmg`, drag **AlphaJournal.app** into **Applications**. On first launch, if macOS Gatekeeper warns about an unidentified developer, right-click **AlphaJournal.app → Open**, or run:",
            "  ```bash",
            "  xattr -cr /Applications/AlphaJournal.app",
            "  ```",
            "- **Windows (`.exe` / `.zip` / `.msix`):** Run `*-windows-x64-setup.exe` (click *More info → Run anyway* if SmartScreen prompts for an unsigned beta installer), or unzip `*-portable.zip` and launch `AlphaJournal.exe` directly.",
            "- **Linux (`.AppImage` / `.deb` / `.rpm` / `.tar.gz`):**",
            "  - AppImage: `chmod +x AlphaJournal-*.AppImage && ./AlphaJournal-*.AppImage`",
            "  - Debian/Ubuntu: `sudo apt install ./AlphaJournal-*-linux-x64.deb`",
            "  - Fedora/RHEL: `sudo dnf install ./AlphaJournal-*-linux-x64.rpm`",
            "  - Portable tarball: `tar -xzf AlphaJournal-*-linux-x64.tar.gz && ./AlphaJournal/AlphaJournal`",
            "- **Android (`.apk` / `.aab`):** Install `*-android-universal.apk` (or match your CPU ABI: `arm64-v8a` for modern phones). Enable *Install unknown apps* if sideloading outside Google Play.",
            "- **Web:** Deployed via `https://app.alphajournal.in` (and archived as `*-web.tar.gz` / `*-web.zip`).",
            "",
            "## Checksum Verification",
            "",
            "```bash",
            "# macOS",
            "shasum -a 256 -c SHA256SUMS.txt --ignore-missing",
            "",
            "# Linux",
            "sha256sum -c --ignore-missing SHA256SUMS.txt",
            "```",
            "",
            "```powershell",
            "# Windows (PowerShell)",
            "Get-FileHash .\\AlphaJournal-*-windows-x64-setup.exe -Algorithm SHA256",
            "```",
            "",
        ]
    )

    return "\n".join(lines).strip() + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Changelog automation and GitHub Release notes generator for AlphaJournal"
    )
    parser.add_argument("--changelog", type=Path, default=CHANGELOG_PATH)
    parser.add_argument("--repo", default=DEFAULT_REPO)
    sub = parser.add_subparsers(dest="command", required=True)

    promote_p = sub.add_parser("promote", help="Promote [Unreleased] into a dated version entry")
    promote_p.add_argument("--version", default=None, help="Version (defaults to pubspec.yaml)")
    promote_p.add_argument("--date", default=None, help="Release date YYYY-MM-DD")
    promote_p.add_argument("--dry-run", action="store_true")

    notes_p = sub.add_parser("release-notes", help="Generate GitHub Release Markdown")
    notes_p.add_argument("--tag", default=None)
    notes_p.add_argument("--artifacts-json", type=Path, default=None)
    notes_p.add_argument("--previous-tag", default=None)
    notes_p.add_argument("--commit-sha", default=None)
    notes_p.add_argument("--out", type=Path, default=None)

    hl_p = sub.add_parser("highlights", help="Print JSON array of top release highlights")
    hl_p.add_argument("--version", default=None)
    hl_p.add_argument("--max-items", type=int, default=6)

    args = parser.parse_args(argv)
    pubspec_ver = read_pubspec_app_version()
    changelog_text = args.changelog.read_text(encoding="utf-8")

    if args.command == "promote":
        ver = (
            AppVersion.parse(args.version, default_build=pubspec_ver.build_number)
            if args.version
            else pubspec_ver
        )
        updated = promote_changelog(
            changelog_text, version=ver, release_date=args.date, repo=args.repo
        )
        if not args.dry_run:
            args.changelog.write_text(updated, encoding="utf-8")
        print(f"Promoted CHANGELOG.md to [{ver.semver}]")
        return 0

    if args.command == "highlights":
        ver_str = args.version or pubspec_ver.semver
        items = extract_highlights(
            changelog_text, ver_str, max_items=args.max_items
        )
        print(json.dumps(items, indent=2, ensure_ascii=False))
        return 0

    if args.command == "release-notes":
        ver = (
            AppVersion.parse(args.tag, default_build=pubspec_ver.build_number)
            if args.tag
            else pubspec_ver
        )
        artifacts_meta = None
        if args.artifacts_json and args.artifacts_json.exists():
            artifacts_meta = json.loads(args.artifacts_json.read_text(encoding="utf-8"))
        prev_tag, git_changes = collect_git_changes(
            previous_tag=args.previous_tag
        )
        commit_sha = args.commit_sha or _git_output(["rev-parse", "HEAD"])
        markdown = render_release_notes(
            version=ver,
            changelog_text=changelog_text,
            artifacts_meta=artifacts_meta,
            previous_tag=prev_tag,
            git_changes=git_changes,
            commit_sha=commit_sha,
            repo=args.repo,
        )
        if args.out:
            args.out.parent.mkdir(parents=True, exist_ok=True)
            args.out.write_text(markdown, encoding="utf-8")
            print(f"Wrote release notes to {args.out}")
        else:
            print(markdown)
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
