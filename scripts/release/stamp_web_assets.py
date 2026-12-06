#!/usr/bin/env python3
"""Stamp AlphaJournal build/web/index.html with a unique per-build version token.

Adds/updates `<meta name="aj-build-id" content="...">` and appends `?v=<id>` to
first-party local script/preload tags so stale intermediate or browser caches
never pair a fresh `index.html` with older JS bridges or bootstrap scripts.
Does not mutate source files under `web/` or external `https://` URLs.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent

STAMPED_SCRIPTS = (
    "flutter_bootstrap.js",
    "nav_transition.js",
    "app_update.js",
    "app_install.js",
    "adsense.js",
    "keyboard_viewport.js",
    "push_notifications.js",
    "razorpay_checkout.js",
)

BUILD_ID_SANITIZE = re.compile(r"[^0-9A-Za-z._-]+")
META_TAG_PATTERN = re.compile(
    r'<meta\s+name="aj-build-id"\s+content="[^"]*"\s*/?>',
    re.IGNORECASE,
)
THEME_COLOR_PATTERN = re.compile(
    r'(<meta\s+name="theme-color"\s+content="[^"]*"\s*/?>)',
    re.IGNORECASE,
)
SCRIPT_ATTR_PATTERN = re.compile(
    r'(\b(?:src|href)=")(/?(?:'
    + "|".join(re.escape(name) for name in STAMPED_SCRIPTS)
    + r'))(?:\?v=[^"]*)?(")',
)


def sanitize_build_id(raw: str) -> str:
    cleaned = BUILD_ID_SANITIZE.sub("-", raw.replace("+", "-")).strip("-")
    if not cleaned:
        raise ValueError("build_id cannot be empty after sanitization")
    return cleaned[:64]


def resolve_default_build_id(repo_root: Path = ROOT) -> str:
    meta_raw = subprocess.check_output(
        [sys.executable, str(repo_root / "scripts/release/version_manager.py"), "show"],
        cwd=str(repo_root),
        text=True,
    )
    meta = json.loads(meta_raw)
    version = str(meta.get("version", "0.0.0")).strip()
    build_number = str(meta.get("build_number", "0")).strip()
    short_sha = ""
    try:
        short_sha = subprocess.check_output(
            ["git", "rev-parse", "--short=8", "HEAD"],
            cwd=str(repo_root),
            stderr=subprocess.DEVNULL,
            text=True,
        ).strip()
    except (OSError, subprocess.CalledProcessError):
        short_sha = ""
    parts = [version, build_number]
    if short_sha:
        parts.append(short_sha)
    return sanitize_build_id("-".join(p for p in parts if p))


def stamp_index_html(html: str, build_id: str) -> str:
    safe_id = sanitize_build_id(build_id)
    meta_tag = f'<meta name="aj-build-id" content="{safe_id}">'
    if META_TAG_PATTERN.search(html):
        updated = META_TAG_PATTERN.sub(meta_tag, html, count=1)
    elif THEME_COLOR_PATTERN.search(html):
        updated = THEME_COLOR_PATTERN.sub(rf"\1\n  {meta_tag}", html, count=1)
    elif "</head>" in html:
        updated = html.replace("</head>", f"  {meta_tag}\n</head>", 1)
    else:
        raise ValueError("index.html is missing a </head> tag")

    updated = SCRIPT_ATTR_PATTERN.sub(rf"\1\2?v={safe_id}\3", updated)
    return updated


def stamp_web_dir(web_dir: Path, build_id: str | None = None) -> str:
    index_path = web_dir / "index.html"
    if not index_path.is_file():
        raise FileNotFoundError(f"Built index.html not found at {index_path}")
    resolved = sanitize_build_id(build_id) if build_id else resolve_default_build_id()
    original = index_path.read_text(encoding="utf-8")
    stamped = stamp_index_html(original, resolved)
    index_path.write_text(stamped, encoding="utf-8")
    return resolved


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Stamp built Flutter web index.html with versioned query tokens.",
    )
    parser.add_argument(
        "web_dir",
        nargs="?",
        default=str(ROOT / "build/web"),
        help="Path to the built Flutter web output directory (default: build/web).",
    )
    parser.add_argument(
        "--build-id",
        default=None,
        help="Explicit build identifier (defaults to <semver>-<build>-<gitsha>).",
    )
    args = parser.parse_args(argv)
    stamped_id = stamp_web_dir(Path(args.web_dir), build_id=args.build_id)
    print(f"Stamped web bundle index.html with aj-build-id={stamped_id}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
