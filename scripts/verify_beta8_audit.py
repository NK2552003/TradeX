#!/usr/bin/env python3
"""Automated verification suite for AlphaJournal 1.0.0-beta.11 changes.

Runs static integrity, import resolution, SQL security policy verification
(against the private `alphajournal-private` repository and public leak guards),
cross-file version sync verification, branding hygiene, and secret/credential
leak checks across all touched files.
"""

from __future__ import annotations

import json
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
PRIVATE_ROOT = pathlib.Path(
    os.environ.get(
        "ALPHAJOURNAL_PRIVATE_ROOT",
        str(ROOT.parent / "alphajournal-private"),
    )
).resolve()

TOUCHED_DART_FILES = [
    "lib/main.dart",
    "lib/core/cache/stale_cache_store.dart",
    "lib/core/cache/fresh_launch_coordinator.dart",
    "lib/core/cache/fresh_launch_coordinator_stub.dart",
    "lib/core/cache/fresh_launch_coordinator_web.dart",
    "lib/core/update/app_update_coordinator.dart",
    "lib/core/config/customer_limitations.dart",
    "lib/core/network/request_throttler.dart",
    "lib/core/app-ui/blocks/discussion_blocks.dart",
    "lib/features/community/data/community_repository.dart",
    "lib/features/community/presentation/views/community_discussion_detail_view.dart",
    "lib/features/notes/data/notes_repository.dart",
    "lib/features/journal/data/journal_repository.dart",
    "lib/features/strategies/data/strategies_repository.dart",
    "lib/features/market_data/data/asset_market_repository.dart",
    "lib/features/messages/data/messages_repository.dart",
    "lib/features/watchlists/data/watchlist_alerts_repository.dart",
    "lib/features/workspace/data/workspace_post_service.dart",
    "lib/features/copilot/data/copilot_controller.dart",
    "lib/features/settings/data/repositories/profile_settings_repository.dart",
    "lib/features/settings/data/repositories/ai_settings_repository.dart",
    "lib/features/auth/data/services/auth_email_policy.dart",
    "lib/features/auth/data/services/supabase_auth_backend_service.dart",
    "lib/features/auth/data/services/auth_backend_service.dart",
    "lib/features/auth/data/repositories/supabase_auth_otp_repository.dart",
    "lib/features/auth/data/services/google_direct_oauth_service.dart",
    "lib/features/auth/presentation/pages/signup_page.dart",
    "lib/features/auth/presentation/pages/login_page.dart",
    "lib/features/auth/presentation/pages/forgot_password_page.dart",
    "lib/features/auth/presentation/pages/otp_verification_page.dart",
    "lib/features/auth/presentation/pages/auth_wrapper.dart",
    "lib/core/flutter-ui/components/ui_editor_toolbar.dart",
    "lib/core/markdown_kit/notion_live_editor.dart",
    "lib/core/markdown_kit/markdown_kit.dart",
    "lib/features/copilot/presentation/visual_page_editor.dart",
    "lib/features/notes/ui/note_editor_screen.dart",
    "lib/features/journal/ui/journal_editor_screen.dart",
    "lib/features/strategies/ui/strategy_editor_screen.dart",
    "lib/features/community/presentation/widgets/community_composer_card.dart",
    "lib/features/community/presentation/widgets/community_highlighted_text.dart",
    "lib/features/auth/presentation/pages/get_started_page.dart",
    "lib/features/public_site/data/public_site_repository.dart",
    "lib/core/data/app_entitlements.dart",
    "lib/core/app-ui/blocks/trader_notify_blocks.dart",
    "lib/core/app-ui/blocks/notification_blocks.dart",
    "lib/core/notifications/notification_target.dart",
    "lib/core/notifications/notification_router.dart",
    "lib/core/widgets/app_notifications_overlay.dart",
    "lib/core/widgets/app_global_notifications_page.dart",
    "lib/features/auth/models/user_profile_model.dart",
    "lib/features/community/models/community_models.dart",
    "lib/features/community/data/community_cache_codec.dart",
    "lib/features/community/data/community_discussions_repository.dart",
    "lib/features/community/presentation/widgets/community_trader_card.dart",
    "lib/features/community/presentation/widgets/community_follow_button.dart",
    "lib/features/community/presentation/widgets/community_create_topic_dialog.dart",
    "lib/features/community/presentation/widgets/community_discussion_composer.dart",
    "lib/features/community/presentation/views/community_discussions_board_view.dart",
    "lib/features/community/presentation/views/community_post_detail_view.dart",
    "lib/features/community/presentation/views/community_follow_view.dart",
    "lib/features/community/presentation/views/community_notifications_view.dart",
    "lib/features/community/presentation/views/trader_connections_page.dart",
    "lib/features/settings/data/repositories/notification_prefs_repository.dart",
    "lib/core/utils/app_image_picker.dart",
    "lib/core/utils/attachment_compression_service.dart",
    "lib/features/community/presentation/widgets/community_audio_attachment_card.dart",
    "lib/features/messages/presentation/views/messages_thread_view.dart",
    "lib/features/copilot/presentation/chat_pane.dart",
    "lib/features/settings/presentation/pages/shared/trader_profile_preview_page.dart",
    "lib/features/settings/presentation/pages/shared/profile_settings_page.dart",
    "test/core/cache/stale_cache_store_test.dart",
    "test/features/auth/gmail_only_and_throttling_test.dart",
    "test/core/markdown_kit/notion_live_editor_and_discussion_stats_test.dart",
    "test/features/watchlists/watchlist_alerts_repository_test.dart",
    "test/features/community/community_ux_and_badge_policy_test.dart",
]

