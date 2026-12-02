-- Forward-only migration: Incremental delta-sync RPCs, batched post view
-- recording, and composite indexes to slash cold-start egress and server log
-- ingestion across Community, Messages, Markets, and Workspace tables.
--
-- Rollback / remediation notes:
--   DROP FUNCTION IF EXISTS public.community_feed_delta_check(timestamptz, integer);
--   DROP FUNCTION IF EXISTS public.community_posts_counters_sync(uuid[]);
--   DROP FUNCTION IF EXISTS public.increment_post_views_batch(uuid[]);
--   DROP INDEX IF EXISTS public.idx_notifications_user_created_desc;
--   DROP INDEX IF EXISTS public.idx_community_comments_post_created_asc;
--   DROP INDEX IF EXISTS public.idx_journal_entries_user_updated_desc;
--   DROP INDEX IF EXISTS public.idx_trader_notes_user_updated_desc;
--   DROP INDEX IF EXISTS public.idx_strategies_user_updated_desc;
--   DROP INDEX IF EXISTS public.idx_chat_messages_thread_created_desc;
--   DROP INDEX IF EXISTS public.idx_news_articles_published_desc;

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Lightweight delta check for newly published community posts
--    Returns only compact header metadata for posts newer than p_since so the
--    client can surface the "X new posts" pill without re-fetching full bodies,
--    attachments, polls, or comments.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.community_feed_delta_check(
  p_since timestamptz DEFAULT NULL,
  p_limit integer DEFAULT 30
)
RETURNS TABLE (
  id uuid,
  author_id uuid,
  created_at timestamptz,
  author_handle text,
  author_display_name text,
  author_avatar_url text,
  author_role text,
  author_verified boolean,
  author_subscription_tier text
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT
    cp.id,
    cp.author_id,
    cp.created_at,
    p.handle AS author_handle,
    p.display_name AS author_display_name,
    p.avatar_url AS author_avatar_url,
    p.role AS author_role,
    COALESCE(p.verified, false) AS author_verified,
    COALESCE(p.subscription_tier, 'free') AS author_subscription_tier
  FROM public.community_posts cp
  LEFT JOIN public.profiles p ON p.id = cp.author_id
  WHERE cp.is_public = true
    AND cp.moderation_status = 'approved'
    AND (p_since IS NULL OR cp.created_at > p_since)
  ORDER BY cp.created_at DESC
  LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 30), 50));
$$;

REVOKE ALL ON FUNCTION public.community_feed_delta_check(timestamptz, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.community_feed_delta_check(timestamptz, integer) TO authenticated, anon;

-- ---------------------------------------------------------------------------
-- 2. Lightweight engagement-counter sync for already cached community posts
--    Replaces full-feed re-downloads on pull-to-refresh by returning only live
--    counters and status flags for the caller's cached post IDs (max 60).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.community_posts_counters_sync(
  p_post_ids uuid[]
)
RETURNS TABLE (
  id uuid,
  likes_count integer,
  comments_count integer,
  reposts_count integer,
  views_count integer,
  is_pinned boolean,
  is_public boolean,
  moderation_status text,
  updated_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT
    cp.id,
    COALESCE(cp.likes_count, 0) AS likes_count,
    COALESCE(cp.comments_count, 0) AS comments_count,
    COALESCE(cp.reposts_count, 0) AS reposts_count,
    COALESCE(cp.views_count, 0) AS views_count,
    COALESCE(cp.is_pinned, false) AS is_pinned,
    COALESCE(cp.is_public, true) AS is_public,
    COALESCE(cp.moderation_status, 'approved') AS moderation_status,
    cp.updated_at
  FROM public.community_posts cp
  WHERE p_post_ids IS NOT NULL
    AND cardinality(p_post_ids) > 0
    AND cp.id = ANY(p_post_ids[1:60]);
$$;

REVOKE ALL ON FUNCTION public.community_posts_counters_sync(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.community_posts_counters_sync(uuid[]) TO authenticated, anon;

-- ---------------------------------------------------------------------------
-- 3. Batched post view impression recorder
--    Flushes up to 30 distinct post view impressions in a single RPC call
--    instead of 1 RPC per rendered feed card, cutting PostgREST log ingestion
--    and Realtime counter chatter dramatically.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.increment_post_views_batch(
  p_post_ids uuid[]
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid;
  v_is_admin boolean;
  v_recorded_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF p_post_ids IS NULL OR cardinality(p_post_ids) = 0 THEN
    RETURN 0;
  END IF;

  v_user_id := auth.uid();
  IF v_user_id IS NULL OR NOT tradex_private.account_active(v_user_id) THEN
    RETURN 0;
  END IF;

  v_is_admin := public.is_user_admin();

  WITH candidate_ids AS (
    SELECT DISTINCT unnest(p_post_ids[1:30]) AS post_id
  ),
  visible_posts AS (
    SELECT cp.id
    FROM public.community_posts cp
    JOIN candidate_ids c ON c.post_id = cp.id
    WHERE (NOT COALESCE(cp.admin_hidden, false) OR v_is_admin)
      AND (
        (cp.moderation_status = 'approved' AND cp.is_public = true)
        OR cp.author_id = v_user_id
        OR v_is_admin
      )
      AND (
        cp.author_id = v_user_id
        OR v_is_admin
        OR NOT public.are_blocked(v_user_id, cp.author_id)
      )
  ),
  recorded AS (
    INSERT INTO public.post_views (post_id, user_id)
    SELECT vp.id, v_user_id
    FROM visible_posts vp
    ON CONFLICT (post_id, user_id) DO NOTHING
    RETURNING post_id
  )
  SELECT COALESCE(array_agg(post_id), ARRAY[]::uuid[])
    INTO v_recorded_ids
    FROM recorded;

  IF cardinality(v_recorded_ids) > 0 THEN
    PERFORM set_config('tradex.trusted_counter_write', 'on', true);
    UPDATE public.community_posts
       SET views_count = COALESCE(views_count, 0) + 1
     WHERE id = ANY(v_recorded_ids);
    PERFORM set_config('tradex.trusted_counter_write', 'off', true);
  END IF;

  RETURN cardinality(v_recorded_ids);
END;
$$;

REVOKE ALL ON FUNCTION public.increment_post_views_batch(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.increment_post_views_batch(uuid[]) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Composite / ordering indexes for fast incremental delta queries
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.notifications') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_notifications_user_created_desc
      ON public.notifications (user_id, created_at DESC);
  END IF;

  IF to_regclass('public.community_comments') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_community_comments_post_created_asc
      ON public.community_comments (post_id, created_at ASC);
  END IF;

  IF to_regclass('public.journal_entries') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_journal_entries_user_updated_desc
      ON public.journal_entries (user_id, updated_at DESC);
  END IF;

  IF to_regclass('public.trader_notes') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_trader_notes_user_updated_desc
      ON public.trader_notes (user_id, updated_at DESC);
  END IF;

  IF to_regclass('public.strategies') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_strategies_user_updated_desc
      ON public.strategies (user_id, updated_at DESC);
  END IF;

  IF to_regclass('public.chat_messages') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_chat_messages_thread_created_desc
      ON public.chat_messages (thread_id, created_at DESC);
  END IF;

  IF to_regclass('public.news_articles') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_news_articles_published_desc
      ON public.news_articles (published_at DESC);
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';

COMMIT;
