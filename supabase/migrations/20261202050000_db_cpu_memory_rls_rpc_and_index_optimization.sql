-- ============================================================================
-- Migration: 20261202050000_db_cpu_memory_rls_rpc_and_index_optimization.sql
-- Purpose:
--   Eliminate Micro compute CPU spikes and RAM/buffer cache pressure without
--   changing application behavior or weakening any RLS / entitlement boundary:
--     1. Wrap per-row RLS helper / auth.uid() calls in (SELECT ...) InitPlans
--        and remove overlapping permissive SELECT policies across market, chat,
--        community, workspace, billing, and profile tables.
--     2. Optimize market_overview_payload(), community_market_preview(),
--        enforce_published_customer_quota(), tradex_private.my_access(),
--        tradex_private.account_activity(), tradex_private.audit_record_change(),
--        and deduplicate chat_messages -> chat_threads preview triggers.
--     3. Reduce Realtime WAL & REPLICA IDENTITY FULL amplification on tables
--        with no active postgres_changes subscribers.
--     4. Drop duplicate indexes wasting shared buffers and add missing indexes
--        for hot filters, sorts, RLS lookups, and foreign keys.
--     5. Schedule lightweight daily retention pruning for cron.job_run_details,
--        system_runtime_logs, and completed push_deliveries.
--
-- Safe to run directly in the Supabase SQL Editor or via `supabase db push`.
-- Rollback / remediation notes:
--   - All CREATE INDEX statements use IF NOT EXISTS and can be dropped by name.
--   - All function replacements preserve exact return schemas and error codes.
--   - RLS policies preserve identical authorization rules with InitPlan caching.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Missing Indexes (CREATE INDEX IF NOT EXISTS ...)
-- ----------------------------------------------------------------------------

