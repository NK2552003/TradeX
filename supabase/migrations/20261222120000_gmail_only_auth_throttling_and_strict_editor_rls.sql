-- ============================================================================
-- AlphaJournal Forward-Only Migration: 20261222120000
-- Purpose:
--   1. Strict @gmail.com-only sign-up / account enforcement at DB level
--      (blocks non-Gmail addresses & canonical dot-alias duplicates from
--      inserting into auth.users or public.profiles).
--   2. Server-side rate limiting + bounded pre-flight RPCs:
--      - public.check_gmail_signup_eligibility(p_email text)
--      - public.check_registered_gmail_account(p_email text)
--   3. Strict owner/author RLS policies (USING + WITH CHECK) and ownership
--      immutability triggers for Notion-like live editor content:
--      - public.trader_notes
--      - public.journal_entries
--      - public.strategies & public.strategy_versions
--      - public.community_posts
--      - public.community_discussions & public.community_discussion_replies
--   4. Additive editor_mode ('visual' | 'markdown') column & high-traffic
--      composite indexes.
--
-- Safe to run directly in Supabase SQL Editor (idempotent, forward-only).
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 1. Private internal schema (never exposed via PostgREST Data API)
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS alphajournal_private;
REVOKE ALL ON SCHEMA alphajournal_private FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2. Strict @gmail.com validation & canonicalization helpers
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION alphajournal_private.is_valid_strict_gmail(p_email text)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  v_clean text;
  v_local text;
  v_domain text;
  v_at_pos integer;