MIGRATION_SQL = (
    "supabase/migrations/"
    "20261222120000_gmail_only_auth_throttling_and_strict_editor_rls.sql"
)
MIGRATION_SQL_V2 = (
    "supabase/migrations/"
    "20261223120000_discussions_author_lifecycle_strategy_topics_and_badge_expiry.sql"
)
MIGRATION_SQL_V3 = (
    "supabase/migrations/"
    "20261224120000_avatar_storage_rls_mutual_connections_and_subscription_notifs.sql"
)
MIGRATION_SQL_V4 = (
    "supabase/migrations/"
    "20261224150000_seven_day_badge_expiry_and_media_storage_rls.sql"
)


def strip_dart_comments_and_strings(source: str) -> str:
    """Removes comments and string literals to verify delimiter balance."""
    out: list[str] = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        # Line comment
        if ch == "/" and nxt == "/":
            i += 2
            while i < n and source[i] != "\n":
                i += 1
            continue
        # Block comment
        if ch == "/" and nxt == "*":
            i += 2
            while i + 1 < n and not (source[i] == "*" and source[i + 1] == "/"):
                i += 1
            i += 2
            continue
        # Raw string r'...' or r"..."
        if ch == "r" and nxt in ("'", '"'):
            quote = nxt
            if source[i + 1 : i + 4] == quote * 3:
                i += 4
                end = source.find(quote * 3, i)
                i = n if end == -1 else end + 3
            else:
                i += 2
                while i < n and source[i] != quote:
                    i += 1
                i += 1
            continue
        # Triple-quoted string
        if ch in ("'", '"') and source[i : i + 3] == ch * 3:
            quote3 = ch * 3
            i += 3
            while i < n:
                if source[i] == "\\":
                    i += 2
                    continue
                if source[i : i + 3] == quote3:
                    i += 3
                    break
                i += 1
            continue
        # Single/double-quoted string
        if ch in ("'", '"'):
            quote = ch
            i += 1
            while i < n:
                if source[i] == "\\":
                    i += 2
                    continue
                if source[i] == quote:
                    i += 1
                    break
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def check_delimiters(path: pathlib.Path, source: str) -> list[str]:
    stripped = strip_dart_comments_and_strings(source)
    pairs = {"(": ")", "[": "]", "{": "}"}
    closing = {v: k for k, v in pairs.items()}
    stack: list[str] = []
    errors: list[str] = []
    for ch in stripped:
        if ch in pairs:
            stack.append(ch)
        elif ch in closing:
            if not stack or stack[-1] != closing[ch]:
                errors.append(f"{path}: unmatched closing '{ch}'")
                return errors
            stack.pop()
    if stack:
        errors.append(f"{path}: unclosed delimiters remaining: {stack[-5:]}")
    return errors


