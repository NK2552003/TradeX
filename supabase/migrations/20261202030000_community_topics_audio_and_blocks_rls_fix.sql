-- Forward-only migration:
--   1. Fix PostgREST 42P01 ("relation \"blocks\" does not exist") when
--      community_feed_delta_check / community_posts_counters_sync evaluate
--      existing community_posts RLS policies referencing unqualified blocks.
--   2. Enable audio attachments in public Smart CDN bucket `community-attachments`.
--   3. Add real community topics (`community_posts.topic`, `public.community_topics`,
--      and `public.community_topic_memberships` with owner-aware RLS and live
--      members_count sync trigger).
--
-- Rollback / remediation notes:
--   DROP TRIGGER IF EXISTS trg_sync_community_topic_members_count ON public.community_topic_memberships;
--   DROP FUNCTION IF EXISTS private.sync_community_topic_members_count();
--   DROP TABLE IF EXISTS public.community_topic_memberships;
--   DROP TABLE IF EXISTS public.community_topics;
--   DROP INDEX IF EXISTS public.idx_community_posts_topic_created_desc;
--   ALTER TABLE public.community_posts DROP COLUMN IF EXISTS topic;

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Pin search_path = public, pg_temp on SECURITY INVOKER community read RPCs
--    so RLS policies referencing public.blocks resolve cleanly without 42P01.
-- ---------------------------------------------------------------------------
ALTER FUNCTION public.community_feed_delta_check(timestamptz, integer)
  SET search_path = public, pg_temp;

ALTER FUNCTION public.community_posts_counters_sync(uuid[])
  SET search_path = public, pg_temp;

-- ---------------------------------------------------------------------------
-- 2. Allow audio MIME types on public `community-attachments` Storage bucket
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL THEN
    UPDATE storage.buckets
    SET
      file_size_limit = GREATEST(COALESCE(file_size_limit, 0), 20971520),
      allowed_mime_types = ARRAY[
        'image/png',
        'image/jpeg',
        'image/webp',
        'image/gif',
        'application/pdf',
        'audio/mpeg',
        'audio/mp3',
        'audio/mp4',
        'audio/x-m4a',
        'audio/aac',
        'audio/wav',
        'audio/x-wav',
        'audio/ogg',
        'audio/webm',
        'audio/flac'
      ]
    WHERE id = 'community-attachments';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Community Topics & Real Topic Memberships
-- ---------------------------------------------------------------------------
ALTER TABLE public.community_posts
  ADD COLUMN IF NOT EXISTS topic text;

CREATE INDEX IF NOT EXISTS idx_community_posts_topic_created_desc
  ON public.community_posts (lower(topic), created_at DESC)
  WHERE topic IS NOT NULL
    AND is_public = true
    AND moderation_status = 'approved';

CREATE TABLE IF NOT EXISTS public.community_topics (
  slug text PRIMARY KEY,
  name text NOT NULL,
  emoji text NOT NULL DEFAULT '💬',
  description text NOT NULL DEFAULT '',
  members_count integer NOT NULL DEFAULT 0 CHECK (members_count >= 0),
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.community_topics ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS community_topics_public_read ON public.community_topics;
CREATE POLICY community_topics_public_read
  ON public.community_topics
  FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS community_topics_authenticated_create ON public.community_topics;
CREATE POLICY community_topics_authenticated_create
  ON public.community_topics
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (SELECT auth.uid()) IS NOT NULL
    AND (created_by IS NULL OR created_by = (SELECT auth.uid()))
    AND char_length(btrim(name)) BETWEEN 2 AND 48
    AND char_length(btrim(slug)) BETWEEN 2 AND 64
  );

CREATE TABLE IF NOT EXISTS public.community_topic_memberships (
  topic_slug text NOT NULL REFERENCES public.community_topics(slug) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (topic_slug, user_id)
);

CREATE INDEX IF NOT EXISTS idx_community_topic_memberships_user
  ON public.community_topic_memberships (user_id, created_at DESC);

ALTER TABLE public.community_topic_memberships ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS community_topic_memberships_select ON public.community_topic_memberships;
CREATE POLICY community_topic_memberships_select
  ON public.community_topic_memberships
  FOR SELECT
  TO authenticated
  USING (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS community_topic_memberships_insert ON public.community_topic_memberships;
CREATE POLICY community_topic_memberships_insert
  ON public.community_topic_memberships
  FOR INSERT
  TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS community_topic_memberships_delete ON public.community_topic_memberships;
CREATE POLICY community_topic_memberships_delete
  ON public.community_topic_memberships
  FOR DELETE
  TO authenticated
  USING (user_id = (SELECT auth.uid()));

CREATE SCHEMA IF NOT EXISTS private;

CREATE OR REPLACE FUNCTION private.sync_community_topic_members_count()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.community_topics
    SET members_count = members_count + 1
    WHERE slug = NEW.topic_slug;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE public.community_topics
    SET members_count = GREATEST(0, members_count - 1)
    WHERE slug = OLD.topic_slug;
    RETURN OLD;
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION private.sync_community_topic_members_count() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_sync_community_topic_members_count ON public.community_topic_memberships;
CREATE TRIGGER trg_sync_community_topic_members_count
  AFTER INSERT OR DELETE
  ON public.community_topic_memberships
  FOR EACH ROW
  EXECUTE FUNCTION private.sync_community_topic_members_count();

-- Seed curated AlphaJournal trading topics (idempotent)
INSERT INTO public.community_topics (slug, name, emoji, description)
VALUES
  ('price-action', 'Price Action', '📈', 'Breakouts, market structure, liquidity sweeps, and chart setups.'),
  ('options-fno', 'Options & F&O', '⚡', 'Index options, Greeks, hedging, spreads, and expiry flows.'),
  ('crypto-desk', 'Crypto Desk', '🪙', 'BTC, ETH, on-chain flows, perpetuals, and digital asset setups.'),
  ('macro-fx', 'Macro & FX', '🌍', 'Central banks, yields, commodities, currencies, and global indices.'),
  ('earnings-fundamentals', 'Earnings & Research', '📊', 'Quarterly results, valuation models, sector rotation, and deep dives.'),
  ('quant-algo', 'Quant & Algo', '🤖', 'Systematic strategies, backtests, expectancy, and automation.'),
  ('trading-psychology', 'Trading Psychology', '🧠', 'Discipline, drawdown recovery, journaling habits, and risk mindset.'),
  ('ai-threads', 'AI & Market Tech', '✨', 'AI workflows, Copilot prompts, research tooling, and market data.'),
  ('market-news', 'Market News', '📰', 'Breaking headlines, catalyst summaries, and live session commentary.')
ON CONFLICT (slug) DO NOTHING;

COMMIT;
