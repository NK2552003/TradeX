-- ============================================================================
-- AlphaJournal Forward-Only Migration: 20261223120000
-- Purpose:
--   1. Custom Strategy Topics (`public.community_topics`):
--      - Additive columns `linked_strategy_id`, `is_strategy_topic`, `updated_at`.
--      - Strict ownership-aware RLS policies (`USING` + `WITH CHECK`).
--      - Bounded `SECURITY DEFINER` RPC `public.create_community_strategy_topic`
--        verifying auth, strategy ownership, rate limit, and slug hygiene.
--   2. Community Discussions Author Open/Closed Lifecycle & Full Editing
--      (`public.community_discussions`):
--      - `SECURITY DEFINER` RPC `public.set_discussion_status` allowing author
--        or trusted server-side `user_admin` to toggle `open` / `closed` /
--        `answered` while reserving `locked` and unlocking exclusively for
--        admins.
--      - `BEFORE UPDATE` trigger `alphajournal_private.guard_discussion_author_update`
--        preventing non-admins from mutating moderator-only columns while
--        allowing authors full editing of their own threads.
--   3. Automatic 1-Month (30-Day) Unpaid Subscription Badge Revocation
--      (`public.profiles`):
--      - Additive columns `subscription_expires_at`, `subscription_status`,
--        `badge_revoked_at`.
--      - Server-side `BEFORE INSERT OR UPDATE` trigger revoking `verified` and
--        downgrading `subscription_tier` to `'free'` once a customer's paid
--        subscription has remained unpaid >= 30 days past expiry (while
--        protecting `user_admin` and `affiliate` role badges and blocking
--        non-admin client self-elevation of billing columns).
--      - Scheduled sweep `alphajournal_private.revoke_expired_subscription_badges()`
--        for `pg_cron` / service-role batch jobs.
--      - Safe authenticated RPC `public.sync_my_subscription_badge()` returning
--        the caller's reconciled badge & tier status without privilege escalation.
--
-- Safe to run directly in Supabase SQL Editor (idempotent, forward-only).
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- 0. Ensure private internal schema & trusted admin check helper exist
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS alphajournal_private;
REVOKE ALL ON SCHEMA alphajournal_private FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION alphajournal_private.is_desk_admin(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT CASE
    WHEN p_user_id IS NULL THEN false
    WHEN to_regclass('public.profiles') IS NULL THEN false
    ELSE EXISTS (
      SELECT 1
      FROM public.profiles p
      WHERE p.id = p_user_id
        AND p.role = 'user_admin'
    )
  END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.is_desk_admin(uuid) FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 1. Custom Strategy Topics (`public.community_topics`)
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.community_topics') IS NOT NULL THEN
    ALTER TABLE public.community_topics
      ADD COLUMN IF NOT EXISTS linked_strategy_id text,
      ADD COLUMN IF NOT EXISTS is_strategy_topic boolean NOT NULL DEFAULT false,
      ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

    ALTER TABLE public.community_topics ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_topics_select_all" ON public.community_topics;
    DROP POLICY IF EXISTS "alphajournal_topics_insert_authenticated" ON public.community_topics;
    DROP POLICY IF EXISTS "alphajournal_topics_update_creator_or_admin" ON public.community_topics;
    DROP POLICY IF EXISTS "alphajournal_topics_delete_admin_only" ON public.community_topics;

    CREATE POLICY "alphajournal_topics_select_all"
      ON public.community_topics FOR SELECT
      USING (true);

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = 'community_topics'
        AND column_name = 'created_by'
    ) THEN
      CREATE POLICY "alphajournal_topics_insert_authenticated"
        ON public.community_topics FOR INSERT TO authenticated
        WITH CHECK (
          (SELECT auth.uid()) IS NOT NULL
          AND (created_by IS NULL OR created_by = (SELECT auth.uid()))
        );

      CREATE POLICY "alphajournal_topics_update_creator_or_admin"
        ON public.community_topics FOR UPDATE TO authenticated
        USING (
          created_by = (SELECT auth.uid())
          OR alphajournal_private.is_desk_admin((SELECT auth.uid()))
        )
        WITH CHECK (
          created_by = (SELECT auth.uid())
          OR alphajournal_private.is_desk_admin((SELECT auth.uid()))
        );
    ELSE
      CREATE POLICY "alphajournal_topics_insert_authenticated"
        ON public.community_topics FOR INSERT TO authenticated
        WITH CHECK ((SELECT auth.uid()) IS NOT NULL);

      CREATE POLICY "alphajournal_topics_update_creator_or_admin"
        ON public.community_topics FOR UPDATE TO authenticated
        USING (alphajournal_private.is_desk_admin((SELECT auth.uid())))
        WITH CHECK (alphajournal_private.is_desk_admin((SELECT auth.uid())));
    END IF;

    CREATE POLICY "alphajournal_topics_delete_admin_only"
      ON public.community_topics FOR DELETE TO authenticated
      USING (alphajournal_private.is_desk_admin((SELECT auth.uid())));

    CREATE INDEX IF NOT EXISTS idx_community_topics_strategy_link
      ON public.community_topics (is_strategy_topic, linked_strategy_id)
      WHERE linked_strategy_id IS NOT NULL;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_community_strategy_topic(
  p_name text,
  p_emoji text DEFAULT '🎯',
  p_description text DEFAULT '',
  p_category text DEFAULT 'Strategy',
  p_strategy_id text DEFAULT NULL
)
RETURNS TABLE (
  slug text,
  name text,
  emoji text,
  description text,
  category text,
  linked_strategy_id text,
  is_strategy_topic boolean,
  member_count integer,
  post_count integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_name text;
  v_slug text;
  v_emoji text;
  v_desc text;
  v_category text;
  v_strategy_id text;
  v_is_strategy boolean := false;
  v_has_created_by boolean := false;
  v_owns_strategy boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Authentication required to create a topic.';
  END IF;

  IF to_regclass('public.community_topics') IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42P01', MESSAGE = 'community_topics table is unavailable.';
  END IF;

  -- Reuse private rate limiter when available (max 15 topic creations per hour per user)
  IF to_regprocedure('alphajournal_private.consume_rate_limit(text,integer,integer)') IS NOT NULL THEN
    IF NOT alphajournal_private.consume_rate_limit('topic_create:' || v_uid::text, 15, 3600) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'Rate limit exceeded. Please wait before creating another topic.';
    END IF;
  END IF;

  v_name := left(btrim(COALESCE(p_name, '')), 60);
  IF length(v_name) < 2 THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Topic name must be at least 2 characters.';
  END IF;

  v_slug := regexp_replace(lower(v_name), '[^a-z0-9]+', '-', 'g');
  v_slug := regexp_replace(v_slug, '^-+|-+$', '', 'g');
  IF v_slug = '' THEN
    v_slug := 'topic-' || substr(md5(v_name || v_uid::text), 1, 8);
  END IF;
  v_slug := left(v_slug, 64);

  v_emoji := COALESCE(NULLIF(left(btrim(COALESCE(p_emoji, '')), 12), ''), '🎯');
  v_desc := left(btrim(COALESCE(p_description, '')), 260);
  v_category := COALESCE(NULLIF(left(btrim(COALESCE(p_category, '')), 40), ''), 'Strategy');
  v_strategy_id := NULLIF(left(btrim(COALESCE(p_strategy_id, '')), 120), '');

  -- Verify strategy ownership when linking a trader's own strategy
  IF v_strategy_id IS NOT NULL THEN
    IF to_regclass('public.strategies') IS NOT NULL THEN
      EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.strategies WHERE id::text = $1 AND user_id = $2)'
        INTO v_owns_strategy
        USING v_strategy_id, v_uid;
      IF NOT v_owns_strategy AND NOT alphajournal_private.is_desk_admin(v_uid) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'You can only create a strategy topic from your own strategy.';
      END IF;
    END IF;
    v_is_strategy := true;
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'community_topics'
      AND column_name = 'created_by'
  ) INTO v_has_created_by;

  IF v_has_created_by THEN
    INSERT INTO public.community_topics (
      slug, name, emoji, description, category,
      linked_strategy_id, is_strategy_topic, created_by, updated_at
    )
    VALUES (
      v_slug, v_name, v_emoji, v_desc, v_category,
      v_strategy_id, v_is_strategy, v_uid, now()
    )
    ON CONFLICT (slug) DO UPDATE
    SET
      linked_strategy_id = COALESCE(public.community_topics.linked_strategy_id, EXCLUDED.linked_strategy_id),
      is_strategy_topic = public.community_topics.is_strategy_topic OR EXCLUDED.is_strategy_topic,
      updated_at = now();
  ELSE
    INSERT INTO public.community_topics (
      slug, name, emoji, description, category,
      linked_strategy_id, is_strategy_topic, updated_at
    )
    VALUES (
      v_slug, v_name, v_emoji, v_desc, v_category,
      v_strategy_id, v_is_strategy, now()
    )
    ON CONFLICT (slug) DO UPDATE
    SET
      linked_strategy_id = COALESCE(public.community_topics.linked_strategy_id, EXCLUDED.linked_strategy_id),
      is_strategy_topic = public.community_topics.is_strategy_topic OR EXCLUDED.is_strategy_topic,
      updated_at = now();
  END IF;

  -- Auto-join creator if membership table exists
  IF to_regclass('public.community_topic_members') IS NOT NULL THEN
    INSERT INTO public.community_topic_members (topic_slug, user_id)
    VALUES (v_slug, v_uid)
    ON CONFLICT DO NOTHING;
  END IF;

  RETURN QUERY
  SELECT
    t.slug::text,
    t.name::text,
    COALESCE(t.emoji, '🎯')::text,
    COALESCE(t.description, '')::text,
    COALESCE(t.category, 'Strategy')::text,
    t.linked_strategy_id::text,
    COALESCE(t.is_strategy_topic, false)::boolean,
    COALESCE(t.member_count, 1)::integer,
    COALESCE(t.post_count, 0)::integer
  FROM public.community_topics t
  WHERE t.slug = v_slug
  LIMIT 1;