def check_local_imports(path: pathlib.Path, source: str) -> list[str]:
    errors: list[str] = []
    for match in re.finditer(
        r"^\s*(?:import|export)\s+['\"]package:alphajournal/([^'\"]+)['\"]",
        source,
        re.MULTILINE,
    ):
        rel = match.group(1)
        target = ROOT / "lib" / rel
        if not target.exists():
            errors.append(f"{path}: unresolved import package:alphajournal/{rel}")
    return errors


def check_sql_migration(path: pathlib.Path) -> list[str]:
    errors: list[str] = []
    if not path.exists():
        return [f"Missing SQL migration file: {path}"]
    sql = path.read_text(encoding="utf-8")

    # 1. Every SECURITY DEFINER function must set search_path = ''
    definer_blocks = list(re.finditer(r"SECURITY DEFINER", sql, re.IGNORECASE))
    if len(definer_blocks) < 4:
        errors.append("Expected SECURITY DEFINER functions for triggers/RPCs")
    for m in definer_blocks:
        window = sql[m.start() : m.start() + 140]
        if "SET search_path = ''" not in window:
            errors.append(
                f"SECURITY DEFINER near offset {m.start()} missing SET search_path = ''"
            )

    # 2. Forbidden metadata authorization
    if re.search(r"raw_user_meta_data|user_metadata", sql, re.IGNORECASE):
        errors.append("SQL migration must never authorize via user_metadata")

    # 3. Required RPCs & triggers
    required_symbols = [
        "alphajournal_private.is_valid_strict_gmail",
        "alphajournal_private.canonical_gmail",
        "alphajournal_private.consume_rate_limit",
        "trg_alphajournal_gmail_only_auth_users",
        "public.check_gmail_signup_eligibility",
        "public.check_registered_gmail_account",
        "public.trader_notes",
        "public.journal_entries",
        "public.strategies",
        "public.strategy_versions",
        "public.community_posts",
        "public.community_discussions",
        "public.community_discussion_replies",
    ]
    for sym in required_symbols:
        if sym not in sql:
            errors.append(f"SQL migration missing required symbol: {sym}")

    # 4. Ownership-sensitive UPDATE policies must include both USING and WITH CHECK
    update_policies = re.findall(
        r"CREATE POLICY\s+\"[^\"]+\"\s+ON\s+[^\s]+\s+FOR UPDATE[\s\S]*?;",
        sql,
        re.IGNORECASE,
    )
    if len(update_policies) < 6:
        errors.append(
            f"Expected >= 6 ownership UPDATE policies, found {len(update_policies)}"
        )
    for pol in update_policies:
        if "USING" not in pol.upper() or "WITH CHECK" not in pol.upper():
            errors.append(f"UPDATE policy missing USING or WITH CHECK:\n{pol}")

    return errors