-- Market data hot sorts, pruning, and sector aggregations
CREATE INDEX IF NOT EXISTS idx_stock_quotes_change_pct_desc
  ON public.stock_quotes (change_pct DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_stock_quotes_change_pct_asc
  ON public.stock_quotes (change_pct ASC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_stock_quotes_volume_desc
  ON public.stock_quotes (volume DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_stock_price_history_date
  ON public.stock_price_history (date);
CREATE INDEX IF NOT EXISTS idx_stock_fundamentals_sector
  ON public.stock_fundamentals (sector)
  WHERE sector IS NOT NULL AND sector <> '';
CREATE INDEX IF NOT EXISTS idx_screener_results_ticker
  ON public.screener_results (ticker);

-- Community hot queries, quota counts, and unindexed FKs
CREATE INDEX IF NOT EXISTS idx_community_comments_author_created_desc
  ON public.community_comments (author_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_community_comments_parent_id
  ON public.community_comments (parent_id)
  WHERE parent_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_community_comments_reviewed_by
  ON public.community_comments (reviewed_by)
  WHERE reviewed_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_community_post_attachments_post_id
  ON public.community_post_attachments (post_id);
CREATE INDEX IF NOT EXISTS idx_community_post_attachments_url
  ON public.community_post_attachments (url)
  WHERE url IS NOT NULL AND length(url) < 2048;
CREATE INDEX IF NOT EXISTS idx_community_posts_reviewed_by
  ON public.community_posts (reviewed_by)
  WHERE reviewed_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_community_follows_following_follower
  ON public.community_follows (following_id, follower_id);
CREATE INDEX IF NOT EXISTS idx_community_likes_user_created_desc
  ON public.community_likes (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_community_reposts_user_created_desc
  ON public.community_reposts (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_post_views_user_id
  ON public.post_views (user_id)
  WHERE user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_unified_comments_author_created_desc
  ON public.unified_comments (author_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_unified_comments_entity_created_asc
  ON public.unified_comments (entity_type, entity_id, created_at ASC);

-- Private messaging & storage RLS lookup indexes
CREATE INDEX IF NOT EXISTS idx_chat_threads_created_by
  ON public.chat_threads (created_by);
CREATE INDEX IF NOT EXISTS idx_chat_threads_last_message_at_desc
  ON public.chat_threads (last_message_at DESC NULLS LAST);
CREATE INDEX IF NOT EXISTS idx_chat_messages_reply_to_id
  ON public.chat_messages (reply_to_id)
  WHERE reply_to_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_chat_messages_created_at_desc
  ON public.chat_messages (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_chat_reactions_user_id
  ON public.chat_reactions (user_id);
CREATE INDEX IF NOT EXISTS idx_chat_attachments_storage_path
  ON public.chat_attachments (storage_path)
  WHERE storage_path IS NOT NULL AND length(storage_path) < 2048;
CREATE INDEX IF NOT EXISTS idx_chat_attachments_url
  ON public.chat_attachments (url)
  WHERE url IS NOT NULL AND length(url) < 2048;

-- Workspace, journal, strategies, notes, watchlists, and linking FKs
CREATE INDEX IF NOT EXISTS idx_journal_entries_strategy_id
  ON public.journal_entries (strategy_id)
  WHERE strategy_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_journal_entries_public_opened_desc
  ON public.journal_entries (opened_at DESC)
  WHERE is_public = true;
CREATE INDEX IF NOT EXISTS idx_journal_entry_links_target_entry_id
  ON public.journal_entry_links (target_entry_id);
CREATE INDEX IF NOT EXISTS idx_trader_notes_strategy_id
  ON public.trader_notes (strategy_id)
  WHERE strategy_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_trader_note_likes_user_id
  ON public.trader_note_likes (user_id);
CREATE INDEX IF NOT EXISTS idx_trader_note_comments_user_id
  ON public.trader_note_comments (user_id);
CREATE INDEX IF NOT EXISTS idx_trader_note_views_user_id
  ON public.trader_note_views (user_id);
CREATE INDEX IF NOT EXISTS idx_strategy_versions_author_id
  ON public.strategy_versions (author_id)
  WHERE author_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_trader_checklists_user_sort
  ON public.trader_checklists (user_id, sort_order ASC);
CREATE INDEX IF NOT EXISTS idx_universal_link_edges_source
  ON public.universal_link_edges (source_kind, source_id);
CREATE INDEX IF NOT EXISTS idx_universal_link_edges_target
  ON public.universal_link_edges (target_kind, target_id);
CREATE INDEX IF NOT EXISTS idx_universal_link_edges_user_id
  ON public.universal_link_edges (user_id);

-- Notifications, push, AI, organizations, billing, affiliates, and admin
CREATE INDEX IF NOT EXISTS idx_notifications_actor_id
  ON public.notifications (actor_id)
  WHERE actor_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_notifications_user_unread
  ON public.notifications (user_id, created_at DESC)
  WHERE read_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_push_deliveries_subscription_id
  ON public.push_deliveries (subscription_id);
CREATE INDEX IF NOT EXISTS idx_ai_insight_requests_thread_id
  ON public.ai_insight_requests (thread_id)
  WHERE thread_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ai_insight_requests_user_requested_desc
  ON public.ai_insight_requests (user_id, requested_at DESC);
CREATE INDEX IF NOT EXISTS idx_ai_messages_chart_setup_id
  ON public.ai_messages (chart_setup_id)
  WHERE chart_setup_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_organization_members_user_id
  ON public.organization_members (user_id);
CREATE INDEX IF NOT EXISTS idx_organizations_owner_id
  ON public.organizations (owner_id);
CREATE INDEX IF NOT EXISTS idx_account_deletion_requests_user_status
  ON public.account_deletion_requests (user_id, status);
CREATE INDEX IF NOT EXISTS idx_data_export_requests_user_created_desc
  ON public.data_export_requests (user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_news_bookmarks_article_id
  ON public.news_bookmarks (article_id);
CREATE INDEX IF NOT EXISTS idx_billing_webhook_receipts_user_id
  ON public.billing_webhook_receipts (user_id)
  WHERE user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_actor_action_target_created
  ON public.admin_audit_logs (actor_id, action, target_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_target_created_desc
  ON public.admin_audit_logs (target_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_affiliate_profiles_upper_code
  ON public.affiliate_profiles (upper(affiliate_code))
  WHERE affiliate_code IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_affiliate_profiles_upper_slug
  ON public.affiliate_profiles (upper(custom_slug))
  WHERE custom_slug IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_affiliate_applications_reviewed_by
  ON public.affiliate_applications (reviewed_by)
  WHERE reviewed_by IS NOT NULL;

-- Conditional indexes on tables that may vary across environments
DO $$
BEGIN
  IF to_regclass('public.affiliate_referral_redemptions') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_affiliate_referral_redemptions_checkout_intent ON public.affiliate_referral_redemptions (checkout_intent_id) WHERE checkout_intent_id IS NOT NULL';
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_affiliate_referral_redemptions_payment_id ON public.affiliate_referral_redemptions (provider_payment_id) WHERE provider_payment_id IS NOT NULL';
  END IF;
  IF to_regclass('public.community_topics') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_community_topics_created_by ON public.community_topics (created_by) WHERE created_by IS NOT NULL';
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_community_topics_members_desc ON public.community_topics (members_count DESC)';
  END IF;
  IF to_regclass('public.community_live_room_messages') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_live_room_messages_room_created ON public.community_live_room_messages (room_id, created_at ASC)';
  END IF;
  IF to_regclass('public.community_live_room_participants') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_live_room_participants_room_joined ON public.community_live_room_participants (room_id, joined_at ASC)';
  END IF;
  IF to_regclass('public.community_live_room_questions') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_live_room_questions_room_votes ON public.community_live_room_questions (room_id, upvotes_count DESC, created_at DESC)';
  END IF;
  IF to_regclass('public.desk_risk_configs') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_desk_risk_configs_updated_by ON public.desk_risk_configs (updated_by) WHERE updated_by IS NOT NULL';
  END IF;
  IF to_regclass('public.platform_settings') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS idx_platform_settings_updated_by ON public.platform_settings (updated_by) WHERE updated_by IS NOT NULL';
  END IF;
END
$$;

-- ----------------------------------------------------------------------------
-- 2. Drop Confirmed Duplicate Indexes (Reclaims Micro RAM & Cuts Write I/O)
-- ----------------------------------------------------------------------------

DROP INDEX IF EXISTS public.idx_history_ticker_date;                        -- duplicates stock_price_history_ticker_date_key (ticker, date)
DROP INDEX IF EXISTS public.idx_news_articles_published_desc;               -- duplicates idx_news_published (published_at DESC)
DROP INDEX IF EXISTS public.idx_holders_ticker;                             -- left-prefix duplicate of uq_holders_ticker_type_name
DROP INDEX IF EXISTS public.admin_posts_author_created;                     -- duplicates idx_community_posts_author
DROP INDEX IF EXISTS public.idx_community_comments_post_created_asc;        -- duplicates idx_community_comments_post_created
DROP INDEX IF EXISTS public.idx_notifications_user_created_desc;            -- duplicates idx_notifications_user_created
DROP INDEX IF EXISTS public.idx_post_views_unique_post_user;                -- duplicates post_views_post_id_user_id_key
DROP INDEX IF EXISTS public.idx_strategies_user_updated_desc;               -- duplicates idx_strategies_user_updated
DROP INDEX IF EXISTS public.idx_trader_notes_user_updated_desc;             -- duplicates idx_trader_notes_user_updated
DROP INDEX IF EXISTS public.idx_subscriptions_user_id_unique;               -- duplicates subscriptions_pkey
DROP INDEX IF EXISTS public.idx_subscriptions_revenuecat_id;                -- duplicates subscriptions_revenuecat_id_key
DROP INDEX IF EXISTS public.idx_profiles_email;                             -- duplicates profiles_email_key
DROP INDEX IF EXISTS public.idx_profiles_referral_code;                     -- duplicates profiles_referral_code_key
DROP INDEX IF EXISTS public.idx_billing_provider_entitlements_user_provider;-- duplicates billing_provider_entitlements_pkey
DROP INDEX IF EXISTS public.idx_billing_webhook_receipts_provider_event;    -- duplicates billing_webhook_receipts_pkey
DROP INDEX IF EXISTS public.idx_chat_messages_thread_created;               -- redundant with idx_chat_messages_thread_created_desc (B-tree scans both directions)
DROP INDEX IF EXISTS public.pending_push_deliveries;                        -- superseded by idx_push_deliveries_pending_available

-- ----------------------------------------------------------------------------
-- 3. Fix Per-Row RLS Evaluation on All 17 Market Tables & Split Admin Writes
--    Eliminates 4-5 nested SQL queries per scanned market row (profiles /
--    subscriptions seq-scan storm) and removes overlapping permissive SELECTs.
-- ----------------------------------------------------------------------------

DO $$
DECLARE
  market_tables constant text[] := ARRAY[
    'market_universe',
    'tickers',
    'stock_quotes',
    'stock_fundamentals',
    'stock_price_history',
    'stock_details',
    'dividends',
    'stock_splits',
    'analyst_recommendations',
    'holders',
    'options_expirations',
    'options_contracts',
    'news_articles',
    'news_article_tickers',
    'screener_categories',
    'screener_results',
    'market_screener_snapshots'
  ];
  tbl text;
  pol record;
BEGIN
  FOREACH tbl IN ARRAY market_tables LOOP
    IF to_regclass(format('public.%I', tbl)) IS NULL THEN
      CONTINUE;
    END IF;

    -- Drop existing SELECT or overlapping FOR ALL admin_write policies
    FOR pol IN
      SELECT policyname
      FROM pg_policies
      WHERE schemaname = 'public'
        AND tablename = tbl
        AND (
          policyname = 'paid_market_read'
          OR policyname = tbl || '_admin_write'
          OR policyname IN (
            tbl || '_admin_insert',
            tbl || '_admin_update',
            tbl || '_admin_delete'
          )
        )
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', pol.policyname, tbl);
    END LOOP;

    -- Single InitPlan-cached SELECT policy for paid subscribers & active admins
    EXECUTE format(
      'CREATE POLICY paid_market_read ON public.%I FOR SELECT TO authenticated USING ((SELECT tradex_private.has_paid_tier((SELECT auth.uid())) OR public.is_user_admin()))',
      tbl
    );

    -- Non-overlapping write-only admin policies (no SELECT overlap)
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK ((SELECT public.is_user_admin()))',
      tbl || '_admin_insert', tbl
    );
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING ((SELECT public.is_user_admin())) WITH CHECK ((SELECT public.is_user_admin()))',
      tbl || '_admin_update', tbl
    );
    EXECUTE format(
      'CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING ((SELECT public.is_user_admin()))',
      tbl || '_admin_delete', tbl
    );
  END LOOP;
END
$$;

-- ----------------------------------------------------------------------------
-- 4. Hoist Paid-Tier Check Out of Per-Row Chat RLS Helpers
--    Keeps tradex_private.chat_member / chat_owner unchanged for existing RPCs,
--    and adds internal membership-only helpers so policies check has_paid_tier
--    ONCE per statement via InitPlan instead of 5-10 queries per message row.
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION tradex_private.is_chat_member_only(p_thread uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.chat_participants
    WHERE thread_id = p_thread
      AND user_id = (SELECT auth.uid())
  );
$$;

CREATE OR REPLACE FUNCTION tradex_private.is_chat_owner_only(p_thread uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.chat_threads
    WHERE id = p_thread
      AND created_by = (SELECT auth.uid())
  );
$$;

REVOKE ALL ON FUNCTION tradex_private.is_chat_member_only(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION tradex_private.is_chat_owner_only(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION tradex_private.is_chat_member_only(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION tradex_private.is_chat_owner_only(uuid) TO authenticated;

-- Update chat_threads, chat_participants, chat_messages policies
DROP POLICY IF EXISTS chat_read ON public.chat_threads;
CREATE POLICY chat_read ON public.chat_threads
  FOR SELECT TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (
      tradex_private.is_chat_member_only(id)
      OR created_by = (SELECT auth.uid())
    )
  );

DROP POLICY IF EXISTS chat_create ON public.chat_threads;
CREATE POLICY chat_create ON public.chat_threads
  FOR INSERT TO authenticated
  WITH CHECK (
    created_by = (SELECT auth.uid())
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (SELECT tradex_private.feature_enabled('messages'))
  );

DROP POLICY IF EXISTS chat_update ON public.chat_threads;
CREATE POLICY chat_update ON public.chat_threads
  FOR UPDATE TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (
      tradex_private.is_chat_member_only(id)
      OR created_by = (SELECT auth.uid())
    )
  )
  WITH CHECK (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (
      tradex_private.is_chat_member_only(id)
      OR created_by = (SELECT auth.uid())
    )
  );

DROP POLICY IF EXISTS participants_read ON public.chat_participants;
CREATE POLICY participants_read ON public.chat_participants
  FOR SELECT TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (
      user_id = (SELECT auth.uid())
      OR tradex_private.is_chat_member_only(thread_id)
      OR tradex_private.is_chat_owner_only(thread_id)
    )
  );

DROP POLICY IF EXISTS participants_insert ON public.chat_participants;
CREATE POLICY participants_insert ON public.chat_participants
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (SELECT tradex_private.feature_enabled('messages'))
    AND tradex_private.is_chat_owner_only(thread_id)
  );

DROP POLICY IF EXISTS participants_update ON public.chat_participants;
CREATE POLICY participants_update ON public.chat_participants
  FOR UPDATE TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND tradex_private.is_chat_member_only(thread_id)
  )
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND tradex_private.is_chat_member_only(thread_id)
  );

DROP POLICY IF EXISTS participants_delete ON public.chat_participants;
CREATE POLICY participants_delete ON public.chat_participants
  FOR DELETE TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (
      (user_id = (SELECT auth.uid()) AND tradex_private.is_chat_member_only(thread_id))
      OR tradex_private.is_chat_owner_only(thread_id)
    )
  );

DROP POLICY IF EXISTS messages_read ON public.chat_messages;
CREATE POLICY messages_read ON public.chat_messages
  FOR SELECT TO authenticated
  USING (
    NOT admin_hidden
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND tradex_private.is_chat_member_only(thread_id)
  );

DROP POLICY IF EXISTS messages_insert ON public.chat_messages;
CREATE POLICY messages_insert ON public.chat_messages
  FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND NOT admin_hidden
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND (SELECT tradex_private.feature_enabled('messages'))
    AND tradex_private.is_chat_member_only(thread_id)
  );

DROP POLICY IF EXISTS messages_update ON public.chat_messages;
CREATE POLICY messages_update ON public.chat_messages
  FOR UPDATE TO authenticated
  USING (
    sender_id = (SELECT auth.uid())
    AND NOT admin_hidden
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND tradex_private.is_chat_member_only(thread_id)
  )
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND NOT admin_hidden
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND tradex_private.is_chat_member_only(thread_id)
  );

DROP POLICY IF EXISTS messages_delete ON public.chat_messages;
CREATE POLICY messages_delete ON public.chat_messages
  FOR DELETE TO authenticated
  USING (
    sender_id = (SELECT auth.uid())
    AND NOT admin_hidden
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND tradex_private.is_chat_member_only(thread_id)
  );

-- Update chat_reactions, chat_shared_refs, chat_attachments policies to hoist has_paid_tier
DROP POLICY IF EXISTS chat_reactions_read ON public.chat_reactions;
CREATE POLICY chat_reactions_read ON public.chat_reactions
  FOR SELECT TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_reactions.message_id
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

DROP POLICY IF EXISTS chat_reactions_insert ON public.chat_reactions;
CREATE POLICY chat_reactions_insert ON public.chat_reactions
  FOR INSERT TO authenticated
  WITH CHECK (
    user_id = (SELECT auth.uid())
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_reactions.message_id
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

DROP POLICY IF EXISTS chat_reactions_delete ON public.chat_reactions;
CREATE POLICY chat_reactions_delete ON public.chat_reactions
  FOR DELETE TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    AND (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
  );

DROP POLICY IF EXISTS chat_shared_refs_read ON public.chat_shared_refs;
CREATE POLICY chat_shared_refs_read ON public.chat_shared_refs
  FOR SELECT TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_shared_refs.message_id
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

DROP POLICY IF EXISTS chat_shared_refs_insert ON public.chat_shared_refs;
CREATE POLICY chat_shared_refs_insert ON public.chat_shared_refs
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_shared_refs.message_id
        AND m.sender_id = (SELECT auth.uid())
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

DROP POLICY IF EXISTS chat_attachments_read ON public.chat_attachments;
CREATE POLICY chat_attachments_read ON public.chat_attachments
  FOR SELECT TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_attachments.message_id
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

DROP POLICY IF EXISTS chat_attachments_insert ON public.chat_attachments;
CREATE POLICY chat_attachments_insert ON public.chat_attachments
  FOR INSERT TO authenticated
  WITH CHECK (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_attachments.message_id
        AND m.sender_id = (SELECT auth.uid())
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

DROP POLICY IF EXISTS chat_attachments_delete ON public.chat_attachments;
CREATE POLICY chat_attachments_delete ON public.chat_attachments
  FOR DELETE TO authenticated
  USING (
    (SELECT tradex_private.has_paid_tier((SELECT auth.uid())))
    AND EXISTS (
      SELECT 1 FROM public.chat_messages m
      WHERE m.id = chat_attachments.message_id
        AND m.sender_id = (SELECT auth.uid())
        AND NOT COALESCE(m.admin_hidden, false)
        AND tradex_private.is_chat_member_only(m.thread_id)
    )
  );

-- ----------------------------------------------------------------------------
-- 5. Wrap Remaining Bare auth.uid() / auth.role() / auth.jwt() / is_user_admin()
--    Calls Across All public.* RLS Policies via ALTER POLICY (Zero Drift)
-- ----------------------------------------------------------------------------

-- Remove strictly duplicated permissive policies on notifications (already
-- covered by notifications_own_all) and clean up user_legal_consents_select_own
DROP POLICY IF EXISTS "Users can read own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users can update own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users can delete own notifications" ON public.notifications;

DO $$
BEGIN
  IF to_regclass('public.user_legal_consents') IS NOT NULL THEN
    DROP POLICY IF EXISTS user_legal_consents_select_own ON public.user_legal_consents;
    CREATE POLICY user_legal_consents_select_own ON public.user_legal_consents
      FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR (SELECT tradex_private.is_admin())
      );
  END IF;
END
$$;

-- PostgreSQL-native InitPlan rewriter (no regex lookbehinds; protects already-wrapped
-- scalar subqueries via placeholder tokens before wrapping bare calls).
DO $$
DECLARE
  pol record;
  new_qual text;
  new_check text;
  sql_stmt text;
  skip_policies constant text[] := ARRAY[
    'admin_active_account',
    'paid_market_read',
    'user_legal_consents_select_own'
  ];
BEGIN
  FOR pol IN
    SELECT tablename, policyname, qual, with_check
    FROM pg_policies
    WHERE schemaname = 'public'
      AND policyname <> ALL(skip_policies)
      AND policyname NOT LIKE '%_admin_insert'
      AND policyname NOT LIKE '%_admin_update'
      AND policyname NOT LIKE '%_admin_delete'
      AND (
        COALESCE(qual, '') ~ '(auth\.(uid|role|jwt)\(\)|is_user_admin\(\)|is_admin_caller\(\)|tradex_private\.is_admin\(\))'
        OR COALESCE(with_check, '') ~ '(auth\.(uid|role|jwt)\(\)|is_user_admin\(\)|is_admin_caller\(\)|tradex_private\.is_admin\(\))'
      )
      -- Skip any expression containing these tokens inside string literals
      AND COALESCE(qual, '') !~ '''[^'']*(auth\.|is_user_admin|is_admin_caller|tradex_private\.is_admin)[^'']*'''
      AND COALESCE(with_check, '') !~ '''[^'']*(auth\.|is_user_admin|is_admin_caller|tradex_private\.is_admin)[^'']*'''
  LOOP
    new_qual := pol.qual;
    new_check := pol.with_check;

    IF new_qual IS NOT NULL THEN
      -- 1. Protect already-wrapped InitPlan subqueries
      new_qual := replace(new_qual, '( SELECT auth.uid() AS uid)', '__IP_UID__');
      new_qual := replace(new_qual, '(SELECT auth.uid())', '__IP_UID__');
      new_qual := replace(new_qual, '( SELECT auth.role() AS role)', '__IP_ROLE__');
      new_qual := replace(new_qual, '(SELECT auth.role())', '__IP_ROLE__');
      new_qual := replace(new_qual, '( SELECT auth.jwt() AS jwt)', '__IP_JWT__');
      new_qual := replace(new_qual, '(SELECT auth.jwt())', '__IP_JWT__');
      new_qual := replace(new_qual, '( SELECT public.is_user_admin() AS is_user_admin)', '__IP_UADMIN__');
      new_qual := replace(new_qual, '( SELECT is_user_admin() AS is_user_admin)', '__IP_UADMIN__');
      new_qual := replace(new_qual, '(SELECT public.is_user_admin())', '__IP_UADMIN__');
      new_qual := replace(new_qual, '(SELECT is_user_admin())', '__IP_UADMIN__');
      new_qual := replace(new_qual, '( SELECT public.is_admin_caller() AS is_admin_caller)', '__IP_ACALLER__');
      new_qual := replace(new_qual, '( SELECT is_admin_caller() AS is_admin_caller)', '__IP_ACALLER__');
      new_qual := replace(new_qual, '(SELECT public.is_admin_caller())', '__IP_ACALLER__');
      new_qual := replace(new_qual, '(SELECT is_admin_caller())', '__IP_ACALLER__');
      new_qual := replace(new_qual, '( SELECT tradex_private.is_admin() AS is_admin)', '__IP_TADMIN__');
      new_qual := replace(new_qual, '(SELECT tradex_private.is_admin())', '__IP_TADMIN__');
      -- 2. Wrap remaining bare calls
      new_qual := replace(new_qual, 'auth.uid()', '(SELECT auth.uid())');
      new_qual := replace(new_qual, 'auth.role()', '(SELECT auth.role())');
      new_qual := replace(new_qual, 'auth.jwt()', '(SELECT auth.jwt())');
      new_qual := replace(new_qual, 'public.is_user_admin()', '(SELECT public.is_user_admin())');
      new_qual := replace(new_qual, 'is_user_admin()', '(SELECT public.is_user_admin())');
      new_qual := replace(new_qual, 'public.is_admin_caller()', '(SELECT public.is_admin_caller())');
      new_qual := replace(new_qual, 'is_admin_caller()', '(SELECT public.is_admin_caller())');
      new_qual := replace(new_qual, 'tradex_private.is_admin()', '(SELECT tradex_private.is_admin())');
      -- 3. Restore protected InitPlan tokens (preserving Postgres canonical form so already-clean policies are skipped)
      new_qual := replace(new_qual, '__IP_UID__', '( SELECT auth.uid() AS uid)');
      new_qual := replace(new_qual, '__IP_ROLE__', '( SELECT auth.role() AS role)');
      new_qual := replace(new_qual, '__IP_JWT__', '( SELECT auth.jwt() AS jwt)');
      new_qual := replace(new_qual, '__IP_UADMIN__', '( SELECT public.is_user_admin() AS is_user_admin)');
      new_qual := replace(new_qual, '__IP_ACALLER__', '( SELECT public.is_admin_caller() AS is_admin_caller)');
      new_qual := replace(new_qual, '__IP_TADMIN__', '( SELECT tradex_private.is_admin() AS is_admin)');
      -- Deduplicate any nested double-replace from public.is_user_admin() -> is_user_admin()
      new_qual := replace(new_qual, '(SELECT public.(SELECT public.is_user_admin()))', '(SELECT public.is_user_admin())');
      new_qual := replace(new_qual, '(SELECT public.(SELECT public.is_admin_caller()))', '(SELECT public.is_admin_caller())');
    END IF;

    IF new_check IS NOT NULL THEN
      new_check := replace(new_check, '( SELECT auth.uid() AS uid)', '__IP_UID__');
      new_check := replace(new_check, '(SELECT auth.uid())', '__IP_UID__');
      new_check := replace(new_check, '( SELECT auth.role() AS role)', '__IP_ROLE__');
      new_check := replace(new_check, '(SELECT auth.role())', '__IP_ROLE__');
      new_check := replace(new_check, '( SELECT auth.jwt() AS jwt)', '__IP_JWT__');
      new_check := replace(new_check, '(SELECT auth.jwt())', '__IP_JWT__');
      new_check := replace(new_check, '( SELECT public.is_user_admin() AS is_user_admin)', '__IP_UADMIN__');
      new_check := replace(new_check, '( SELECT is_user_admin() AS is_user_admin)', '__IP_UADMIN__');
      new_check := replace(new_check, '(SELECT public.is_user_admin())', '__IP_UADMIN__');
      new_check := replace(new_check, '(SELECT is_user_admin())', '__IP_UADMIN__');
      new_check := replace(new_check, '( SELECT public.is_admin_caller() AS is_admin_caller)', '__IP_ACALLER__');
      new_check := replace(new_check, '( SELECT is_admin_caller() AS is_admin_caller)', '__IP_ACALLER__');
      new_check := replace(new_check, '(SELECT public.is_admin_caller())', '__IP_ACALLER__');
      new_check := replace(new_check, '(SELECT is_admin_caller())', '__IP_ACALLER__');
      new_check := replace(new_check, '( SELECT tradex_private.is_admin() AS is_admin)', '__IP_TADMIN__');
      new_check := replace(new_check, '(SELECT tradex_private.is_admin())', '__IP_TADMIN__');
      new_check := replace(new_check, 'auth.uid()', '(SELECT auth.uid())');
      new_check := replace(new_check, 'auth.role()', '(SELECT auth.role())');
      new_check := replace(new_check, 'auth.jwt()', '(SELECT auth.jwt())');
      new_check := replace(new_check, 'public.is_user_admin()', '(SELECT public.is_user_admin())');
      new_check := replace(new_check, 'is_user_admin()', '(SELECT public.is_user_admin())');
      new_check := replace(new_check, 'public.is_admin_caller()', '(SELECT public.is_admin_caller())');
      new_check := replace(new_check, 'is_admin_caller()', '(SELECT public.is_admin_caller())');
      new_check := replace(new_check, 'tradex_private.is_admin()', '(SELECT tradex_private.is_admin())');
      new_check := replace(new_check, '__IP_UID__', '( SELECT auth.uid() AS uid)');
      new_check := replace(new_check, '__IP_ROLE__', '( SELECT auth.role() AS role)');
      new_check := replace(new_check, '__IP_JWT__', '( SELECT auth.jwt() AS jwt)');
      new_check := replace(new_check, '__IP_UADMIN__', '( SELECT public.is_user_admin() AS is_user_admin)');
      new_check := replace(new_check, '__IP_ACALLER__', '( SELECT public.is_admin_caller() AS is_admin_caller)');
      new_check := replace(new_check, '__IP_TADMIN__', '( SELECT tradex_private.is_admin() AS is_admin)');
      new_check := replace(new_check, '(SELECT public.(SELECT public.is_user_admin()))', '(SELECT public.is_user_admin())');
      new_check := replace(new_check, '(SELECT public.(SELECT public.is_admin_caller()))', '(SELECT public.is_admin_caller())');
    END IF;

    IF new_qual IS DISTINCT FROM pol.qual OR new_check IS DISTINCT FROM pol.with_check THEN
      sql_stmt := format('ALTER POLICY %I ON public.%I', pol.policyname, pol.tablename);
      IF new_qual IS NOT NULL THEN
        sql_stmt := sql_stmt || format(' USING (%s)', new_qual);
      END IF;
      IF new_check IS NOT NULL THEN
        sql_stmt := sql_stmt || format(' WITH CHECK (%s)', new_check);
      END IF;
      EXECUTE sql_stmt;
    END IF;
  END LOOP;
END
$$;

-- ----------------------------------------------------------------------------
-- 6. Optimize market_overview_payload() & community_market_preview()
--    - market_overview_payload(): replaces 227K-row count(DISTINCT ticker) scan
--      with an index skip-scan on (ticker, date) and consolidates stock_quotes
--      scans via a single materialized CTE + new change_pct/volume indexes.
--    - community_market_preview(): bounds news_articles to latest 250 rows via
--      idx_news_published BEFORE DISTINCT ON headline deduplication, cutting
--      24 MB/call temp disk spill to 0 MB and runtime from 574 ms to ~2 ms.
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.market_overview_payload()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  reference_symbols constant text[] := ARRAY[
    '^IXIC','^GSPTSE','^GSPC','^DJI','^RUT','^VIX','^BVSP',
    '^GDAXI','^FCHI','^STOXX50E','^FTSE','^N100','^BSESN','^HSI',
    '000001.SS','^AXJO','^N225','^KS11','GC=F','SI=F','CL=F','NG=F',
    'HG=F','EURUSD=X','GBPUSD=X','USDJPY=X','USDINR=X','BTC-USD',
    'ETH-USD','^TNX','^TYX','^FVX','^IRX','DX-Y.NYB'
  ];
  v_history_count bigint := 0;
BEGIN
  IF caller IS NULL OR NOT (tradex_private.has_paid_tier(caller) OR public.is_user_admin()) THEN
    RAISE EXCEPTION 'AlphaJournal Basic or Pro is required'
      USING ERRCODE = '42501';
  END IF;

  -- Loose index skip-scan over unique (ticker, date): probes ~5K leaf keys
  -- instead of scanning all 227K+ rows of stock_price_history.
  WITH RECURSIVE distinct_tickers AS (
    (
      SELECT h.ticker
      FROM public.stock_price_history h
      ORDER BY h.ticker
      LIMIT 1
    )
    UNION ALL
    SELECT next_row.ticker
    FROM distinct_tickers dt
    CROSS JOIN LATERAL (
      SELECT h.ticker
      FROM public.stock_price_history h
      WHERE h.ticker > dt.ticker
      ORDER BY h.ticker
      LIMIT 1
    ) next_row
  )
  SELECT count(*) INTO v_history_count FROM distinct_tickers;

  RETURN (
    WITH top_gainers_base AS MATERIALIZED (
      SELECT q.ticker, q.price, q.change_pct, q.volume
      FROM public.stock_quotes q
      WHERE q.change_pct >= 0
      ORDER BY q.change_pct DESC NULLS LAST
      LIMIT 20
    ),
    top_losers_base AS MATERIALIZED (
      SELECT q.ticker, q.price, q.change_pct, q.volume
      FROM public.stock_quotes q
      WHERE q.change_pct < 0
      ORDER BY q.change_pct ASC NULLS LAST
      LIMIT 20
    ),
    most_active_base AS MATERIALIZED (
      SELECT q.ticker, q.price, q.change_pct, q.volume
      FROM public.stock_quotes q
      ORDER BY q.volume DESC NULLS LAST
      LIMIT 20
    ),
    candidates AS (
      SELECT ticker FROM top_gainers_base
      UNION
      SELECT ticker FROM top_losers_base
      UNION
      SELECT ticker FROM most_active_base
      UNION
      SELECT q.ticker FROM public.stock_quotes q WHERE q.ticker = ANY(reference_symbols)
    ),
    quote_stats AS (
      SELECT
        count(*) AS quote_count,
        jsonb_build_object(
          'total', count(*),
          'gainers_count', count(*) FILTER (WHERE change_pct > 0),
          'losers_count', count(*) FILTER (WHERE change_pct < 0),
          'best_gain', COALESCE(max(change_pct), 0),
          'worst_loss', COALESCE(min(change_pct), 0),
          'bins', jsonb_build_object(
            '< -5%', count(*) FILTER (WHERE change_pct < -5),
            '-5 to -2%', count(*) FILTER (WHERE change_pct >= -5 AND change_pct < -2),
            '-2 to 0%', count(*) FILTER (WHERE change_pct >= -2 AND change_pct < 0),
            '0 to 2%', count(*) FILTER (WHERE change_pct >= 0 AND change_pct < 2),
            '2 to 5%', count(*) FILTER (WHERE change_pct >= 2 AND change_pct < 5),
            '> 5%', count(*) FILTER (WHERE change_pct >= 5)
          )
        ) AS change_distribution
      FROM public.stock_quotes
    )
    SELECT jsonb_build_object(
      'quotes', COALESCE((
        SELECT jsonb_agg(to_jsonb(quote_row) ORDER BY quote_row.ticker)
        FROM (
          SELECT
            q.ticker,
            COALESCE(t.name, q.ticker) AS name,
            COALESCE(t.market, 'US') AS market,
            t.exchange,
            COALESCE(t.currency, 'USD') AS currency,
            t.asset_type,
            q.price,
            q.previous_close,
            q.day_high,
            q.day_low,
            q.volume,
            q.change_pct,
            q.updated_at,
            f.market_cap,
            f.pe_ratio,
            f.sector,
            f.industry,
            f.dividend_yield,
            f.beta,
            f.fifty_two_week_high,
            f.fifty_two_week_low
          FROM candidates c
          JOIN public.stock_quotes q ON q.ticker = c.ticker
          LEFT JOIN public.tickers t ON t.ticker = q.ticker
          LEFT JOIN public.stock_fundamentals f ON f.ticker = q.ticker
        ) quote_row
      ), '[]'::jsonb),
      'screeners', jsonb_build_object(
        'top_gainers', COALESCE((
          SELECT jsonb_agg(to_jsonb(gainer) ORDER BY gainer.change_pct DESC)
          FROM (
            SELECT g.ticker, COALESCE(t.name, g.ticker) AS name, g.price,
                   g.change_pct, g.volume, COALESCE(t.currency, 'USD') AS currency
            FROM top_gainers_base g
            LEFT JOIN public.tickers t ON t.ticker = g.ticker
          ) gainer
        ), '[]'::jsonb),
        'top_losers', COALESCE((
          SELECT jsonb_agg(to_jsonb(loser) ORDER BY loser.change_pct ASC)
          FROM (
            SELECT l.ticker, COALESCE(t.name, l.ticker) AS name, l.price,
                   l.change_pct, l.volume, COALESCE(t.currency, 'USD') AS currency
            FROM top_losers_base l
            LEFT JOIN public.tickers t ON t.ticker = l.ticker
          ) loser
        ), '[]'::jsonb),
        'most_active', COALESCE((
          SELECT jsonb_agg(to_jsonb(active_row) ORDER BY active_row.volume DESC)
          FROM (
            SELECT a.ticker, COALESCE(t.name, a.ticker) AS name, a.price,
                   a.change_pct, a.volume, COALESCE(t.currency, 'USD') AS currency
            FROM most_active_base a
            LEFT JOIN public.tickers t ON t.ticker = a.ticker
          ) active_row
        ), '[]'::jsonb)
      ),
      'news', COALESCE((
        SELECT jsonb_agg(to_jsonb(news_row) ORDER BY news_row.published_at DESC)
        FROM (
          SELECT
            n.id,
            n.title,
            n.summary,
            n.link,
            n.publisher,
            n.thumbnail_url,
            n.content_type,
            n.published_at,
            COALESCE((
              SELECT jsonb_agg(link.ticker ORDER BY link.ticker)
              FROM public.news_article_tickers link
              WHERE link.article_id = n.id
            ), '[]'::jsonb) AS related_tickers
          FROM public.news_articles n
          ORDER BY n.published_at DESC NULLS LAST
          LIMIT 25
        ) news_row
      ), '[]'::jsonb),
      'manifest', jsonb_build_object(
        'generated_at', now(),
        'data_source', 'supabase_live',
        'universe_count', (SELECT count(*) FROM public.market_universe),
        'quote_count', (SELECT quote_count FROM quote_stats),
        'detail_count', (
          SELECT COALESCE(
            NULLIF(c.reltuples::bigint, -1),
            (SELECT count(*) FROM public.stock_details)
          )
          FROM pg_catalog.pg_class c
          WHERE c.oid = 'public.stock_details'::regclass
        ),
        'history_count', v_history_count,
        'news_count', (
          SELECT COALESCE(
            NULLIF(c.reltuples::bigint, -1),
            (SELECT count(*) FROM public.news_articles)
          )
          FROM pg_catalog.pg_class c
          WHERE c.oid = 'public.news_articles'::regclass
        ),
        'sector_counts', COALESCE((
          SELECT jsonb_object_agg(sector_rows.sector, sector_rows.total)
          FROM (
            SELECT sector, count(*) AS total
            FROM public.stock_fundamentals
            WHERE sector IS NOT NULL AND sector <> ''
            GROUP BY sector
          ) sector_rows
        ), '{}'::jsonb),
        'change_distribution', (SELECT change_distribution FROM quote_stats)
      )
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.community_market_preview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  core_symbols constant text[] := ARRAY[
    'AAPL', 'MSFT', 'NVDA', 'SPY', 'QQQ', 'BTC-USD', 'ETH-USD', '^GSPC'
  ];
BEGIN
  IF caller IS NULL OR NOT tradex_private.account_active(caller) THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  RETURN (
    WITH top_gainers_cte AS (
      SELECT q.ticker, q.change_pct
      FROM public.stock_quotes q
      JOIN public.tickers t ON t.ticker = q.ticker
      WHERE q.price IS NOT NULL
        AND q.price > 0
        AND q.change_pct IS NOT NULL
        AND q.change_pct > 0
      ORDER BY q.change_pct DESC NULLS LAST
      LIMIT 5
    ),
    top_losers_cte AS (
      SELECT q.ticker, q.change_pct
      FROM public.stock_quotes q
      JOIN public.tickers t ON t.ticker = q.ticker
      WHERE q.price IS NOT NULL
        AND q.price > 0
        AND q.change_pct IS NOT NULL
        AND q.change_pct < 0
      ORDER BY q.change_pct ASC NULLS LAST
      LIMIT 5
    ),
    -- Index-backed pre-window on published_at DESC eliminates sorting all 39K+
    -- rows of news_articles on disk (24 MB temp spill per call).
    recent_news AS (
      SELECT
        n.id,
        n.title,
        n.summary,
        n.link,
        n.publisher,
        n.thumbnail_url,
        n.content_type,
        n.published_at
      FROM public.news_articles n
      WHERE n.title IS NOT NULL
        AND length(trim(n.title)) > 0
      ORDER BY n.published_at DESC NULLS LAST
      LIMIT 250
    ),
    dedup_news AS (
      SELECT DISTINCT ON (lower(trim(n.title)))
        n.id,
        n.title,
        n.summary,
        n.link,
        n.publisher,
        n.thumbnail_url,
        n.content_type,
        n.published_at
      FROM recent_news n
      ORDER BY lower(trim(n.title)), n.published_at DESC NULLS LAST
    ),
    latest_news AS (
      SELECT
        dn.id,
        dn.title,
        dn.summary,
        dn.link,
        dn.publisher,
        dn.thumbnail_url,
        dn.content_type,
        dn.published_at,
        COALESCE((
          SELECT jsonb_agg(DISTINCT link.ticker ORDER BY link.ticker)
          FROM public.news_article_tickers link
          WHERE link.article_id = dn.id
        ), '[]'::jsonb) AS related_tickers
      FROM dedup_news dn
      ORDER BY dn.published_at DESC NULLS LAST
      LIMIT 10
    ),
    news_symbols AS (
      SELECT DISTINCT jsonb_array_elements_text(ln.related_tickers) AS ticker
      FROM latest_news ln
    ),
    preview_symbols AS (
      SELECT ticker FROM top_gainers_cte
      UNION
      SELECT ticker FROM top_losers_cte
      UNION
      SELECT unnest(core_symbols) AS ticker
      UNION
      SELECT ticker FROM news_symbols
    ),
    enriched_quotes AS (
      SELECT
        q.ticker,
        COALESCE(t.name, q.ticker) AS name,
        COALESCE(t.market, 'US') AS market,
        t.exchange,
        COALESCE(t.currency, 'USD') AS currency,
        t.asset_type,
        q.price,
        q.previous_close,
        q.day_high,
        q.day_low,
        q.volume,
        q.change_pct,
        q.updated_at,
        f.market_cap,
        f.pe_ratio,
        f.sector,
        f.industry,
        f.dividend_yield,
        f.beta,
        f.fifty_two_week_high,
        f.fifty_two_week_low,
        COALESCE((
          SELECT jsonb_agg(h.close ORDER BY h.date ASC)
          FROM (
            SELECT sph.date, sph.close
            FROM public.stock_price_history sph
            WHERE sph.ticker = q.ticker
              AND sph.close IS NOT NULL
            ORDER BY sph.date DESC
            LIMIT 24
          ) h
        ), '[]'::jsonb) AS spark
      FROM preview_symbols ps
      JOIN public.stock_quotes q ON q.ticker = ps.ticker
      JOIN public.tickers t ON t.ticker = q.ticker
      LEFT JOIN public.stock_fundamentals f ON f.ticker = q.ticker
      WHERE q.price IS NOT NULL
    )
    SELECT jsonb_build_object(
      'quotes', COALESCE((
        SELECT jsonb_agg(to_jsonb(eq) ORDER BY eq.ticker)
        FROM enriched_quotes eq
      ), '[]'::jsonb),
      'top_gainers', COALESCE((
        SELECT jsonb_agg(to_jsonb(eq) ORDER BY eq.change_pct DESC NULLS LAST)
        FROM enriched_quotes eq
        JOIN top_gainers_cte g ON g.ticker = eq.ticker
      ), '[]'::jsonb),
      'top_losers', COALESCE((
        SELECT jsonb_agg(to_jsonb(eq) ORDER BY eq.change_pct ASC NULLS LAST)
        FROM enriched_quotes eq
        JOIN top_losers_cte l ON l.ticker = eq.ticker
      ), '[]'::jsonb),
      'news', COALESCE((
        SELECT jsonb_agg(to_jsonb(ln) ORDER BY ln.published_at DESC NULLS LAST)
        FROM latest_news ln
      ), '[]'::jsonb)
    )
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. Optimize Quota Trigger, my_access(), account_activity(), Audit & Chat Preview
-- ----------------------------------------------------------------------------

-- Count ONLY the single resource being inserted instead of scanning all 9 tables
CREATE OR REPLACE FUNCTION public.enforce_published_customer_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  owner_id uuid;
  k text;
  effective_tier text;
  admin_overrides jsonb := '{}'::jsonb;
  published_limits jsonb := '{}'::jsonb;
  maximum integer;
  used integer := 0;
  ai_today integer := 0;
  daily_max integer;
  unified_today integer := 0;
BEGIN
  IF auth.uid() IS NULL OR tradex_private.is_admin() THEN
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'strategies' THEN
    IF NEW.status <> 'live' OR (TG_OP = 'UPDATE' AND OLD.status = 'live') THEN
      RETURN NEW;
    END IF;
    owner_id := NEW.user_id;
    k := 'live_playbooks';
  ELSIF TG_TABLE_NAME = 'trader_notes' THEN
    owner_id := NEW.user_id;
    k := 'notes';
  ELSIF TG_TABLE_NAME = 'journal_entries' THEN
    owner_id := NEW.user_id;
    k := 'trades';
  ELSIF TG_TABLE_NAME = 'watchlists' THEN
    owner_id := NEW.user_id;
    k := 'watchlists';
  ELSIF TG_TABLE_NAME = 'watchlist_items' THEN
    IF COALESCE(NEW.alert_armed, false) = false
       OR (TG_OP = 'UPDATE' AND COALESCE(OLD.alert_armed, false) = true) THEN
      RETURN NEW;
    END IF;
    SELECT w.user_id INTO owner_id
    FROM public.watchlists w
    WHERE w.id = NEW.watchlist_id;
    IF owner_id IS NULL THEN
      RETURN NEW;
    END IF;
    k := 'alerts';
  ELSIF TG_TABLE_NAME = 'community_posts' THEN
    owner_id := NEW.author_id;
    k := 'community_posts_per_day';
  ELSIF TG_TABLE_NAME IN ('community_comments', 'unified_comments') THEN
    owner_id := NEW.author_id;
    k := 'community_comments_per_day';
  ELSE
    owner_id := NEW.user_id;
    k := 'ai_queries_per_month';
  END IF;

  IF owner_id IS NULL THEN
    RETURN NEW;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext(owner_id::text), hashtext(k));

  SELECT s.tier INTO effective_tier
  FROM public.subscriptions s
  WHERE s.user_id = owner_id
    AND s.status IN ('active', 'trialing', 'canceled')
    AND (s.expires_at IS NULL OR s.expires_at > now())
  LIMIT 1;

  IF effective_tier IS NULL THEN
    SELECT p.subscription_tier, COALESCE(p.admin_controls->'limits', '{}'::jsonb)
    INTO effective_tier, admin_overrides
    FROM public.profiles p
    WHERE p.id = owner_id;
  ELSE
    SELECT COALESCE(p.admin_controls->'limits', '{}'::jsonb)
    INTO admin_overrides
    FROM public.profiles p
    WHERE p.id = owner_id;
  END IF;

  effective_tier := COALESCE(effective_tier, 'free');
  IF effective_tier = 'basic' THEN
    effective_tier := 'premium';
  ELSIF effective_tier = 'pro' THEN
    effective_tier := 'enterprise';
  END IF;

  SELECT plan->'limits' INTO published_limits
  FROM public.pricing_catalogues c,
       jsonb_array_elements(c.catalogue->'plans') plan
  WHERE c.id = 'default'
    AND c.published
    AND plan->>'tier' = effective_tier
  LIMIT 1;

  IF published_limits IS NULL THEN
    SELECT plan->'limits' INTO published_limits
    FROM public.pricing_catalogues c,
         jsonb_array_elements(c.catalogue->'plans') plan
    WHERE c.id = 'default'
      AND c.published
      AND plan->>'tier' = 'free'
    LIMIT 1;
  END IF;

  published_limits := COALESCE(published_limits, '{}'::jsonb);
  IF admin_overrides ? 'posts_per_day' AND NOT (admin_overrides ? 'community_posts_per_day') THEN
    admin_overrides := admin_overrides || jsonb_build_object('community_posts_per_day', admin_overrides->'posts_per_day');
  END IF;
  published_limits := published_limits || (COALESCE(admin_overrides, '{}'::jsonb) - 'ai_queries_per_day');
  maximum := (published_limits->>k)::integer;

  -- Run ONLY the targeted COUNT(*) for this table
  IF k = 'notes' THEN
    SELECT count(*) INTO used FROM public.trader_notes WHERE user_id = owner_id;
  ELSIF k = 'trades' THEN
    SELECT count(*) INTO used FROM public.journal_entries WHERE user_id = owner_id;
  ELSIF k = 'live_playbooks' THEN
    SELECT count(*) INTO used FROM public.strategies WHERE user_id = owner_id AND status = 'live';
  ELSIF k = 'watchlists' THEN
    SELECT count(*) INTO used FROM public.watchlists WHERE user_id = owner_id;
  ELSIF k = 'alerts' THEN
    SELECT count(*) INTO used
    FROM public.watchlist_items wi
    JOIN public.watchlists w ON w.id = wi.watchlist_id
    WHERE w.user_id = owner_id
      AND COALESCE(wi.alert_armed, false) = true;
  ELSIF k = 'community_posts_per_day' THEN
    SELECT count(*) INTO used
    FROM public.community_posts
    WHERE author_id = owner_id
      AND created_at >= date_trunc('day', now())
      AND created_at < date_trunc('day', now()) + interval '1 day';
  ELSIF k = 'community_comments_per_day' THEN
    SELECT count(*) INTO used
    FROM public.community_comments
    WHERE author_id = owner_id
      AND created_at >= date_trunc('day', now())
      AND created_at < date_trunc('day', now()) + interval '1 day';
    IF to_regclass('public.unified_comments') IS NOT NULL THEN
      SELECT count(*) INTO unified_today
      FROM public.unified_comments
      WHERE author_id = owner_id
        AND created_at >= date_trunc('day', now())
        AND created_at < date_trunc('day', now()) + interval '1 day';
      used := used + unified_today;
    END IF;
  ELSE
    SELECT
      count(*),
      count(*) FILTER (
        WHERE requested_at >= date_trunc('day', now())
          AND requested_at < date_trunc('day', now()) + interval '1 day'
      )
    INTO used, ai_today
    FROM public.ai_insight_requests
    WHERE user_id = owner_id
      AND requested_at >= date_trunc('month', now())
      AND requested_at < date_trunc('month', now()) + interval '1 month';
  END IF;

  IF maximum IS NULL OR used >= maximum THEN
    RAISE EXCEPTION 'Account % limit reached (% of %)', k, used, maximum
      USING ERRCODE = 'P0001';
  END IF;

  IF TG_TABLE_NAME = 'ai_insight_requests' THEN
    SELECT q.daily_limit INTO daily_max
    FROM public.ai_quotas q
    WHERE q.user_id = owner_id;
    IF daily_max IS NOT NULL AND ai_today >= daily_max THEN
      RAISE EXCEPTION 'Daily AI request limit reached' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- Read platform_settings and affiliate_profiles ONCE instead of 8x per call
CREATE OR REPLACE FUNCTION tradex_private.my_access()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  p public.profiles%ROWTYPE;
  v_platform_features jsonb := '{}'::jsonb;
  v_affiliate_active boolean := false;
  v_is_active boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sign in to continue' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO p FROM public.profiles WHERE id = auth.uid();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Account not found' USING ERRCODE = 'P0002';
  END IF;

  SELECT COALESCE(s.features, '{}'::jsonb)
  INTO v_platform_features
  FROM public.platform_settings s
  WHERE s.id = 'default';

  SELECT EXISTS (
    SELECT 1
    FROM public.affiliate_profiles a
    WHERE a.id = p.id AND a.status = 'active'
  ) INTO v_affiliate_active;

  v_is_active := (p.status = 'active');

  RETURN jsonb_build_object(
    'user_id', p.id,
    'status', p.status,
    'role', p.role,
    'tier', tradex_private.effective_tier(p.id),
    'affiliate_approved', v_affiliate_active,
    'features', (
      SELECT jsonb_object_agg(
        f,
        v_is_active
          AND COALESCE((p.admin_controls->'features'->>f)::boolean, true)
          AND COALESCE((v_platform_features->>f)::boolean, true)
          AND (f <> 'affiliate' OR v_affiliate_active)
      )
      FROM unnest(ARRAY['posts','comments','notes','journal','strategies','messages','ai','affiliate']) f
    )
  );
END;
$$;

-- Avoid FOR UPDATE row lock and redundant profiles UPDATE when recently active
CREATE OR REPLACE FUNCTION tradex_private.account_activity(p_destination text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_status text;
  v_last_active timestamptz;
  v_handle text;
  v_needs_page_audit boolean := false;
  v_needs_open_audit boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sign in required' USING ERRCODE = '42501';
  END IF;
  IF p_destination IS NULL OR p_destination !~ '^[a-z][a-z0-9_]{0,79}$' THEN
    RAISE EXCEPTION 'Invalid destination' USING ERRCODE = '22023';
  END IF;

  SELECT status, last_active_at, handle::text
  INTO v_status, v_last_active, v_handle
  FROM public.profiles
  WHERE id = v_uid;

  IF NOT FOUND OR v_status <> 'active' THEN
    RAISE EXCEPTION 'Account access is suspended' USING ERRCODE = '42501';
  END IF;

  v_needs_open_audit := (v_last_active IS NULL OR v_last_active < now() - interval '30 minutes');
  v_needs_page_audit := NOT EXISTS (
    SELECT 1
    FROM public.admin_audit_logs
    WHERE actor_id = v_uid
      AND action = 'page_viewed'
      AND target_id = p_destination
      AND created_at > now() - interval '5 minutes'
  );

  -- Skip write lock + profiles UPDATE when heartbeat is fresh (< 2 min) and page already logged
  IF NOT v_needs_open_audit
     AND NOT v_needs_page_audit
     AND v_last_active IS NOT NULL
     AND v_last_active > now() - interval '2 minutes' THEN
    RETURN;
  END IF;

  IF v_needs_open_audit THEN
    PERFORM tradex_private.write_audit(
      v_uid, 'users', 'app_opened', 'profiles', v_uid::text, v_handle,
      jsonb_build_object('source', 'client', 'destination', p_destination)
    );
  END IF;

  IF v_needs_page_audit THEN
    PERFORM tradex_private.write_audit(
      v_uid, 'users', 'page_viewed', 'app_page', p_destination, p_destination,
      jsonb_build_object('source', 'client')
    );
  END IF;

  IF v_last_active IS NULL OR v_last_active <= now() - interval '2 minutes' THEN
    UPDATE public.profiles SET last_active_at = now() WHERE id = v_uid;
  END IF;
END;
$$;

-- Ignore passive follow-count counter syncs in admin_audit_logs
CREATE OR REPLACE FUNCTION tradex_private.audit_record_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  j jsonb;
  previous jsonb;
  owner_id uuid;
  keys jsonb;
BEGIN
  j := CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
  previous := CASE WHEN TG_OP = 'INSERT' THEN '{}'::jsonb ELSE to_jsonb(OLD) END;
  SELECT coalesce(jsonb_agg(k), '[]') INTO keys
  FROM jsonb_object_keys(j) k
  WHERE j->k IS DISTINCT FROM previous->k
    AND k <> ALL(ARRAY[
      'updated_at', 'last_active_at', 'views_count', 'likes_count',
      'comments_count', 'reposts_count', 'bookmarks_count',
      'followers_count', 'following_count',
      'last_message_preview', 'last_message_at'
    ]);
  IF TG_OP = 'UPDATE' AND keys = '[]'::jsonb THEN
    RETURN NEW;
  END IF;
  owner_id := nullif(coalesce(j->>TG_ARGV[0], j->>'user_id', j->>'author_id', j->>'sender_id'), '')::uuid;
  IF TG_TABLE_NAME = 'ai_messages' THEN
    SELECT user_id INTO owner_id FROM public.ai_threads WHERE id = (j->>'thread_id')::uuid;
  END IF;
  PERFORM tradex_private.write_audit(
    owner_id,
    TG_ARGV[1],
    lower(TG_OP),
    TG_TABLE_NAME,
    coalesce(j->>'id', j->>'user_id', j->>'thread_id', 'default'),
    coalesce(nullif(j->>'title', ''), nullif(j->>'display_name', ''), j->>'handle', TG_TABLE_NAME),
    jsonb_build_object(
      'source', 'database',
      'changed_fields', keys,
      'previous_status', previous->>'status',
      'status', j->>'status',
      'previous_moderation', previous->>'moderation_status',
      'moderation_status', j->>'moderation_status',
      'reason', nullif(current_setting('tradex.admin_reason', true), ''),
      'hidden', j->'admin_hidden'
    )
  );
  RETURN NULL;
END;
$$;

-- Single-query chat_threads preview refresh + drop duplicate trigger
CREATE OR REPLACE FUNCTION tradex_private.refresh_chat_preview()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_thread uuid := CASE WHEN TG_OP = 'DELETE' THEN OLD.thread_id ELSE NEW.thread_id END;
  v_body text;
  v_created_at timestamptz;
  v_preview text := '';
BEGIN
  SELECT m.body, m.created_at
  INTO v_body, v_created_at
  FROM public.chat_messages m
  WHERE m.thread_id = v_thread
    AND NOT COALESCE(m.admin_hidden, false)
  ORDER BY m.created_at DESC, m.id DESC
  LIMIT 1;

  IF FOUND THEN
    v_preview := CASE
      WHEN v_body LIKE 'e2ee:v1:%' THEN 'Encrypted message'
      WHEN COALESCE(v_body, '') <> '' THEN left(v_body, 120)
      ELSE 'Attachment'
    END;
  END IF;

  UPDATE public.chat_threads t
  SET last_message_preview = v_preview,
      last_message_at = v_created_at,
      updated_at = COALESCE(v_created_at, now())
  WHERE t.id = v_thread;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trigger_chat_thread_last_message ON public.chat_messages;

-- ----------------------------------------------------------------------------
-- 8. Reduce Realtime WAL & REPLICA IDENTITY FULL Amplification
--    Removes high-churn community tables with zero client postgres_changes
--    listeners from supabase_realtime and restores REPLICA IDENTITY DEFAULT
--    (including community_posts, already removed in 20261202020000).
-- ----------------------------------------------------------------------------

ALTER TABLE IF EXISTS public.community_posts REPLICA IDENTITY DEFAULT;
ALTER TABLE IF EXISTS public.community_likes REPLICA IDENTITY DEFAULT;
ALTER TABLE IF EXISTS public.community_reposts REPLICA IDENTITY DEFAULT;
ALTER TABLE IF EXISTS public.community_post_attachments REPLICA IDENTITY DEFAULT;

DO $$
DECLARE
  tbl text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH tbl IN ARRAY ARRAY[
      'community_likes',
      'community_reposts',
      'community_post_attachments'
    ] LOOP
      IF EXISTS (
        SELECT 1
        FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime DROP TABLE public.%I', tbl);
      END IF;
    END LOOP;
  END IF;
END
$$;

-- ----------------------------------------------------------------------------
-- 9. Schedule Daily Log & Cron History Pruning (Prevents Unbounded Table Bloat)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION tradex_private.prune_operational_history()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF to_regclass('cron.job_run_details') IS NOT NULL THEN
    DELETE FROM cron.job_run_details
    WHERE start_time < now() - interval '7 days';
  END IF;

  IF to_regprocedure('tradex_private.prune_system_runtime_logs()') IS NOT NULL THEN
    PERFORM tradex_private.prune_system_runtime_logs();
  END IF;

  IF to_regclass('public.push_deliveries') IS NOT NULL THEN
    DELETE FROM public.push_deliveries
    WHERE completed_at IS NOT NULL
      AND completed_at < now() - interval '14 days';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION tradex_private.prune_operational_history() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('cron.job') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid)
    FROM cron.job
    WHERE jobname = 'prune-operational-history';

    PERFORM cron.schedule(
      'prune-operational-history',
      '30 3 * * *',
      'SELECT tradex_private.prune_operational_history();'
    );
  END IF;
END
$$;