END;
$$;

REVOKE ALL ON FUNCTION public.create_community_strategy_topic(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_community_strategy_topic(text, text, text, text, text) TO authenticated;

-- ----------------------------------------------------------------------------
-- 2. Community Discussions Author Open/Closed Lifecycle & Safe Full Editing
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_discussion_status(
  p_discussion_id uuid,
  p_status text,
  p_lock_reason text DEFAULT NULL
)
RETURNS public.community_discussions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_is_admin boolean := false;
  v_row public.community_discussions;
  v_next_status text;
  v_clean_reason text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Authentication required.';
  END IF;

  v_next_status := lower(btrim(COALESCE(p_status, '')));
  IF v_next_status NOT IN ('open', 'answered', 'closed', 'locked') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid discussion status.';
  END IF;

  SELECT *
  INTO v_row
  FROM public.community_discussions
  WHERE id = p_discussion_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'Discussion not found.';
  END IF;

  v_is_admin := alphajournal_private.is_desk_admin(v_uid);

  IF v_row.author_id <> v_uid AND NOT v_is_admin THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only the discussion author or an administrator can change discussion status.';
  END IF;

  -- Only administrators may lock a discussion or unlock a moderator-locked thread
  IF (v_next_status = 'locked' OR v_row.status = 'locked') AND NOT v_is_admin THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an administrator can lock or unlock a moderated discussion.';
  END IF;

  v_clean_reason := CASE
    WHEN v_next_status = 'locked' THEN NULLIF(left(btrim(COALESCE(p_lock_reason, '')), 240), '')
    ELSE NULL
  END;

  UPDATE public.community_discussions
  SET
    status = v_next_status,
    lock_reason = v_clean_reason,
    updated_at = now()
  WHERE id = p_discussion_id
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.set_discussion_status(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_discussion_status(uuid, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION alphajournal_private.guard_discussion_author_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_role text := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_is_admin boolean := false;
BEGIN
  -- Allow service_role / postgres internal maintenance & SECURITY DEFINER RPCs
  IF v_role = 'service_role' OR current_user IN ('postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;

  v_is_admin := alphajournal_private.is_desk_admin(v_uid);
  IF v_is_admin THEN
    RETURN NEW;
  END IF;

  -- Non-admins cannot escalate into or escape from moderator-locked threads
  IF (OLD.status = 'locked' AND NEW.status IS DISTINCT FROM OLD.status)
     OR (NEW.status = 'locked' AND OLD.status IS DISTINCT FROM 'locked') THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an administrator can lock or unlock a discussion.';
  END IF;

  -- Protect moderator-managed columns from non-admin mutation
  IF NEW.lock_reason IS DISTINCT FROM OLD.lock_reason THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an administrator can edit lock_reason.';
  END IF;

  IF to_jsonb(NEW) ? 'is_pinned'
     AND (to_jsonb(NEW) -> 'is_pinned') IS DISTINCT FROM (to_jsonb(OLD) -> 'is_pinned') THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an administrator can pin or unpin a discussion.';
  END IF;

  IF to_jsonb(NEW) ? 'moderation_status'
     AND (to_jsonb(NEW) -> 'moderation_status') IS DISTINCT FROM (to_jsonb(OLD) -> 'moderation_status') THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an administrator can edit moderation_status.';
  END IF;

  IF to_jsonb(NEW) ? 'moderation_note'
     AND (to_jsonb(NEW) -> 'moderation_note') IS DISTINCT FROM (to_jsonb(OLD) -> 'moderation_note') THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an administrator can edit moderation_note.';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.guard_discussion_author_update() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('public.community_discussions') IS NOT NULL THEN
    ALTER TABLE public.community_discussions ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "alphajournal_discussions_update_author" ON public.community_discussions;
    CREATE POLICY "alphajournal_discussions_update_author"
      ON public.community_discussions FOR UPDATE TO authenticated
      USING (
        (SELECT auth.uid()) = author_id
        OR alphajournal_private.is_desk_admin((SELECT auth.uid()))
      )
      WITH CHECK (
        (SELECT auth.uid()) = author_id
        OR alphajournal_private.is_desk_admin((SELECT auth.uid()))
      );

    DROP TRIGGER IF EXISTS trg_alphajournal_discussions_guard_author_update ON public.community_discussions;
    CREATE TRIGGER trg_alphajournal_discussions_guard_author_update
      BEFORE UPDATE ON public.community_discussions
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.guard_discussion_author_update();

    CREATE INDEX IF NOT EXISTS idx_community_discussions_topic_status_created
      ON public.community_discussions (topic_slug, status, created_at DESC);
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Automatic 1-Month (30-Day) Unpaid Subscription Badge Revocation
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.profiles') IS NOT NULL THEN
    ALTER TABLE public.profiles
      ADD COLUMN IF NOT EXISTS subscription_expires_at timestamptz,
      ADD COLUMN IF NOT EXISTS subscription_status text NOT NULL DEFAULT 'active',
      ADD COLUMN IF NOT EXISTS badge_revoked_at timestamptz;

    IF NOT EXISTS (
      SELECT 1 FROM pg_constraint
      WHERE conname = 'profiles_subscription_status_check'
        AND conrelid = 'public.profiles'::regclass
    ) THEN
      ALTER TABLE public.profiles
        ADD CONSTRAINT profiles_subscription_status_check
        CHECK (subscription_status IN ('active', 'trialing', 'past_due', 'grace', 'unpaid', 'expired', 'revoked', 'cancelled'));
    END IF;

    CREATE INDEX IF NOT EXISTS idx_profiles_paid_subscription_expiry
      ON public.profiles (subscription_expires_at)
      WHERE role = 'customer' AND subscription_tier <> 'free';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION alphajournal_private.is_subscription_badge_expired(
  p_role text,
  p_tier text,
  p_expires_at timestamptz,
  p_status text,
  p_now timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  v_role text := lower(btrim(COALESCE(p_role, 'customer')));
  v_tier text := lower(btrim(COALESCE(p_tier, 'free')));
  v_status text := lower(btrim(COALESCE(p_status, 'active')));
BEGIN
  -- Affiliate and Desk Superadmin role badges do not expire from customer billing
  IF v_role <> 'customer' THEN
    RETURN false;
  END IF;

  IF v_tier = 'free' OR v_tier = '' THEN
    RETURN true;
  END IF;

  -- Revoke badge & paid tier once 1 month (30 days) have elapsed unpaid past expiry
  IF p_expires_at IS NOT NULL THEN
    RETURN (p_now - p_expires_at) >= interval '30 days';
  END IF;

  IF v_status IN ('revoked', 'unpaid', 'expired') THEN
    RETURN true;
  END IF;

  RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.is_subscription_badge_expired(text, text, timestamptz, text, timestamptz)
  FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION alphajournal_private.enforce_profile_subscription_badge_policy()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_jwt_role text := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_uid uuid := (SELECT auth.uid());
  v_is_admin boolean := false;
  v_lapsed boolean := false;
BEGIN
  -- Prevent non-admin authenticated clients from self-elevating billing/badge columns
  IF TG_OP = 'UPDATE' AND v_jwt_role = 'authenticated' THEN
    v_is_admin := alphajournal_private.is_desk_admin(v_uid);
    IF NOT v_is_admin THEN
      IF NEW.subscription_tier IS DISTINCT FROM OLD.subscription_tier
         OR NEW.verified IS DISTINCT FROM OLD.verified
         OR NEW.subscription_expires_at IS DISTINCT FROM OLD.subscription_expires_at
         OR NEW.subscription_status IS DISTINCT FROM OLD.subscription_status
         OR NEW.badge_revoked_at IS DISTINCT FROM OLD.badge_revoked_at THEN
        RAISE EXCEPTION USING
          ERRCODE = '42501',
          MESSAGE = 'Billing tier and verification badges are managed server-side.';
      END IF;
    END IF;
  END IF;

  -- Role badges for affiliates & admins remain active
  IF lower(COALESCE(NEW.role, 'customer')) <> 'customer' THEN
    NEW.verified := true;
    NEW.badge_revoked_at := NULL;
    RETURN NEW;
  END IF;

  v_lapsed := alphajournal_private.is_subscription_badge_expired(
    NEW.role,
    NEW.subscription_tier,
    NEW.subscription_expires_at,
    NEW.subscription_status,
    now()
  );

  IF v_lapsed THEN
    NEW.subscription_tier := 'free';
    NEW.verified := false;
    IF lower(COALESCE(NEW.subscription_status, '')) NOT IN ('revoked', 'expired', 'unpaid', 'cancelled') THEN
      NEW.subscription_status := 'expired';
    END IF;
    NEW.badge_revoked_at := COALESCE(NEW.badge_revoked_at, now());
  ELSE
    -- Active paid Basic/Pro customer
    IF lower(COALESCE(NEW.subscription_tier, 'free')) <> 'free' THEN
      NEW.verified := true;
      NEW.badge_revoked_at := NULL;
    ELSE
      NEW.verified := false;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.enforce_profile_subscription_badge_policy()
  FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('public.profiles') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_alphajournal_profiles_subscription_badge_policy ON public.profiles;
    CREATE TRIGGER trg_alphajournal_profiles_subscription_badge_policy
      BEFORE INSERT OR UPDATE ON public.profiles
      FOR EACH ROW
      EXECUTE FUNCTION alphajournal_private.enforce_profile_subscription_badge_policy();
  END IF;
END;
$$;

-- Scheduled batch sweep (invoke daily via pg_cron or service-role worker)
CREATE OR REPLACE FUNCTION alphajournal_private.revoke_expired_subscription_badges()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_revoked_count integer := 0;
  v_row record;
BEGIN
  IF to_regclass('public.profiles') IS NULL THEN
    RETURN 0;
  END IF;

  FOR v_row IN
    SELECT p.id
    FROM public.profiles p
    WHERE p.role = 'customer'
      AND (
        lower(COALESCE(p.subscription_tier, 'free')) <> 'free'
        OR COALESCE(p.verified, false) = true
      )
      AND alphajournal_private.is_subscription_badge_expired(
        p.role,
        p.subscription_tier,
        p.subscription_expires_at,
        p.subscription_status,
        now()
      )
  LOOP
    UPDATE public.profiles
    SET
      subscription_tier = 'free',
      verified = false,
      subscription_status = 'expired',
      badge_revoked_at = COALESCE(badge_revoked_at, now()),
      updated_at = now()
    WHERE id = v_row.id;

    v_revoked_count := v_revoked_count + 1;

    -- Emit billing notification when public.notifications table exists
    IF to_regclass('public.notifications') IS NOT NULL THEN
      BEGIN
        INSERT INTO public.notifications (
          user_id, type, title, body, is_read, created_at
        )
        VALUES (
          v_row.id,
          'subscription_badge_expired',
          'Verified badge removed',
          'Your paid subscription remained unpaid for 30 days past expiry. Renew Basic or Pro to restore your verified badge.',
          false,
          now()
        );
      EXCEPTION WHEN OTHERS THEN
        -- Ignore if notification schema differs on older staging environments
        NULL;
      END;
    END IF;
  END LOOP;

  RETURN v_revoked_count;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.revoke_expired_subscription_badges()
  FROM PUBLIC, anon, authenticated;

-- Safe authenticated self-sync RPC: lets the signed-in user reconcile their own
-- badge state on app open without ever elevating privileges.
CREATE OR REPLACE FUNCTION public.sync_my_subscription_badge()
RETURNS TABLE (
  verified boolean,
  subscription_tier text,
  subscription_status text,
  subscription_expires_at timestamptz,
  badge_revoked_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Authentication required.';
  END IF;

  IF to_regclass('public.profiles') IS NULL THEN
    RETURN;
  END IF;

  -- Downgrade & revoke if 30+ days unpaid past expiry (never upgrades)
  UPDATE public.profiles p
  SET
    subscription_tier = 'free',
    verified = false,
    subscription_status = 'expired',
    badge_revoked_at = COALESCE(p.badge_revoked_at, now()),
    updated_at = now()
  WHERE p.id = v_uid
    AND p.role = 'customer'
    AND (
      lower(COALESCE(p.subscription_tier, 'free')) <> 'free'
      OR COALESCE(p.verified, false) = true
    )
    AND alphajournal_private.is_subscription_badge_expired(
      p.role,
      p.subscription_tier,
      p.subscription_expires_at,
      p.subscription_status,
      now()
    );

  RETURN QUERY
  SELECT
    COALESCE(p.verified, false)::boolean,
    COALESCE(p.subscription_tier, 'free')::text,
    COALESCE(p.subscription_status, 'active')::text,
    p.subscription_expires_at,
    p.badge_revoked_at
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_my_subscription_badge() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_my_subscription_badge() TO authenticated;

COMMIT;

-- ============================================================================
-- Rollback / Remediation Notes (Forward-only migration reference):
--   To disable the 30-day badge expiry trigger without dropping columns:
--     DROP TRIGGER IF EXISTS trg_alphajournal_profiles_subscription_badge_policy ON public.profiles;
--   To remove the discussion author update guard trigger:
--     DROP TRIGGER IF EXISTS trg_alphajournal_discussions_guard_author_update ON public.community_discussions;
--   To drop newly introduced RPCs:
--     DROP FUNCTION IF EXISTS public.create_community_strategy_topic(text, text, text, text, text);
--     DROP FUNCTION IF EXISTS public.set_discussion_status(uuid, text, text);
--     DROP FUNCTION IF EXISTS public.sync_my_subscription_badge();
--   Recommended pg_cron schedule (run as superuser / service_role):
--     SELECT cron.schedule('alphajournal-revoke-expired-badges', '15 3 * * *',
--       $$SELECT alphajournal_private.revoke_expired_subscription_badges();$$);
-- ============================================================================