def check_sql_migration_v2(path: pathlib.Path) -> list[str]:
    errors: list[str] = []
    if not path.exists():
        return [f"Missing SQL migration file: {path}"]
    sql = path.read_text(encoding="utf-8")

    # 1. Every SECURITY DEFINER function must set search_path = ''
    sql_no_comments = re.sub(r"--[^\n]*", "", sql)
    definer_blocks = list(re.finditer(r"SECURITY DEFINER", sql_no_comments, re.IGNORECASE))
    if len(definer_blocks) < 5:
        errors.append(
            f"{path.name}: expected >= 5 SECURITY DEFINER functions, found {len(definer_blocks)}"
        )
    for m in definer_blocks:
        window = sql_no_comments[m.start() : m.start() + 140]
        if "SET search_path = ''" not in window:
            errors.append(
                f"{path.name}: SECURITY DEFINER near offset {m.start()} missing SET search_path = ''"
            )

    # 2. Forbidden metadata authorization
    if re.search(r"raw_user_meta_data|user_metadata", sql, re.IGNORECASE):
        errors.append(f"{path.name}: must never authorize via user_metadata")

    # 3. Required symbols for strategy topics, discussion lifecycle, and 30-day badge expiry
    required_symbols = [
        "alphajournal_private.is_desk_admin",
        "public.create_community_strategy_topic",
        "public.set_discussion_status",
        "alphajournal_private.guard_discussion_author_update",
        "alphajournal_private.is_subscription_badge_expired",
        "alphajournal_private.enforce_profile_subscription_badge_policy",
        "alphajournal_private.revoke_expired_subscription_badges",
        "public.sync_my_subscription_badge",
        "interval '30 days'",
    ]
    for sym in required_symbols:
        if sym not in sql:
            errors.append(f"{path.name}: missing required symbol: {sym}")

    # 4. Ownership-sensitive UPDATE policies must include both USING and WITH CHECK
    update_policies = re.findall(
        r"CREATE POLICY\s+\"[^\"]+\"\s+ON\s+[^\s]+\s+FOR UPDATE[\s\S]*?;",
        sql,
        re.IGNORECASE,
    )
    for pol in update_policies:
        if "USING" not in pol.upper() or "WITH CHECK" not in pol.upper():
            errors.append(f"{path.name}: UPDATE policy missing USING or WITH CHECK:\n{pol}")

    return errors


def check_sql_migration_v3(path: pathlib.Path) -> list[str]:
    errors: list[str] = []
    if not path.exists():
        return [f"Missing SQL migration file: {path}"]
    sql = path.read_text(encoding="utf-8")

    # 1. Every SECURITY DEFINER function must set search_path = ''
    sql_no_comments = re.sub(r"--[^\n]*", "", sql)
    definer_blocks = list(re.finditer(r"SECURITY DEFINER", sql_no_comments, re.IGNORECASE))
    if len(definer_blocks) < 5:
        errors.append(
            f"{path.name}: expected >= 5 SECURITY DEFINER functions, found {len(definer_blocks)}"
        )
    for m in definer_blocks:
        window = sql_no_comments[m.start() : m.start() + 140]
        if "SET search_path = ''" not in window:
            errors.append(
                f"{path.name}: SECURITY DEFINER near offset {m.start()} missing SET search_path = ''"
            )

    # 2. Forbidden metadata authorization
    if re.search(r"raw_user_meta_data|user_metadata", sql, re.IGNORECASE):
        errors.append(f"{path.name}: must never authorize via user_metadata")

    # 3. Required symbols for avatar storage RLS, mutual connections RPCs, and subscription notifications
    required_symbols = [
        "avatars_owner_insert",
        "avatars_owner_update",
        "avatars_owner_delete",
        "public.check_mutual_follow",
        "public.get_profile_connections",
        "alphajournal_private.emit_subscription_notification",
        "alphajournal_private.notify_subscription_lifecycle_events",
        "alphajournal_private.dispatch_subscription_expiry_reminders",
        "subscription_expiring_soon",
        "subscription_badge_expired",
        "payment_failed",
    ]
    for sym in required_symbols:
        if sym not in sql:
            errors.append(f"{path.name}: missing required symbol: {sym}")

    # 4. Ownership-sensitive UPDATE policies must include both USING and WITH CHECK
    update_policies = re.findall(
        r"CREATE POLICY\s+\"[^\"]+\"\s+ON\s+[^\s]+\s+FOR UPDATE[\s\S]*?;",
        sql,
        re.IGNORECASE,
    )
    if not update_policies:
        errors.append(f"{path.name}: expected owner-scoped UPDATE policy on storage.objects")
    for pol in update_policies:
        if "USING" not in pol.upper() or "WITH CHECK" not in pol.upper():
            errors.append(f"{path.name}: UPDATE policy missing USING or WITH CHECK:\n{pol}")

    return errors