BEGIN
  IF p_email IS NULL THEN
    RETURN false;
  END IF;

  v_clean := lower(btrim(p_email));
  IF v_clean = '' OR length(v_clean) > 254 OR position(' ' IN v_clean) > 0 THEN
    RETURN false;
  END IF;

  v_at_pos := position('@' IN v_clean);
  IF v_at_pos <= 1 OR position('@' IN substring(v_clean FROM v_at_pos + 1)) > 0 THEN
    RETURN false;
  END IF;

  v_local := substring(v_clean FROM 1 FOR v_at_pos - 1);
  v_domain := substring(v_clean FROM v_at_pos + 1);

  -- Strictly @gmail.com only (rejects @googlemail.com and all other providers)
  IF v_domain <> 'gmail.com' THEN
    RETURN false;
  END IF;

  -- Reject '+' subaddressing aliases and invalid dot placements
  IF position('+' IN v_local) > 0
     OR left(v_local, 1) = '.'
     OR right(v_local, 1) = '.'
     OR position('..' IN v_local) > 0 THEN
    RETURN false;
  END IF;

  -- Gmail usernames are 6-30 characters of letters, digits, and periods
  IF length(v_local) < 6 OR length(v_local) > 30 THEN
    RETURN false;
  END IF;

  IF v_local !~ '^[a-z0-9.]+$' THEN
    RETURN false;
  END IF;

  -- Require at least 6 alphanumeric characters after stripping dots
  IF length(replace(v_local, '.', '')) < 6 THEN
    RETURN false;
  END IF;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION alphajournal_private.canonical_gmail(p_email text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  v_clean text;
  v_local text;
BEGIN
  IF NOT alphajournal_private.is_valid_strict_gmail(p_email) THEN
    RETURN NULL;
  END IF;
  v_clean := lower(btrim(p_email));
  v_local := split_part(v_clean, '@', 1);
  RETURN replace(v_local, '.', '') || '@gmail.com';
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.is_valid_strict_gmail(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION alphajournal_private.canonical_gmail(text) FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 3. Private rate-limit bucket table for heavy-traffic abuse protection
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS alphajournal_private.auth_rate_limits (
  bucket text PRIMARY KEY,
  hit_count integer NOT NULL DEFAULT 1,
  window_started_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

REVOKE ALL ON TABLE alphajournal_private.auth_rate_limits FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION alphajournal_private.consume_rate_limit(
  p_bucket text,
  p_limit integer,
  p_window_seconds integer
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now timestamptz := now();
  v_count integer;
BEGIN
  IF p_bucket IS NULL OR btrim(p_bucket) = '' OR p_limit <= 0 OR p_window_seconds <= 0 THEN
    RETURN false;
  END IF;

  -- Opportunistic pruning of stale rate-limit rows (keeps table tiny)
  DELETE FROM alphajournal_private.auth_rate_limits
  WHERE updated_at < v_now - interval '2 hours';

  INSERT INTO alphajournal_private.auth_rate_limits AS rl (bucket, hit_count, window_started_at, updated_at)
  VALUES (p_bucket, 1, v_now, v_now)
  ON CONFLICT (bucket) DO UPDATE
  SET
    hit_count = CASE
      WHEN rl.window_started_at <= v_now - make_interval(secs => p_window_seconds)
        THEN 1
      ELSE rl.hit_count + 1
    END,
    window_started_at = CASE
      WHEN rl.window_started_at <= v_now - make_interval(secs => p_window_seconds)
        THEN v_now
      ELSE rl.window_started_at
    END,
    updated_at = v_now
  RETURNING hit_count INTO v_count;

  RETURN v_count <= p_limit;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.consume_rate_limit(text, integer, integer) FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 4. Database triggers blocking non-Gmail accounts & dot-alias duplicates
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION alphajournal_private.enforce_gmail_only_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_canonical text;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.email IS NOT DISTINCT FROM OLD.email THEN
    RETURN NEW;
  END IF;

  IF NOT alphajournal_private.is_valid_strict_gmail(NEW.email) THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'gmail_only_required: Only valid @gmail.com email addresses are allowed.';
  END IF;

  v_canonical := alphajournal_private.canonical_gmail(NEW.email);

  IF EXISTS (
    SELECT 1
    FROM auth.users u
    WHERE u.deleted_at IS NULL
      AND u.id <> NEW.id
      AND alphajournal_private.canonical_gmail(u.email) = v_canonical
  ) THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'email_already_exists: An account with this Gmail address already exists.';
  END IF;

  NEW.email := lower(btrim(NEW.email));
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.enforce_gmail_only_auth_user() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('auth.users') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_alphajournal_gmail_only_auth_users ON auth.users;
    CREATE TRIGGER trg_alphajournal_gmail_only_auth_users
      BEFORE INSERT OR UPDATE OF email ON auth.users
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.enforce_gmail_only_auth_user();
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION alphajournal_private.enforce_gmail_only_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.email IS NOT DISTINCT FROM OLD.email THEN
    RETURN NEW;
  END IF;

  IF NEW.email IS NOT NULL AND btrim(NEW.email) <> '' THEN
    IF NOT alphajournal_private.is_valid_strict_gmail(NEW.email) THEN
      RAISE EXCEPTION USING
        ERRCODE = 'P0001',
        MESSAGE = 'gmail_only_required: Only valid @gmail.com email addresses are allowed.';
    END IF;
    NEW.email := lower(btrim(NEW.email));
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.enforce_gmail_only_profile() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'profiles'
      AND column_name = 'email'
  ) THEN
    DROP TRIGGER IF EXISTS trg_alphajournal_gmail_only_profiles ON public.profiles;
    CREATE TRIGGER trg_alphajournal_gmail_only_profiles
      BEFORE INSERT OR UPDATE OF email ON public.profiles
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.enforce_gmail_only_profile();
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. Bounded, rate-limited pre-flight RPCs for Sign-Up, Sign-In, & Reset/OTP
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.check_gmail_signup_eligibility(p_email text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_headers jsonb;
  v_ip text;
  v_canonical text;
BEGIN
  BEGIN
    v_headers := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  EXCEPTION WHEN OTHERS THEN
    v_headers := '{}'::jsonb;
  END;

  v_ip := coalesce(
    nullif(split_part(coalesce(v_headers->>'x-forwarded-for', ''), ',', 1), ''),
    nullif(v_headers->>'cf-connecting-ip', ''),
    'client'
  );

  IF NOT alphajournal_private.consume_rate_limit('signup_check:' || v_ip, 20, 60) THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'rate_limited');
  END IF;

  IF NOT alphajournal_private.is_valid_strict_gmail(p_email) THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'gmail_only_required');
  END IF;

  v_canonical := alphajournal_private.canonical_gmail(p_email);

  IF EXISTS (
    SELECT 1
    FROM auth.users u
    WHERE u.deleted_at IS NULL
      AND alphajournal_private.canonical_gmail(u.email) = v_canonical
  ) THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'email_already_exists');
  END IF;

  RETURN jsonb_build_object('allowed', true, 'reason', 'ok');
END;
$$;

CREATE OR REPLACE FUNCTION public.check_registered_gmail_account(p_email text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_headers jsonb;
  v_ip text;
  v_canonical text;
  v_exists boolean;
BEGIN
  BEGIN
    v_headers := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  EXCEPTION WHEN OTHERS THEN
    v_headers := '{}'::jsonb;
  END;

  v_ip := coalesce(
    nullif(split_part(coalesce(v_headers->>'x-forwarded-for', ''), ',', 1), ''),
    nullif(v_headers->>'cf-connecting-ip', ''),
    'client'
  );

  IF NOT alphajournal_private.consume_rate_limit('account_check:' || v_ip, 15, 60) THEN
    RETURN jsonb_build_object('exists', false, 'reason', 'rate_limited');
  END IF;

  IF NOT alphajournal_private.is_valid_strict_gmail(p_email) THEN
    RETURN jsonb_build_object('exists', false, 'reason', 'gmail_only_required');
  END IF;

  v_canonical := alphajournal_private.canonical_gmail(p_email);

  SELECT EXISTS (
    SELECT 1
    FROM auth.users u
    WHERE u.deleted_at IS NULL
      AND alphajournal_private.canonical_gmail(u.email) = v_canonical
  ) INTO v_exists;

  IF v_exists THEN
    RETURN jsonb_build_object('exists', true, 'reason', 'ok');
  END IF;

  RETURN jsonb_build_object('exists', false, 'reason', 'account_not_found');
END;
$$;

REVOKE ALL ON FUNCTION public.check_gmail_signup_eligibility(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_gmail_signup_eligibility(text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.check_registered_gmail_account(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_registered_gmail_account(text) TO anon, authenticated;

-- ----------------------------------------------------------------------------
-- 6. Ownership immutability helpers (prevents hijacking user_id / author_id)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION alphajournal_private.prevent_user_id_reassignment()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'owner_only: Record ownership cannot be reassigned.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION alphajournal_private.prevent_author_id_reassignment()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.author_id IS DISTINCT FROM OLD.author_id THEN
    RAISE EXCEPTION USING
      ERRCODE = '42501',
      MESSAGE = 'author_only: Post or discussion authorship cannot be reassigned.';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.prevent_user_id_reassignment() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION alphajournal_private.prevent_author_id_reassignment() FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 7. Strict Owner & Author RLS + Additive editor_mode + High-Traffic Indexes
-- ----------------------------------------------------------------------------

-- 7a. public.trader_notes (Owner-only writes; public read only when is_public = true)
DO $$
BEGIN
  IF to_regclass('public.trader_notes') IS NOT NULL THEN
    ALTER TABLE public.trader_notes
      ADD COLUMN IF NOT EXISTS editor_mode text NOT NULL DEFAULT 'visual';

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conname = 'trader_notes_editor_mode_check'
        AND conrelid = 'public.trader_notes'::regclass
    ) THEN
      ALTER TABLE public.trader_notes
        ADD CONSTRAINT trader_notes_editor_mode_check
        CHECK (editor_mode IN ('visual', 'markdown'));
    END IF;

    ALTER TABLE public.trader_notes ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_trader_notes_select_owner_or_public" ON public.trader_notes;
    DROP POLICY IF EXISTS "alphajournal_trader_notes_insert_owner" ON public.trader_notes;
    DROP POLICY IF EXISTS "alphajournal_trader_notes_update_owner" ON public.trader_notes;
    DROP POLICY IF EXISTS "alphajournal_trader_notes_delete_owner" ON public.trader_notes;

    CREATE POLICY "alphajournal_trader_notes_select_owner_or_public"
      ON public.trader_notes FOR SELECT
      USING (is_public = true OR (SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_trader_notes_insert_owner"
      ON public.trader_notes FOR INSERT TO authenticated
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_trader_notes_update_owner"
      ON public.trader_notes FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = user_id)
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_trader_notes_delete_owner"
      ON public.trader_notes FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = user_id);

    DROP TRIGGER IF EXISTS trg_alphajournal_trader_notes_lock_owner ON public.trader_notes;
    CREATE TRIGGER trg_alphajournal_trader_notes_lock_owner
      BEFORE UPDATE OF user_id ON public.trader_notes
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.prevent_user_id_reassignment();

    CREATE INDEX IF NOT EXISTS idx_trader_notes_user_updated
      ON public.trader_notes (user_id, updated_at DESC);
  END IF;
END;
$$;

-- 7b. public.journal_entries (Owner-only writes; public read only when is_public = true)
DO $$
BEGIN
  IF to_regclass('public.journal_entries') IS NOT NULL THEN
    ALTER TABLE public.journal_entries
      ADD COLUMN IF NOT EXISTS editor_mode text NOT NULL DEFAULT 'visual';

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conname = 'journal_entries_editor_mode_check'
        AND conrelid = 'public.journal_entries'::regclass
    ) THEN
      ALTER TABLE public.journal_entries
        ADD CONSTRAINT journal_entries_editor_mode_check
        CHECK (editor_mode IN ('visual', 'markdown'));
    END IF;

    ALTER TABLE public.journal_entries ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_journal_entries_select_owner_or_public" ON public.journal_entries;
    DROP POLICY IF EXISTS "alphajournal_journal_entries_insert_owner" ON public.journal_entries;
    DROP POLICY IF EXISTS "alphajournal_journal_entries_update_owner" ON public.journal_entries;
    DROP POLICY IF EXISTS "alphajournal_journal_entries_delete_owner" ON public.journal_entries;

    CREATE POLICY "alphajournal_journal_entries_select_owner_or_public"
      ON public.journal_entries FOR SELECT
      USING (is_public = true OR (SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_journal_entries_insert_owner"
      ON public.journal_entries FOR INSERT TO authenticated
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_journal_entries_update_owner"
      ON public.journal_entries FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = user_id)
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_journal_entries_delete_owner"
      ON public.journal_entries FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = user_id);

    DROP TRIGGER IF EXISTS trg_alphajournal_journal_entries_lock_owner ON public.journal_entries;
    CREATE TRIGGER trg_alphajournal_journal_entries_lock_owner
      BEFORE UPDATE OF user_id ON public.journal_entries
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.prevent_user_id_reassignment();

    CREATE INDEX IF NOT EXISTS idx_journal_entries_user_updated
      ON public.journal_entries (user_id, updated_at DESC);
  END IF;
END;
$$;

-- 7c. public.strategies & public.strategy_versions (Owner-only writes; public read when visibility = 'public')
DO $$
BEGIN
  IF to_regclass('public.strategies') IS NOT NULL THEN
    ALTER TABLE public.strategies
      ADD COLUMN IF NOT EXISTS editor_mode text NOT NULL DEFAULT 'visual';

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conname = 'strategies_editor_mode_check'
        AND conrelid = 'public.strategies'::regclass
    ) THEN
      ALTER TABLE public.strategies
        ADD CONSTRAINT strategies_editor_mode_check
        CHECK (editor_mode IN ('visual', 'markdown'));
    END IF;

    ALTER TABLE public.strategies ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_strategies_select_owner_or_public" ON public.strategies;
    DROP POLICY IF EXISTS "alphajournal_strategies_insert_owner" ON public.strategies;
    DROP POLICY IF EXISTS "alphajournal_strategies_update_owner" ON public.strategies;
    DROP POLICY IF EXISTS "alphajournal_strategies_delete_owner" ON public.strategies;

    CREATE POLICY "alphajournal_strategies_select_owner_or_public"
      ON public.strategies FOR SELECT
      USING (visibility = 'public' OR (SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_strategies_insert_owner"
      ON public.strategies FOR INSERT TO authenticated
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_strategies_update_owner"
      ON public.strategies FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = user_id)
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY "alphajournal_strategies_delete_owner"
      ON public.strategies FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = user_id);

    DROP TRIGGER IF EXISTS trg_alphajournal_strategies_lock_owner ON public.strategies;
    CREATE TRIGGER trg_alphajournal_strategies_lock_owner
      BEFORE UPDATE OF user_id ON public.strategies
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.prevent_user_id_reassignment();

    CREATE INDEX IF NOT EXISTS idx_strategies_user_updated
      ON public.strategies (user_id, updated_at DESC);
  END IF;

  IF to_regclass('public.strategy_versions') IS NOT NULL THEN
    ALTER TABLE public.strategy_versions ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_strategy_versions_select_owner_or_public" ON public.strategy_versions;
    DROP POLICY IF EXISTS "alphajournal_strategy_versions_insert_owner" ON public.strategy_versions;
    DROP POLICY IF EXISTS "alphajournal_strategy_versions_update_owner" ON public.strategy_versions;
    DROP POLICY IF EXISTS "alphajournal_strategy_versions_delete_owner" ON public.strategy_versions;

    CREATE POLICY "alphajournal_strategy_versions_select_owner_or_public"
      ON public.strategy_versions FOR SELECT
      USING (
        EXISTS (
          SELECT 1 FROM public.strategies s
          WHERE s.id = strategy_versions.strategy_id
            AND (s.visibility = 'public' OR s.user_id = (SELECT auth.uid()))
        )
      );

    CREATE POLICY "alphajournal_strategy_versions_insert_owner"
      ON public.strategy_versions FOR INSERT TO authenticated
      WITH CHECK (
        author_id = (SELECT auth.uid())
        AND EXISTS (
          SELECT 1 FROM public.strategies s
          WHERE s.id = strategy_versions.strategy_id
            AND s.user_id = (SELECT auth.uid())
        )
      );

    CREATE POLICY "alphajournal_strategy_versions_update_owner"
      ON public.strategy_versions FOR UPDATE TO authenticated
      USING (
        author_id = (SELECT auth.uid())
        AND EXISTS (
          SELECT 1 FROM public.strategies s
          WHERE s.id = strategy_versions.strategy_id
            AND s.user_id = (SELECT auth.uid())
        )
      )
      WITH CHECK (
        author_id = (SELECT auth.uid())
        AND EXISTS (
          SELECT 1 FROM public.strategies s
          WHERE s.id = strategy_versions.strategy_id
            AND s.user_id = (SELECT auth.uid())
        )
      );

    CREATE POLICY "alphajournal_strategy_versions_delete_owner"
      ON public.strategy_versions FOR DELETE TO authenticated
      USING (
        EXISTS (
          SELECT 1 FROM public.strategies s
          WHERE s.id = strategy_versions.strategy_id
            AND s.user_id = (SELECT auth.uid())
        )
      );
  END IF;
END;
$$;

-- 7d. public.community_posts (Author-only writes; public read when is_public = true)
DO $$
BEGIN
  IF to_regclass('public.community_posts') IS NOT NULL THEN
    ALTER TABLE public.community_posts
      ADD COLUMN IF NOT EXISTS editor_mode text NOT NULL DEFAULT 'visual';

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conname = 'community_posts_editor_mode_check'
        AND conrelid = 'public.community_posts'::regclass
    ) THEN
      ALTER TABLE public.community_posts
        ADD CONSTRAINT community_posts_editor_mode_check
        CHECK (editor_mode IN ('visual', 'markdown'));
    END IF;

    ALTER TABLE public.community_posts ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_community_posts_select_public_or_author" ON public.community_posts;
    DROP POLICY IF EXISTS "alphajournal_community_posts_insert_author" ON public.community_posts;
    DROP POLICY IF EXISTS "alphajournal_community_posts_update_author" ON public.community_posts;
    DROP POLICY IF EXISTS "alphajournal_community_posts_delete_author" ON public.community_posts;

    CREATE POLICY "alphajournal_community_posts_select_public_or_author"
      ON public.community_posts FOR SELECT
      USING (is_public = true OR (SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_community_posts_insert_author"
      ON public.community_posts FOR INSERT TO authenticated
      WITH CHECK ((SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_community_posts_update_author"
      ON public.community_posts FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = author_id)
      WITH CHECK ((SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_community_posts_delete_author"
      ON public.community_posts FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = author_id);

    DROP TRIGGER IF EXISTS trg_alphajournal_community_posts_lock_author ON public.community_posts;
    CREATE TRIGGER trg_alphajournal_community_posts_lock_author
      BEFORE UPDATE OF author_id ON public.community_posts
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.prevent_author_id_reassignment();

    CREATE INDEX IF NOT EXISTS idx_community_posts_public_created
      ON public.community_posts (is_public, created_at DESC);
  END IF;
END;
$$;

-- 7e. public.community_discussions & public.community_discussion_replies (Author-only edits)
DO $$
BEGIN
  IF to_regclass('public.community_discussions') IS NOT NULL THEN
    ALTER TABLE public.community_discussions ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_discussions_insert_author" ON public.community_discussions;
    DROP POLICY IF EXISTS "alphajournal_discussions_update_author" ON public.community_discussions;
    DROP POLICY IF EXISTS "alphajournal_discussions_delete_author" ON public.community_discussions;

    CREATE POLICY "alphajournal_discussions_insert_author"
      ON public.community_discussions FOR INSERT TO authenticated
      WITH CHECK ((SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_discussions_update_author"
      ON public.community_discussions FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = author_id)
      WITH CHECK ((SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_discussions_delete_author"
      ON public.community_discussions FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = author_id);

    DROP TRIGGER IF EXISTS trg_alphajournal_discussions_lock_author ON public.community_discussions;
    CREATE TRIGGER trg_alphajournal_discussions_lock_author
      BEFORE UPDATE OF author_id ON public.community_discussions
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.prevent_author_id_reassignment();
  END IF;

  IF to_regclass('public.community_discussion_replies') IS NOT NULL THEN
    ALTER TABLE public.community_discussion_replies ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_discussion_replies_insert_author" ON public.community_discussion_replies;
    DROP POLICY IF EXISTS "alphajournal_discussion_replies_update_author" ON public.community_discussion_replies;
    DROP POLICY IF EXISTS "alphajournal_discussion_replies_delete_author" ON public.community_discussion_replies;

    CREATE POLICY "alphajournal_discussion_replies_insert_author"
      ON public.community_discussion_replies FOR INSERT TO authenticated
      WITH CHECK ((SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_discussion_replies_update_author"
      ON public.community_discussion_replies FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = author_id)
      WITH CHECK ((SELECT auth.uid()) = author_id);

    CREATE POLICY "alphajournal_discussion_replies_delete_author"
      ON public.community_discussion_replies FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = author_id);

    DROP TRIGGER IF EXISTS trg_alphajournal_discussion_replies_lock_author ON public.community_discussion_replies;
    CREATE TRIGGER trg_alphajournal_discussion_replies_lock_author
      BEFORE UPDATE OF author_id ON public.community_discussion_replies
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.prevent_author_id_reassignment();

    CREATE INDEX IF NOT EXISTS idx_discussion_replies_discussion_created
      ON public.community_discussion_replies (discussion_id, created_at ASC);
  END IF;
END;
$$;

COMMIT;

-- ============================================================================
-- Rollback / Remediation Notes (Forward-only migration reference):
--   To revert Gmail-only trigger enforcement without dropping user data:
--     DROP TRIGGER IF EXISTS trg_alphajournal_gmail_only_auth_users ON auth.users;
--     DROP TRIGGER IF EXISTS trg_alphajournal_gmail_only_profiles ON public.profiles;
--   To revert pre-flight RPCs:
--     DROP FUNCTION IF EXISTS public.check_gmail_signup_eligibility(text);
--     DROP FUNCTION IF EXISTS public.check_registered_gmail_account(text);
--   Note: Keep RLS enabled on all public tables; never disable RLS in production.
-- ============================================================================