def check_sql_migration_v4(path: pathlib.Path) -> list[str]:
    errors: list[str] = []
    if not path.exists():
        return [f"Missing SQL migration file: {path}"]
    sql = path.read_text(encoding="utf-8")

    # 1. Every SECURITY DEFINER function must set search_path = ''
    sql_no_comments = re.sub(r"--[^\n]*", "", sql)
    definer_blocks = list(re.finditer(r"SECURITY DEFINER", sql_no_comments, re.IGNORECASE))
    if len(definer_blocks) < 4:
        errors.append(
            f"{path.name}: expected >= 4 SECURITY DEFINER functions, found {len(definer_blocks)}"
        )
    for m in definer_blocks:
        window = sql_no_comments[m.start() : m.start() + 140]
        if "SET search_path = ''" not in window:
            errors.append(
                f"{path.name}: SECURITY DEFINER near offset {m.start()} missing SET search_path = ''"
            )

    # 2. Forbidden metadata authorization
    if re.search(r"raw_user_meta_data|user_metadata", sql, re.IGNORECASE):
        errors.append(f"{path.name}: must never authorize via user_metadata")

    # 3. Required symbols for 7-day badge expiry & media storage buckets/RLS
    required_symbols = [
        "alphajournal_private.is_subscription_badge_expired",
        "alphajournal_private.revoke_expired_subscription_badges",
        "alphajournal_private.notify_subscription_lifecycle_events",
        "alphajournal_private.dispatch_subscription_expiry_reminders",
        "interval '7 days'",
        "community-attachments",
        "note-attachments",
        "journal-attachments",
        "strategy-attachments",
        "community_attachments_owner_update",
        "note_attachments_owner_update",
        "journal_attachments_owner_update",
        "strategy_attachments_owner_update",
    ]
    for sym in required_symbols:
        if sym not in sql:
            errors.append(f"{path.name}: missing required symbol: {sym}")

    # 4. Ownership-sensitive UPDATE policies must include both USING and WITH CHECK
    update_policies = re.findall(
        r"CREATE POLICY\s+\"[^\"]+\"\s+ON\s+[^\s]+\s+FOR UPDATE[\s\S]*?;",
        sql,
        re.IGNORECASE,
    )
    if len(update_policies) < 4:
        errors.append(
            f"{path.name}: expected >= 4 owner-scoped storage UPDATE policies, found {len(update_policies)}"
        )
    for pol in update_policies:
        if "USING" not in pol.upper() or "WITH CHECK" not in pol.upper():
            errors.append(f"{path.name}: UPDATE policy missing USING or WITH CHECK:\n{pol}")

    return errors


def check_security_hygiene(paths: list[pathlib.Path]) -> list[str]:
    errors: list[str] = []
    # Never hardcode private keys, client service_role refs, or user passwords
    universal_patterns = [
        (r"Ni@250503", "hardcoded user credential"),
        (r"BEGIN\s+PRIVATE\s+KEY", "private key material"),
    ]
    for p in paths:
        if not p.exists():
            continue
        text = p.read_text(encoding="utf-8")
        patterns = list(universal_patterns)
        if p.suffix == ".dart":
            patterns.append((r"service_role", "service_role key reference"))
        label = (
            str(p.relative_to(ROOT))
            if p.is_relative_to(ROOT)
            else str(p.relative_to(PRIVATE_ROOT))
            if p.is_relative_to(PRIVATE_ROOT)
            else str(p)
        )
        for pat, desc in patterns:
            if re.search(pat, text):
                errors.append(f"{label}: forbidden {desc} detected")
    return errors


def check_version_sync() -> list[str]:
    errors: list[str] = []
    pubspec = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([^\s+]+)\+(\d+)\s*$", pubspec, re.MULTILINE)
    if not m:
        return ["pubspec.yaml missing canonical version: X.Y.Z+BUILD"]
    semver, build_str = m.group(1), m.group(2)
    build_num = int(build_str)
    full_version = f"{semver}+{build_num}"

    # Verify web/app-update.json
    manifest_path = ROOT / "web" / "app-update.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("release_tag") != f"v{semver}":
        errors.append(
            f"web/app-update.json release_tag={manifest.get('release_tag')} != v{semver}"
        )
    for platform, entry in (manifest.get("platforms") or {}).items():
        if entry.get("latest_version") != semver or entry.get("latest_build_number") != build_num:
            errors.append(
                f"web/app-update.json platform '{platform}' mismatch: "
                f"{entry.get('latest_version')}+{entry.get('latest_build_number')} != {full_version}"
            )

    # Verify Windows installer script
    iss = (ROOT / "packaging" / "windows" / "alphajournal.iss").read_text(encoding="utf-8")
    if f'#define AppVersion "{semver}"' not in iss:
        errors.append(f"packaging/windows/alphajournal.iss missing AppVersion {semver}")

    # Verify Help Centre release notes
    pub_lib = (ROOT / "assets" / "legal" / "publication_library.json").read_text(encoding="utf-8")
    if full_version not in pub_lib:
        errors.append(f"assets/legal/publication_library.json missing {full_version}")

    # Verify CHANGELOG.md has top section for semver
    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    if f"## [{semver}]" not in changelog:
        errors.append(f"CHANGELOG.md missing section ## [{semver}]")

    return errors


def main() -> int:
    errors: list[str] = []
    checked_paths: list[pathlib.Path] = []

    for rel in TOUCHED_DART_FILES:
        p = ROOT / rel
        if not p.exists():
            errors.append(f"Missing expected Dart file: {rel}")
            continue
        checked_paths.append(p)
        src = p.read_text(encoding="utf-8")
        errors.extend(check_delimiters(p, src))
        errors.extend(check_local_imports(p, src))

    # Public repository hygiene: SQL migrations belong exclusively in
    # `alphajournal-private/supabase/migrations/`, never in public `TradeX`.
    public_migrations_dir = ROOT / "supabase" / "migrations"
    if public_migrations_dir.exists():
        leaked_sql = sorted(public_migrations_dir.glob("*.sql"))
        if leaked_sql:
            for leaked in leaked_sql:
                errors.append(
                    f"Public repo must not contain SQL migration {leaked.relative_to(ROOT)} "
                    "(move to alphajournal-private/supabase/migrations/)"
                )

    sql_msg = "public SQL leak guard verified (private repo not checked out)"
    if (PRIVATE_ROOT / "supabase" / "migrations").is_dir():
        sql_path = PRIVATE_ROOT / MIGRATION_SQL
        sql_path_v2 = PRIVATE_ROOT / MIGRATION_SQL_V2
        sql_path_v3 = PRIVATE_ROOT / MIGRATION_SQL_V3
        sql_path_v4 = PRIVATE_ROOT / MIGRATION_SQL_V4
        checked_paths.extend([sql_path, sql_path_v2, sql_path_v3, sql_path_v4])
        errors.extend(check_sql_migration(sql_path))
        errors.extend(check_sql_migration_v2(sql_path_v2))
        errors.extend(check_sql_migration_v3(sql_path_v3))
        errors.extend(check_sql_migration_v4(sql_path_v4))
        sql_msg = "4 private SQL migrations + public leak guard verified"

    errors.extend(check_version_sync())
    errors.extend(check_security_hygiene(checked_paths))

    if errors:
        print("AUDIT FAILED:")
        for err in errors:
            print(f"  - {err}")
        return 1

    print(
        f"AUDIT PASSED: Verified {len(TOUCHED_DART_FILES)} Dart files "
        f"(delimiters + local imports + hygiene), version sync, and {sql_msg}."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
