-- ============================================================================
-- Migration: 20261203010000_comprehensive_security_hardening.sql
-- Purpose:
--   Forward-only comprehensive database security remediation:
--   C2/H1: Restrict public.profiles PII/DPDP/admin_key columns via column-level
--          grants; add server-side get_my_profile(), verify_my_admin_clearance(),
--          and admin_list_consumer_profiles() RPCs.
--   C3:    Close public.notifications arbitrary cross-user insert & push spam.
--   C4:    Close public.organization_members self-enrollment & read leak.
--   C5:    Drop public.ai_insights unrestricted public read policy.
--   H2:    Expand tradex_private.guard_profile() to prevent non-admin tampering
--          with verified, stats, DPDP DOB, legal consents, email, and referrals.
--   H5:    Fix get_customer_quota_usage() to use tradex_private.effective_tier()
--          and require account_active().
--   H6:    Apply AS RESTRICTIVE admin_active_account policies to newer tables
--          and add account_active() / is_admin() guards to RPCs.
--   H7:    Split unified_comments FOR ALL policy and enforce moderation/blocks.
--   H8:    Prevent rejected posts/comments from auto-reapproving on edit.
--   H9:    Close cross-user privacy/ownership oracles in block/comment helpers.
--   H11:   Pin search_path & revoke PUBLIC/anon on SECURITY DEFINER triggers/RPCs,
--          and enforce post visibility in entity_ticker_links.
--   M2:    Harden avatars, strategy-attachments, and note-attachments storage.
--   M3:    Revoke direct user_device_sessions mutations so revoked sessions
--          cannot un-revoke themselves.
--   M7:    Prevent community_topics members_count spoofing and restrict
--          chat_user_presence visibility to paid co-participants.
--   L3:    Use server-authoritative now() for signup legal consent timestamps
--          in private.provision_profile_for_user() while preserving referral
--          attribution and active-admin checks in affiliate review RPCs.
--
-- Rollback / remediation notes:
--   Every statement is idempotent (`DROP POLICY IF EXISTS`, `CREATE OR REPLACE`).
--   To revert any individual policy, add a subsequent forward-only migration.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ----------------------------------------------------------------------------
-- C2 & H1: Column-level SELECT lockdown on public.profiles + server-side RPCs
-- ----------------------------------------------------------------------------
REVOKE SELECT ON public.profiles FROM PUBLIC, anon, authenticated;

GRANT SELECT (
  id,
  handle,
  display_name,
  avatar_url,
  bio,
  role,
  status,
  verified,
  subscription_tier,
  followers_count,
  following_count,
  posts_count,
  win_rate,
  experience_level,
  trading_style,
  primary_market,
  top_strategy,
  avg_hold_duration,
  risk_mantra,
  location,
  website,
  referral_code,
  public_stats,
  public_journals,
  created_at,
  updated_at
) ON public.profiles TO anon;

GRANT SELECT (
  id,
  handle,
  display_name,
  avatar_url,
  bio,
  role,
  status,
  verified,
  subscription_tier,
  followers_count,
  following_count,
  posts_count,
  win_rate,
  experience_level,
  trading_style,
  primary_market,
  top_strategy,
  avg_hold_duration,
  risk_mantra,
  location,
  website,
  referral_code,
  public_stats,
  public_journals,
  notification_settings,
  created_at,
  updated_at
) ON public.profiles TO authenticated;

-- Owner-only full profile reader (includes caller's own email, DPDP DOB, legal
-- consent timestamps, and referred_by_code, while NEVER exposing admin_key).
CREATE OR REPLACE FUNCTION public.get_my_profile()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_row public.profiles%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row
  FROM public.profiles
  WHERE id = v_uid;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  RETURN to_jsonb(v_row) - 'admin_key' - 'admin_controls';
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_profile() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_profile() TO authenticated;

-- Server-side constant-time admin clearance verification (admin_key is never
-- sent to or compared in client code).
CREATE OR REPLACE FUNCTION public.verify_my_admin_clearance(p_admin_key text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_stored text;
  v_supplied text := btrim(COALESCE(p_admin_key, ''));
  v_stored_digest bytea;
  v_supplied_digest bytea;
BEGIN
  IF v_uid IS NULL OR NOT tradex_private.is_admin() THEN
    RETURN false;
  END IF;
  IF v_supplied = '' THEN
    RETURN false;
  END IF;

  SELECT btrim(COALESCE(p.admin_key, ''))
  INTO v_stored
  FROM public.profiles p
  WHERE p.id = v_uid
    AND p.role = 'user_admin'
    AND p.status = 'active';

  IF v_stored IS NULL OR v_stored = '' THEN
    RETURN false;
  END IF;

  -- Support both hashed (`sha256:<hex>`) and legacy stored keys via equal-length
  -- SHA-256 digest comparison without ever exposing v_stored to the client.
  IF v_stored LIKE 'sha256:%' THEN
    v_stored_digest := decode(substring(v_stored FROM 8), 'hex');
    v_supplied_digest := extensions.digest(v_supplied, 'sha256');
  ELSE
    v_stored_digest := extensions.digest(v_stored, 'sha256');
    v_supplied_digest := extensions.digest(v_supplied, 'sha256');
  END IF;

  RETURN v_stored_digest = v_supplied_digest;
END;
$$;

REVOKE ALL ON FUNCTION public.verify_my_admin_clearance(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_my_admin_clearance(text) TO authenticated;

-- Active-admin-only consumer profile directory (replaces direct table reads of
-- other users' email addresses in AdminConsoleRepository).
CREATE OR REPLACE FUNCTION public.admin_list_consumer_profiles(p_limit integer DEFAULT 200)
RETURNS TABLE (
  id uuid,
  handle text,
  display_name text,
  email text,
  subscription_tier text,
  status text,
  role text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_limit integer := GREATEST(1, LEAST(COALESCE(p_limit, 200), 500));
BEGIN
  IF auth.uid() IS NULL OR NOT tradex_private.is_admin() THEN
    RAISE EXCEPTION 'Active administrator access required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    p.id,
    p.handle::text,
    p.display_name,
    p.email::text,
    p.subscription_tier,
    p.status,
    p.role,
    p.created_at
  FROM public.profiles p
  ORDER BY p.created_at DESC
  LIMIT v_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_consumer_profiles(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_consumer_profiles(integer) TO authenticated;

-- ----------------------------------------------------------------------------
-- H2: Expand tradex_private.guard_profile() against non-admin column tampering
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION tradex_private.guard_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_server_write boolean :=
    current_setting('alphajournal.server_profile_write', true) = 'on'
    OR current_user NOT IN ('authenticated', 'anon');
BEGIN
  IF TG_OP = 'UPDATE'
     AND (NEW.role IS DISTINCT FROM OLD.role OR NEW.status IS DISTINCT FROM OLD.status)
     AND EXISTS (
       SELECT 1 FROM public.account_deletion_requests d
       WHERE d.user_id = OLD.id AND d.status IN ('processing', 'failed')
     ) THEN
    RAISE EXCEPTION 'Finish the deletion job before changing account access'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'UPDATE'
     AND OLD.role = 'user_admin'
     AND auth.uid() = OLD.id
     AND (NEW.role <> OLD.role OR NEW.status <> OLD.status) THEN
    RAISE EXCEPTION 'Administrators cannot remove their own access'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'UPDATE'
     AND auth.uid() IS NOT NULL
     AND NOT v_server_write
     AND NOT tradex_private.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.status IS DISTINCT FROM OLD.status
       OR NEW.subscription_tier IS DISTINCT FROM OLD.subscription_tier
       OR NEW.admin_controls IS DISTINCT FROM OLD.admin_controls
       OR NEW.admin_key IS DISTINCT FROM OLD.admin_key
       OR NEW.verified IS DISTINCT FROM OLD.verified
       OR NEW.email IS DISTINCT FROM OLD.email
       OR NEW.followers_count IS DISTINCT FROM OLD.followers_count
       OR NEW.following_count IS DISTINCT FROM OLD.following_count
       OR NEW.posts_count IS DISTINCT FROM OLD.posts_count
       OR NEW.win_rate IS DISTINCT FROM OLD.win_rate
       OR NEW.date_of_birth IS DISTINCT FROM OLD.date_of_birth
       OR NEW.age_verified_at IS DISTINCT FROM OLD.age_verified_at
       OR NEW.terms_accepted_at IS DISTINCT FROM OLD.terms_accepted_at
       OR NEW.terms_version IS DISTINCT FROM OLD.terms_version
       OR NEW.privacy_policy_accepted_at IS DISTINCT FROM OLD.privacy_policy_accepted_at
       OR NEW.privacy_policy_version IS DISTINCT FROM OLD.privacy_policy_version
       OR NEW.legal_consent_revoked_at IS DISTINCT FROM OLD.legal_consent_revoked_at
       OR NEW.referral_code IS DISTINCT FROM OLD.referral_code
       OR NEW.referred_by_code IS DISTINCT FROM OLD.referred_by_code THEN
      RAISE EXCEPTION 'Protected profile attributes are server managed'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ----------------------------------------------------------------------------
-- C3: Close public.notifications cross-user injection & push spam
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.notifications') IS NOT NULL THEN
    ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "Authenticated users or triggers can insert notifications" ON public.notifications;
    DROP POLICY IF EXISTS notifications_own_all ON public.notifications;
    DROP POLICY IF EXISTS notifications_own_select ON public.notifications;
    DROP POLICY IF EXISTS notifications_own_update ON public.notifications;
    DROP POLICY IF EXISTS notifications_own_delete ON public.notifications;

    REVOKE INSERT ON public.notifications FROM PUBLIC, anon, authenticated;

    CREATE POLICY notifications_own_select ON public.notifications
      FOR SELECT TO authenticated
      USING ((SELECT auth.uid()) = user_id);

    CREATE POLICY notifications_own_update ON public.notifications
      FOR UPDATE TO authenticated
      USING ((SELECT auth.uid()) = user_id)
      WITH CHECK ((SELECT auth.uid()) = user_id);

    CREATE POLICY notifications_own_delete ON public.notifications
      FOR DELETE TO authenticated
      USING ((SELECT auth.uid()) = user_id);
  END IF;
END $$;

CREATE OR REPLACE FUNCTION tradex_private.guard_notification_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') AND NOT tradex_private.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.actor_id IS DISTINCT FROM OLD.actor_id
       OR NEW.type IS DISTINCT FROM OLD.type
       OR NEW.category IS DISTINCT FROM OLD.category
       OR NEW.title IS DISTINCT FROM OLD.title
       OR NEW.body IS DISTINCT FROM OLD.body
       OR NEW.data IS DISTINCT FROM OLD.data
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Notifications can only be marked read or deleted'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION tradex_private.guard_notification_update() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF to_regclass('public.notifications') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_guard_notification_update ON public.notifications;
    CREATE TRIGGER trg_guard_notification_update
      BEFORE UPDATE ON public.notifications
      FOR EACH ROW
      EXECUTE FUNCTION tradex_private.guard_notification_update();
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- C4: Close organizations / organization_members self-enrollment & read leak
-- ----------------------------------------------------------------------------
-- SECURITY DEFINER helpers break cross-table / self-referential RLS recursion
-- between public.organizations and public.organization_members.
CREATE OR REPLACE FUNCTION tradex_private.is_org_owner(p_org_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.organizations o
    WHERE o.id = p_org_id
      AND o.owner_id = p_user_id
  );
$$;

CREATE OR REPLACE FUNCTION tradex_private.is_org_member(p_org_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.organization_members m
    WHERE m.organization_id = p_org_id
      AND m.user_id = p_user_id
      AND m.status = 'active'
  );
$$;

REVOKE ALL ON FUNCTION tradex_private.is_org_owner(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION tradex_private.is_org_owner(uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION tradex_private.is_org_member(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION tradex_private.is_org_member(uuid, uuid) TO authenticated;

DO $$
BEGIN
  IF to_regclass('public.organizations') IS NOT NULL THEN
    ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS organizations_read ON public.organizations;
    CREATE POLICY organizations_read ON public.organizations
      FOR SELECT TO authenticated
      USING (
        tradex_private.is_admin()
        OR owner_id = (SELECT auth.uid())
        OR tradex_private.is_org_member(id, (SELECT auth.uid()))
      );
  END IF;

  IF to_regclass('public.organization_members') IS NOT NULL THEN
    ALTER TABLE public.organization_members ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS organization_members_read ON public.organization_members;
    DROP POLICY IF EXISTS organization_members_admin_write ON public.organization_members;
    DROP POLICY IF EXISTS organization_members_insert ON public.organization_members;
    DROP POLICY IF EXISTS organization_members_update ON public.organization_members;
    DROP POLICY IF EXISTS organization_members_delete ON public.organization_members;

    CREATE POLICY organization_members_read ON public.organization_members
      FOR SELECT TO authenticated
      USING (
        tradex_private.is_admin()
        OR user_id = (SELECT auth.uid())
        OR tradex_private.is_org_owner(organization_id, (SELECT auth.uid()))
        OR tradex_private.is_org_member(organization_id, (SELECT auth.uid()))
      );

    CREATE POLICY organization_members_insert ON public.organization_members
      FOR INSERT TO authenticated
      WITH CHECK (
        tradex_private.is_admin()
        OR tradex_private.is_org_owner(organization_id, (SELECT auth.uid()))
      );

    CREATE POLICY organization_members_update ON public.organization_members
      FOR UPDATE TO authenticated
      USING (
        tradex_private.is_admin()
        OR tradex_private.is_org_owner(organization_id, (SELECT auth.uid()))
      )
      WITH CHECK (
        tradex_private.is_admin()
        OR tradex_private.is_org_owner(organization_id, (SELECT auth.uid()))
      );

    -- Members may voluntarily leave an organization; admins/owners may remove members.
    CREATE POLICY organization_members_delete ON public.organization_members
      FOR DELETE TO authenticated
      USING (
        tradex_private.is_admin()
        OR user_id = (SELECT auth.uid())
        OR tradex_private.is_org_owner(organization_id, (SELECT auth.uid()))
      );
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- C5: Drop public read exposure on public.ai_insights
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.ai_insights') IS NOT NULL THEN
    ALTER TABLE public.ai_insights ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS ai_insights_public_read ON public.ai_insights;
    DROP POLICY IF EXISTS ai_insights_own_select ON public.ai_insights;
    CREATE POLICY ai_insights_own_select ON public.ai_insights
      FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR tradex_private.is_admin()
      );
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- H5: Fix get_customer_quota_usage() to use effective_tier() & account_active()
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_customer_quota_usage(target_user_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  actor_id uuid := auth.uid();
  effective_user_id uuid := COALESCE(target_user_id, auth.uid());
  effective_tier text := 'free';
  published_limits jsonb;
  admin_overrides jsonb := '{}'::jsonb;
  note_count integer := 0;
  trade_count integer := 0;
  playbook_count integer := 0;
  ai_month_count integer := 0;
  ai_day_count integer := 0;
  watchlist_count integer := 0;
  alert_count integer := 0;
  posts_today_count integer := 0;
  comments_today_count integer := 0;
  unified_comments_today integer := 0;
BEGIN
  IF actor_id IS NULL OR effective_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF effective_user_id <> actor_id AND NOT tradex_private.is_admin() THEN
    RAISE EXCEPTION 'Quota access denied' USING ERRCODE = '42501';
  END IF;
  IF NOT tradex_private.account_active(actor_id) THEN
    RAISE EXCEPTION 'Account access is suspended' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = effective_user_id) THEN
    RAISE EXCEPTION 'Account not found' USING ERRCODE = 'P0002';
  END IF;

  -- Authoritative server-side tier resolution (never keeps expired paid tiers).
  effective_tier := COALESCE(tradex_private.effective_tier(effective_user_id), 'free');
  IF effective_tier = 'basic' THEN
    effective_tier := 'premium';
  ELSIF effective_tier = 'pro' THEN
    effective_tier := 'enterprise';
  END IF;

  SELECT COALESCE(p.admin_controls->'limits', '{}'::jsonb)
  INTO admin_overrides
  FROM public.profiles p
  WHERE p.id = effective_user_id;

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

  SELECT count(*) INTO note_count
  FROM public.trader_notes
  WHERE user_id = effective_user_id;

  SELECT count(*) INTO trade_count
  FROM public.journal_entries
  WHERE user_id = effective_user_id;

  SELECT count(*) INTO playbook_count
  FROM public.strategies
  WHERE user_id = effective_user_id
    AND status = 'live';

  SELECT count(*) INTO ai_month_count
  FROM public.ai_insight_requests
  WHERE user_id = effective_user_id
    AND requested_at >= date_trunc('month', now())
    AND requested_at < date_trunc('month', now()) + interval '1 month';

  SELECT count(*) INTO ai_day_count
  FROM public.ai_insight_requests
  WHERE user_id = effective_user_id
    AND requested_at >= date_trunc('day', now())
    AND requested_at < date_trunc('day', now()) + interval '1 day';

  IF to_regclass('public.watchlists') IS NOT NULL THEN
    SELECT count(*) INTO watchlist_count
    FROM public.watchlists
    WHERE user_id = effective_user_id;
  END IF;

  IF to_regclass('public.watchlist_items') IS NOT NULL AND to_regclass('public.watchlists') IS NOT NULL THEN
    SELECT count(*) INTO alert_count
    FROM public.watchlist_items wi
    JOIN public.watchlists w ON w.id = wi.watchlist_id
    WHERE w.user_id = effective_user_id
      AND COALESCE(wi.alert_armed, false) = true;
  END IF;

  IF to_regclass('public.community_posts') IS NOT NULL THEN
    SELECT count(*) INTO posts_today_count
    FROM public.community_posts
    WHERE author_id = effective_user_id
      AND created_at >= date_trunc('day', now())
      AND created_at < date_trunc('day', now()) + interval '1 day';
  END IF;

  IF to_regclass('public.community_comments') IS NOT NULL THEN
    SELECT count(*) INTO comments_today_count
    FROM public.community_comments
    WHERE author_id = effective_user_id
      AND created_at >= date_trunc('day', now())
      AND created_at < date_trunc('day', now()) + interval '1 day';
  END IF;

  IF to_regclass('public.unified_comments') IS NOT NULL THEN
    SELECT count(*) INTO unified_comments_today
    FROM public.unified_comments
    WHERE author_id = effective_user_id
      AND created_at >= date_trunc('day', now())
      AND created_at < date_trunc('day', now()) + interval '1 day';
    comments_today_count := comments_today_count + unified_comments_today;
  END IF;

  RETURN jsonb_build_object(
    'user_id', effective_user_id,
    'tier', effective_tier,
    'limits', published_limits,
    'notes_used', note_count,
    'trades_used', trade_count,
    'live_playbooks_used', playbook_count,
    'ai_queries_used', ai_month_count,
    'ai_queries_today', ai_day_count,
    'watchlists_used', watchlist_count,
    'alerts_used', alert_count,
    'community_posts_today', posts_today_count,
    'community_comments_today', comments_today_count,
    'window_started_at', date_trunc('month', now()),
    'day_started_at', date_trunc('day', now())
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_customer_quota_usage(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_customer_quota_usage(uuid) TO authenticated;

-- ----------------------------------------------------------------------------
-- H6: Apply AS RESTRICTIVE admin_active_account policies to newer tables + RPCs
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_table text;
  v_tables text[] := ARRAY[
    'copilot_workspaces',
    'message_public_keys',
    'message_identities',
    'push_subscriptions',
    'user_device_sessions',
    'user_app_preferences',
    'affiliate_referral_redemptions',
    'user_legal_consents',
    'community_topics',
    'community_topic_memberships',
    'desk_risk_configs',
    'billing_checkout_intents',
    'invoices'
  ];
BEGIN
  FOREACH v_table IN ARRAY v_tables LOOP
    IF to_regclass('public.' || v_table) IS NOT NULL THEN
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_table);
      EXECUTE format('DROP POLICY IF EXISTS admin_active_account ON public.%I', v_table);
      EXECUTE format(
        'CREATE POLICY admin_active_account ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (tradex_private.account_active((SELECT auth.uid()))) WITH CHECK (tradex_private.account_active((SELECT auth.uid())))',
        v_table
      );
    END IF;
  END LOOP;
END $$;

-- Guard reset_own_message_identity with account_active()
CREATE OR REPLACE FUNCTION public.reset_own_message_identity(
  p_public_key text,
  p_signing_key text,
  p_salt text,
  p_backup jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
BEGIN
  IF v_uid IS NULL OR NOT tradex_private.account_active(v_uid) THEN
    RAISE EXCEPTION 'Active authenticated account required'
      USING ERRCODE = '42501';
  END IF;

  IF p_public_key IS NULL OR length(p_public_key) <> 44 THEN
    RAISE EXCEPTION 'Invalid public_key length' USING ERRCODE = '22023';
  END IF;
  IF p_signing_key IS NULL OR length(p_signing_key) <> 44 THEN
    RAISE EXCEPTION 'Invalid signing_key length' USING ERRCODE = '22023';
  END IF;
  IF p_salt IS NULL OR length(trim(p_salt)) = 0 THEN
    RAISE EXCEPTION 'Invalid salt' USING ERRCODE = '22023';
  END IF;
  IF p_backup IS NULL
     OR jsonb_typeof(p_backup) <> 'object'
     OR COALESCE(length(p_backup->>'n'), 0) = 0
     OR COALESCE(length(p_backup->>'c'), 0) = 0
     OR COALESCE(length(p_backup->>'t'), 0) = 0 THEN
    RAISE EXCEPTION 'Invalid encrypted backup envelope' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (SELECT 1 FROM public.message_identities WHERE user_id = v_uid) THEN
    PERFORM set_config('alphajournal.allow_identity_reset', 'on', true);
    BEGIN
      UPDATE public.message_identities
      SET
        public_key = p_public_key,
        signing_key = p_signing_key,
        salt = p_salt,
        backup = p_backup,
        created_at = v_now
      WHERE user_id = v_uid;
    EXCEPTION WHEN OTHERS THEN
      PERFORM set_config('alphajournal.allow_identity_reset', 'off', true);
      RAISE;
    END;
    PERFORM set_config('alphajournal.allow_identity_reset', 'off', true);

    INSERT INTO public.message_public_keys (user_id, public_key, signing_key)
    VALUES (v_uid, p_public_key, p_signing_key)
    ON CONFLICT (user_id) DO UPDATE
      SET public_key = EXCLUDED.public_key,
          signing_key = EXCLUDED.signing_key;
  ELSE
    DELETE FROM public.message_public_keys WHERE user_id = v_uid;
    INSERT INTO public.message_identities (
      user_id, public_key, signing_key, salt, backup, created_at
    ) VALUES (
      v_uid, p_public_key, p_signing_key, p_salt, p_backup, v_now
    );
  END IF;

  IF to_regclass('public.copilot_workspaces') IS NOT NULL THEN
    DELETE FROM public.copilot_workspaces WHERE user_id = v_uid;
  END IF;

  RETURN jsonb_build_object('user_id', v_uid, 'reset_at', v_now);
END;
$$;

REVOKE ALL ON FUNCTION public.reset_own_message_identity(text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reset_own_message_identity(text, text, text, jsonb) TO authenticated;

-- Guard record_legal_consent and complete_legal_onboarding against suspended /
-- pending-deletion accounts clearing legal_consent_revoked_at or mutating DOB.
CREATE OR REPLACE FUNCTION public.record_legal_consent(
  p_terms_version text DEFAULT 'Rev 2026.2-INR (2026-11-21)',
  p_privacy_version text DEFAULT 'DPDP-2023-v2 (2026-11-22)',
  p_source text DEFAULT 'signup'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_terms_ver text := COALESCE(NULLIF(trim(p_terms_version), ''), 'Rev 2026.2-INR (2026-11-21)');
  v_privacy_ver text := COALESCE(NULLIF(trim(p_privacy_version), ''), 'DPDP-2023-v2 (2026-11-22)');
  v_source text := COALESCE(NULLIF(trim(p_source), ''), 'signup');
BEGIN
  IF v_uid IS NULL OR NOT tradex_private.account_active(v_uid) THEN
    RAISE EXCEPTION 'Active authenticated account required' USING ERRCODE = '42501';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_uid AND legal_consent_revoked_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Consent revocation is already in effect for this account' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid AND consent_type = 'terms_of_service'
      AND document_version = v_terms_ver AND status = 'accepted'
  ) THEN
    INSERT INTO public.user_legal_consents (
      user_id, consent_type, document_version, legal_framework, status, consent_source, accepted_at
    ) VALUES (
      v_uid, 'terms_of_service', v_terms_ver, 'DPDP_ACT_2023', 'accepted', v_source, v_now
    );
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid AND consent_type = 'privacy_policy'
      AND document_version = v_privacy_ver AND status = 'accepted'
  ) THEN
    INSERT INTO public.user_legal_consents (
      user_id, consent_type, document_version, legal_framework, status, consent_source, accepted_at
    ) VALUES (
      v_uid, 'privacy_policy', v_privacy_ver, 'DPDP_ACT_2023', 'accepted', v_source, v_now
    );
  END IF;

  PERFORM set_config('alphajournal.server_profile_write', 'on', true);
  UPDATE public.profiles
  SET
    terms_accepted_at = COALESCE(terms_accepted_at, v_now),
    terms_version = v_terms_ver,
    privacy_policy_accepted_at = COALESCE(privacy_policy_accepted_at, v_now),
    privacy_policy_version = v_privacy_ver,
    updated_at = v_now
  WHERE id = v_uid;

  RETURN jsonb_build_object(
    'user_id', v_uid,
    'terms_accepted_at', v_now,
    'terms_version', v_terms_ver,
    'privacy_policy_accepted_at', v_now,
    'privacy_policy_version', v_privacy_ver,
    'legal_framework', 'DPDP_ACT_2023'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.record_legal_consent(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_legal_consent(text, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.complete_legal_onboarding(
  p_date_of_birth date,
  p_terms_version text DEFAULT 'Rev 2026.2-INR (2026-11-21)'::text,
  p_privacy_version text DEFAULT 'DPDP-2023-v2 (2026-11-22)'::text,
  p_source text DEFAULT 'oauth_signup'::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_terms_ver text := COALESCE(NULLIF(trim(p_terms_version), ''), 'Rev 2026.2-INR (2026-11-21)');
  v_privacy_ver text := COALESCE(NULLIF(trim(p_privacy_version), ''), 'DPDP-2023-v2 (2026-11-22)');
  v_source text := COALESCE(NULLIF(trim(p_source), ''), 'oauth_signup');
BEGIN
  IF v_uid IS NULL OR NOT tradex_private.account_active(v_uid) THEN
    RAISE EXCEPTION 'Active authenticated account required' USING ERRCODE = '42501';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = v_uid AND legal_consent_revoked_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Consent revocation is already in effect for this account' USING ERRCODE = '42501';
  END IF;

  IF p_date_of_birth IS NULL
     OR p_date_of_birth > (current_date - interval '18 years')::date
     OR p_date_of_birth < date '1900-01-01' THEN
    RAISE EXCEPTION 'You must be at least 18 years old to use AlphaJournal under the DPDP Act, 2023 and Indian Contract Act, 1872'
      USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid AND consent_type = 'terms_of_service'
      AND document_version = v_terms_ver AND status = 'accepted'
  ) THEN
    INSERT INTO public.user_legal_consents (
      user_id, consent_type, document_version, legal_framework, status,
      consent_source, accepted_at, date_of_birth
    ) VALUES (
      v_uid, 'terms_of_service', v_terms_ver, 'DPDP_ACT_2023', 'accepted',
      v_source, v_now, p_date_of_birth
    );
  ELSE
    UPDATE public.user_legal_consents
    SET date_of_birth = p_date_of_birth, updated_at = v_now
    WHERE user_id = v_uid AND consent_type = 'terms_of_service'
      AND document_version = v_terms_ver AND status = 'accepted'
      AND date_of_birth IS NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid AND consent_type = 'privacy_policy'
      AND document_version = v_privacy_ver AND status = 'accepted'
  ) THEN
    INSERT INTO public.user_legal_consents (
      user_id, consent_type, document_version, legal_framework, status,
      consent_source, accepted_at, date_of_birth
    ) VALUES (
      v_uid, 'privacy_policy', v_privacy_ver, 'DPDP_ACT_2023', 'accepted',
      v_source, v_now, p_date_of_birth
    );
  ELSE
    UPDATE public.user_legal_consents
    SET date_of_birth = p_date_of_birth, updated_at = v_now
    WHERE user_id = v_uid AND consent_type = 'privacy_policy'
      AND document_version = v_privacy_ver AND status = 'accepted'
      AND date_of_birth IS NULL;
  END IF;

  PERFORM set_config('alphajournal.server_profile_write', 'on', true);
  UPDATE public.profiles
  SET
    date_of_birth = COALESCE(date_of_birth, p_date_of_birth),
    age_verified_at = COALESCE(age_verified_at, v_now),
    terms_accepted_at = COALESCE(terms_accepted_at, v_now),
    terms_version = v_terms_ver,
    privacy_policy_accepted_at = COALESCE(privacy_policy_accepted_at, v_now),
    privacy_policy_version = v_privacy_ver,
    updated_at = v_now
  WHERE id = v_uid;

  RETURN jsonb_build_object(
    'user_id', v_uid,
    'date_of_birth', to_char(p_date_of_birth, 'YYYY-MM-DD'),
    'age_verified_at', v_now,
    'terms_accepted_at', v_now,
    'terms_version', v_terms_ver,
    'privacy_policy_accepted_at', v_now,
    'privacy_policy_version', v_privacy_ver,
    'legal_framework', 'DPDP_ACT_2023'
  );
END $function$;

REVOKE ALL ON FUNCTION public.complete_legal_onboarding(date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_legal_onboarding(date, text, text, text) TO authenticated;

-- ----------------------------------------------------------------------------
-- H7: Split unified_comments FOR ALL policy and enforce moderation/blocks
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.unified_comments') IS NOT NULL THEN
    ALTER TABLE public.unified_comments ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS unified_comments_manage ON public.unified_comments;
    DROP POLICY IF EXISTS unified_comments_select ON public.unified_comments;
    DROP POLICY IF EXISTS unified_comments_insert ON public.unified_comments;
    DROP POLICY IF EXISTS unified_comments_update ON public.unified_comments;
    DROP POLICY IF EXISTS unified_comments_delete ON public.unified_comments;

    CREATE POLICY unified_comments_select ON public.unified_comments
      FOR SELECT TO authenticated
      USING (
        tradex_private.is_admin()
        OR author_id = (SELECT auth.uid())
        OR (
          NOT public.are_blocked((SELECT auth.uid()), author_id)
          AND (
            (entity_type = 'community_post' AND EXISTS (
              SELECT 1 FROM public.community_posts p
              WHERE p.id::text = unified_comments.entity_id
                AND (
                  p.author_id = (SELECT auth.uid())
                  OR (
                    p.is_public = true
                    AND NOT COALESCE(p.admin_hidden, false)
                    AND COALESCE(p.moderation_status, 'approved') = 'approved'
                    AND NOT public.are_blocked((SELECT auth.uid()), p.author_id)
                  )
                )
            ))
            OR (entity_type = 'note' AND EXISTS (
              SELECT 1 FROM public.trader_notes n
              WHERE n.id::text = unified_comments.entity_id
                AND (
                  n.user_id = (SELECT auth.uid())
                  OR (
                    n.is_public = true
                    AND NOT COALESCE(n.admin_hidden, false)
                    AND NOT public.are_blocked((SELECT auth.uid()), n.user_id)
                  )
                )
            ))
            OR (entity_type = 'strategy' AND EXISTS (
              SELECT 1 FROM public.strategies s
              WHERE s.id::text = unified_comments.entity_id
                AND (
                  s.user_id = (SELECT auth.uid())
                  OR (
                    s.visibility = 'public'
                    AND NOT COALESCE(s.admin_hidden, false)
                    AND NOT public.are_blocked((SELECT auth.uid()), s.user_id)
                  )
                )
            ))
            OR (entity_type = 'journal' AND EXISTS (
              SELECT 1 FROM public.journal_entries j
              JOIN public.profiles pr ON pr.id = j.user_id
              WHERE j.id::text = unified_comments.entity_id
                AND (
                  j.user_id = (SELECT auth.uid())
                  OR (
                    COALESCE(pr.public_journals, false) = true
                    AND NOT public.are_blocked((SELECT auth.uid()), j.user_id)
                  )
                )
            ))
          )
        )
      );

    CREATE POLICY unified_comments_insert ON public.unified_comments
      FOR INSERT TO authenticated
      WITH CHECK (
        author_id = (SELECT auth.uid())
        AND (
          (entity_type = 'community_post' AND EXISTS (
            SELECT 1 FROM public.community_posts p
            WHERE p.id::text = unified_comments.entity_id
              AND (
                p.author_id = (SELECT auth.uid())
                OR (
                  p.is_public = true
                  AND NOT COALESCE(p.admin_hidden, false)
                  AND COALESCE(p.moderation_status, 'approved') = 'approved'
                  AND NOT public.are_blocked((SELECT auth.uid()), p.author_id)
                )
              )
          ))
          OR (entity_type = 'note' AND EXISTS (
            SELECT 1 FROM public.trader_notes n
            WHERE n.id::text = unified_comments.entity_id
              AND (
                n.user_id = (SELECT auth.uid())
                OR (
                  n.is_public = true
                  AND NOT COALESCE(n.admin_hidden, false)
                  AND NOT public.are_blocked((SELECT auth.uid()), n.user_id)
                )
              )
          ))
          OR (entity_type = 'strategy' AND EXISTS (
            SELECT 1 FROM public.strategies s
            WHERE s.id::text = unified_comments.entity_id
              AND (
                s.user_id = (SELECT auth.uid())
                OR (
                  s.visibility = 'public'
                  AND NOT COALESCE(s.admin_hidden, false)
                  AND NOT public.are_blocked((SELECT auth.uid()), s.user_id)
                )
              )
          ))
          OR (entity_type = 'journal' AND EXISTS (
            SELECT 1 FROM public.journal_entries j
            JOIN public.profiles pr ON pr.id = j.user_id
            WHERE j.id::text = unified_comments.entity_id
              AND (
                j.user_id = (SELECT auth.uid())
                OR (
                  COALESCE(pr.public_journals, false) = true
                  AND NOT public.are_blocked((SELECT auth.uid()), j.user_id)
                )
              )
          ))
        )
      );

    CREATE POLICY unified_comments_update ON public.unified_comments
      FOR UPDATE TO authenticated
      USING (author_id = (SELECT auth.uid()))
      WITH CHECK (author_id = (SELECT auth.uid()));

    CREATE POLICY unified_comments_delete ON public.unified_comments
      FOR DELETE TO authenticated
      USING (author_id = (SELECT auth.uid()) OR tradex_private.is_admin());
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- H8: Prevent rejected community posts/comments from auto-reapproving on edit
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auto_approve_community_content()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'UPDATE'
     AND OLD.moderation_status = 'rejected'
     AND NOT tradex_private.is_admin() THEN
    NEW.moderation_status := 'rejected';
    RETURN NEW;
  END IF;

  IF NEW.moderation_status IS NULL OR NEW.moderation_status = 'pending' THEN
    NEW.moderation_status := 'approved';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.auto_approve_community_content() FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- H9: Close cross-user privacy/ownership oracles in community helper RPCs
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_community_post_author_blocked(
  p_post_id uuid,
  p_viewer_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
STABLE
AS $$
  SELECT CASE
    WHEN auth.uid() IS NULL THEN false
    WHEN p_viewer_id IS DISTINCT FROM auth.uid() AND NOT tradex_private.is_admin() THEN false
    ELSE EXISTS (
      SELECT 1 FROM public.community_posts p
      WHERE p.id = p_post_id
        AND public.are_blocked(auth.uid(), p.author_id)
    )
  END;
$$;

REVOKE ALL ON FUNCTION public.is_community_post_author_blocked(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_community_post_author_blocked(uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.can_comment_on_community_post(
  p_post_id uuid,
  p_user_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
STABLE
AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_author_id uuid;
  v_is_public boolean;
  v_admin_hidden boolean;
  v_moderation_status text;
BEGIN
  IF p_post_id IS NULL OR v_caller IS NULL THEN
    RETURN false;
  END IF;
  IF p_user_id IS DISTINCT FROM v_caller AND NOT tradex_private.is_admin() THEN
    RETURN false;
  END IF;

  SELECT p.author_id, p.is_public, COALESCE(p.admin_hidden, false), COALESCE(p.moderation_status, 'approved')
  INTO v_author_id, v_is_public, v_admin_hidden, v_moderation_status
  FROM public.community_posts p
  WHERE p.id = p_post_id;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF v_author_id = v_caller THEN
    RETURN true;
  END IF;

  IF NOT v_is_public OR v_admin_hidden OR v_moderation_status <> 'approved' THEN
    RETURN false;
  END IF;

  RETURN NOT public.are_blocked(v_caller, v_author_id);
END;
$$;

REVOKE ALL ON FUNCTION public.can_comment_on_community_post(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_comment_on_community_post(uuid, uuid) TO authenticated;

-- ----------------------------------------------------------------------------
-- H11: Pin search_path & revoke PUBLIC/anon on SECURITY DEFINER triggers/RPCs,
--      and enforce community_posts visibility in entity_ticker_links
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_trig text;
BEGIN
  FOREACH v_trig IN ARRAY ARRAY[
    'public.notify_community_like()',
    'public.notify_community_comment()',
    'public.notify_community_follow()',
    'public.notify_community_repost()'
  ] LOOP
    IF to_regprocedure(v_trig) IS NOT NULL THEN
      EXECUTE format('ALTER FUNCTION %s SET search_path = public, pg_temp', v_trig);
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', v_trig);
    END IF;
  END LOOP;

  FOREACH v_trig IN ARRAY ARRAY[
    'public.create_universal_link(text, text, text, text, text, jsonb)',
    'public.delete_universal_link(text, text, text, text)',
    'public.get_universal_links(text, text)',
    'public.record_entity_ticker_link(text, text, text, text, numeric, jsonb)',
    'public.delete_entity_ticker_links(text, text, text)',
    'public.get_entity_ticker_links_for_ticker(text)'
  ] LOOP
    IF to_regprocedure(v_trig) IS NOT NULL THEN
      EXECUTE format('ALTER FUNCTION %s SET search_path = public, pg_temp', v_trig);
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', v_trig);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', v_trig);
    END IF;
  END LOOP;
END $$;

DO $$
BEGIN
  IF to_regclass('public.entity_ticker_links') IS NOT NULL THEN
    ALTER TABLE public.entity_ticker_links ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS entity_ticker_links_select ON public.entity_ticker_links;
    CREATE POLICY entity_ticker_links_select ON public.entity_ticker_links
      FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR (
          entity_type = 'community_post'
          AND EXISTS (
            SELECT 1 FROM public.community_posts p
            WHERE p.id::text = entity_ticker_links.entity_id
              AND (
                p.author_id = (SELECT auth.uid())
                OR (
                  p.is_public = true
                  AND NOT COALESCE(p.admin_hidden, false)
                  AND COALESCE(p.moderation_status, 'approved') = 'approved'
                  AND NOT public.are_blocked((SELECT auth.uid()), p.author_id)
                )
              )
          )
        )
      );
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- M2: Harden storage buckets (avatars, strategy-attachments, note-attachments)
-- ----------------------------------------------------------------------------
UPDATE storage.buckets
SET
  file_size_limit = 5242880,
  allowed_mime_types = ARRAY['image/png', 'image/jpeg', 'image/webp']
WHERE id = 'avatars';

DO $$
BEGIN
  DROP POLICY IF EXISTS avatars_public_read ON storage.objects;
  DROP POLICY IF EXISTS avatars_owner_insert ON storage.objects;
  DROP POLICY IF EXISTS avatars_owner_update ON storage.objects;
  DROP POLICY IF EXISTS avatars_owner_delete ON storage.objects;

  CREATE POLICY avatars_public_read ON storage.objects
    FOR SELECT TO public
    USING (bucket_id = 'avatars');

  CREATE POLICY avatars_owner_insert ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (
      bucket_id = 'avatars'
      AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      AND tradex_private.account_active((SELECT auth.uid()))
    );

  CREATE POLICY avatars_owner_update ON storage.objects
    FOR UPDATE TO authenticated
    USING (
      bucket_id = 'avatars'
      AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      AND tradex_private.account_active((SELECT auth.uid()))
    )
    WITH CHECK (
      bucket_id = 'avatars'
      AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      AND tradex_private.account_active((SELECT auth.uid()))
    );

  CREATE POLICY avatars_owner_delete ON storage.objects
    FOR DELETE TO authenticated
    USING (
      bucket_id = 'avatars'
      AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      AND tradex_private.account_active((SELECT auth.uid()))
    );

  DROP POLICY IF EXISTS strategy_attachments_objects_public_read ON storage.objects;
  CREATE POLICY strategy_attachments_objects_public_read ON storage.objects
    FOR SELECT TO public
    USING (
      bucket_id = 'strategy-attachments'
      AND EXISTS (
        SELECT 1 FROM public.strategies s
        WHERE s.visibility = 'public'
          AND NOT COALESCE(s.admin_hidden, false)
          AND s.user_id::text = (storage.foldername(name))[1]
          AND (
            auth.uid() IS NULL
            OR NOT public.are_blocked((SELECT auth.uid()), s.user_id)
          )
      )
    );

  DROP POLICY IF EXISTS note_attachments_public_read ON storage.objects;
  CREATE POLICY note_attachments_public_read ON storage.objects
    FOR SELECT TO public
    USING (
      bucket_id = 'note-attachments'
      AND EXISTS (
        SELECT 1 FROM public.trader_notes n
        WHERE n.is_public = true
          AND NOT COALESCE(n.admin_hidden, false)
          AND n.user_id::text = (storage.foldername(name))[1]
          AND (
            auth.uid() IS NULL
            OR NOT public.are_blocked((SELECT auth.uid()), n.user_id)
          )
      )
    );
END $$;

-- ----------------------------------------------------------------------------
-- M3: Prevent revoked user_device_sessions from un-revoking themselves
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.user_device_sessions') IS NOT NULL THEN
    DROP POLICY IF EXISTS "user_device_sessions_insert_own" ON public.user_device_sessions;
    DROP POLICY IF EXISTS "user_device_sessions_update_own" ON public.user_device_sessions;
    DROP POLICY IF EXISTS "user_device_sessions_delete_own" ON public.user_device_sessions;
    REVOKE INSERT, UPDATE, DELETE ON public.user_device_sessions FROM PUBLIC, anon, authenticated;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.register_my_device_session(
  p_session_id text,
  p_device_name text DEFAULT NULL,
  p_platform text DEFAULT NULL,
  p_browser_or_app text DEFAULT NULL,
  p_os_name text DEFAULT NULL,
  p_user_agent text DEFAULT NULL,
  p_location_hint text DEFAULT NULL
)
RETURNS public.user_device_sessions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_sid text := btrim(COALESCE(p_session_id, ''));
  v_ip text := '';
  v_ua text := btrim(COALESCE(p_user_agent, ''));
  v_row public.user_device_sessions;
BEGIN
  IF v_uid IS NULL OR NOT tradex_private.account_active(v_uid) THEN
    RAISE EXCEPTION 'Active authenticated account required' USING ERRCODE = '42501';
  END IF;
  IF v_sid = '' THEN
    RAISE EXCEPTION 'session_id is required' USING ERRCODE = '22023';
  END IF;

  -- Never allow a previously revoked session to un-revoke itself.
  IF EXISTS (
    SELECT 1 FROM public.user_device_sessions
    WHERE user_id = v_uid AND session_id = v_sid AND is_revoked = true
  ) THEN
    RAISE EXCEPTION 'Session has been revoked' USING ERRCODE = '42501';
  END IF;

  IF pg_catalog.to_regclass('auth.sessions') IS NOT NULL
     AND v_sid ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    BEGIN
      EXECUTE 'SELECT COALESCE(host(ip), ''''), COALESCE(user_agent, '''') FROM auth.sessions WHERE id = $1::uuid AND user_id = $2'
        INTO v_ip, v_ua
        USING v_sid, v_uid;
    EXCEPTION WHEN OTHERS THEN
      v_ip := '';
    END;
  END IF;

  IF btrim(COALESCE(p_user_agent, '')) <> '' AND btrim(COALESCE(v_ua, '')) = '' THEN
    v_ua := btrim(p_user_agent);
  END IF;

  INSERT INTO public.user_device_sessions (
    user_id, session_id, device_name, platform, browser_or_app,
    os_name, user_agent, ip_address, location_hint,
    is_revoked, revoked_at, last_active_at
  ) VALUES (
    v_uid,
    v_sid,
    COALESCE(NULLIF(btrim(p_device_name), ''), 'Unknown Device'),
    COALESCE(NULLIF(btrim(p_platform), ''), 'web'),
    COALESCE(btrim(p_browser_or_app), ''),
    COALESCE(btrim(p_os_name), ''),
    COALESCE(v_ua, ''),
    COALESCE(v_ip, ''),
    COALESCE(btrim(p_location_hint), ''),
    false,
    NULL,
    now()
  )
  ON CONFLICT (user_id, session_id) DO UPDATE
    SET
      device_name = COALESCE(NULLIF(btrim(EXCLUDED.device_name), ''), public.user_device_sessions.device_name),
      platform = COALESCE(NULLIF(btrim(EXCLUDED.platform), ''), public.user_device_sessions.platform),
      browser_or_app = COALESCE(NULLIF(btrim(EXCLUDED.browser_or_app), ''), public.user_device_sessions.browser_or_app),
      os_name = COALESCE(NULLIF(btrim(EXCLUDED.os_name), ''), public.user_device_sessions.os_name),
      user_agent = COALESCE(NULLIF(btrim(EXCLUDED.user_agent), ''), public.user_device_sessions.user_agent),
      ip_address = COALESCE(NULLIF(btrim(EXCLUDED.ip_address), ''), public.user_device_sessions.ip_address),
      location_hint = COALESCE(NULLIF(btrim(EXCLUDED.location_hint), ''), public.user_device_sessions.location_hint),
      last_active_at = now()
  WHERE public.user_device_sessions.is_revoked = false
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.register_my_device_session(text, text, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_my_device_session(text, text, text, text, text, text, text) TO authenticated;

-- ----------------------------------------------------------------------------
-- M7: Prevent community_topics members_count spoofing & restrict chat presence
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.community_topics') IS NOT NULL THEN
    DROP POLICY IF EXISTS community_topics_authenticated_create ON public.community_topics;
    CREATE POLICY community_topics_authenticated_create ON public.community_topics
      FOR INSERT TO authenticated
      WITH CHECK (
        created_by = (SELECT auth.uid())
        AND COALESCE(members_count, 0) = 0
      );
  END IF;

  IF to_regclass('public.chat_user_presence') IS NOT NULL THEN
    ALTER TABLE public.chat_user_presence ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS chat_user_presence_select ON public.chat_user_presence;
    CREATE POLICY chat_user_presence_select ON public.chat_user_presence
      FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR (
          tradex_private.has_paid_tier((SELECT auth.uid()))
          AND NOT public.are_blocked((SELECT auth.uid()), user_id)
          AND EXISTS (
            SELECT 1
            FROM public.chat_participants cp_me
            JOIN public.chat_participants cp_peer
              ON cp_peer.thread_id = cp_me.thread_id
            WHERE cp_me.user_id = (SELECT auth.uid())
              AND cp_peer.user_id = chat_user_presence.user_id
          )
        )
      );
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- H6 (cont.): Require active administrator (tradex_private.is_admin()) in
-- affiliate application review/approval RPCs and RLS policy
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF to_regclass('public.affiliate_applications') IS NOT NULL THEN
    DROP POLICY IF EXISTS affiliate_workspace_application_read ON public.affiliate_applications;
    CREATE POLICY affiliate_workspace_application_read ON public.affiliate_applications
      FOR SELECT TO authenticated
      USING (
        user_id = (SELECT auth.uid())
        OR tradex_private.is_admin()
      );
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.approve_affiliate_application(
  p_application_id uuid,
  p_review_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_app RECORD;
  v_referral_code text;
BEGIN
  IF NOT tradex_private.is_admin() THEN
    RAISE EXCEPTION 'Administrator required' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_app
  FROM public.affiliate_applications
  WHERE id = p_application_id
  FOR UPDATE;

  IF v_app IS NULL THEN
    RAISE EXCEPTION 'Application not found with ID %', p_application_id;
  END IF;

  IF v_app.status = 'approved' THEN
    RETURN jsonb_build_object('success', true, 'message', 'Application already approved');
  END IF;

  IF v_app.status NOT IN ('pending', 'pending_review') THEN
    RAISE EXCEPTION 'Only pending applications can be approved';
  END IF;

  UPDATE public.affiliate_applications
  SET status = 'approved',
      review_notes = p_review_notes,
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_application_id;

  PERFORM set_config('app.allow_profile_server_write', 'on', true);
  UPDATE public.profiles
  SET role = 'affiliate',
      updated_at = now()
  WHERE id = v_app.user_id
  RETURNING referral_code INTO v_referral_code;

  INSERT INTO public.affiliate_profiles (
    id,
    affiliate_code,
    tier,
    commission_rate,
    payout_method,
    payout_details,
    status,
    created_at,
    updated_at
  )
  VALUES (
    v_app.user_id,
    COALESCE(v_referral_code, 'AFF-' || UPPER(SUBSTRING(gen_random_uuid()::text FROM 1 FOR 6))),
    'standard',
    0.30,
    CASE WHEN nullif(trim(v_app.upi_id), '') IS NOT NULL THEN 'upi' ELSE 'bank_transfer' END,
    jsonb_build_object(
      'account_holder', v_app.account_holder,
      'bank_name', v_app.bank_name,
      'account_number', v_app.account_number,
      'ifsc', v_app.ifsc,
      'account_type', v_app.account_type,
      'pan', v_app.pan,
      'upi_id', v_app.upi_id
    ),
    'active',
    now(),
    now()
  )
  ON CONFLICT (id) DO UPDATE
  SET status = 'active',
      payout_details = EXCLUDED.payout_details,
      updated_at = now();

  RETURN jsonb_build_object('success', true, 'message', 'Affiliate application approved successfully');
END;
$$;

REVOKE ALL ON FUNCTION public.approve_affiliate_application(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_affiliate_application(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.review_affiliate_application(
  p_application_id uuid,
  p_approve boolean,
  p_review_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NOT tradex_private.is_admin() THEN
    RAISE EXCEPTION 'Administrator required' USING ERRCODE = '42501';
  END IF;

  IF p_approve THEN
    PERFORM public.approve_affiliate_application(p_application_id, p_review_notes);
  ELSE
    UPDATE public.affiliate_applications
    SET status = 'rejected',
        review_notes = p_review_notes,
        reviewed_at = now(),
        updated_at = now()
    WHERE id = p_application_id
      AND status IN ('pending', 'pending_review');
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pending application not found';
    END IF;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.review_affiliate_application(uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_affiliate_application(uuid, boolean, text) TO authenticated;

-- ----------------------------------------------------------------------------
-- L3: Stamp server-authoritative now() for signup legal consent timestamps
-- while preserving referral attribution and blocking self-referrals
-- ----------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS private;

CREATE OR REPLACE FUNCTION private.provision_profile_for_user(p_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_email text;
  v_meta jsonb;
  v_display_name text;
  v_avatar text;
  v_raw_handle text;
  v_base_handle text;
  v_candidate_handle text;
  v_suffix text;
  v_referral_code text;
  v_referred_by_raw text;
  v_affiliate_requested boolean := false;
  v_aff_id uuid;
  v_aff_code text;
  v_campaign_slug text;
  v_campaign_id uuid;
  v_terms_version text;
  v_privacy_version text;
  v_terms_accepted boolean := false;
  v_privacy_accepted boolean := false;
  v_now timestamptz := now();
  v_consent_source text;
  v_profile_exists boolean;
BEGIN
  IF p_user_id IS NULL THEN
    RETURN;
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id)
  INTO v_profile_exists;

  SELECT u.email, COALESCE(u.raw_user_meta_data, '{}'::jsonb)
  INTO v_email, v_meta
  FROM auth.users u
  WHERE u.id = p_user_id;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  v_terms_version := NULLIF(trim(v_meta->>'terms_version'), '');
  v_privacy_version := NULLIF(trim(v_meta->>'privacy_policy_version'), '');
  v_consent_source := COALESCE(NULLIF(trim(v_meta->>'legal_consent_source'), ''), 'signup');
  -- Never trust client-supplied timestamps for compliance audit trails; only
  -- treat metadata as an affirmative signal and record server-authoritative now().
  v_terms_accepted := NULLIF(trim(v_meta->>'terms_accepted_at'), '') IS NOT NULL
    OR COALESCE((v_meta->>'terms_accepted')::boolean, false);
  v_privacy_accepted := NULLIF(trim(v_meta->>'privacy_policy_accepted_at'), '') IS NOT NULL
    OR COALESCE((v_meta->>'privacy_policy_accepted')::boolean, false);

  IF NOT v_profile_exists THEN
    v_email := COALESCE(lower(trim(v_email)), '');
    v_display_name := COALESCE(
      NULLIF(trim(v_meta->>'full_name'), ''),
      NULLIF(trim(v_meta->>'name'), ''),
      NULLIF(trim(v_meta->>'display_name'), ''),
      NULLIF(split_part(v_email, '@', 1), ''),
      'Trader'
    );
    v_avatar := COALESCE(
      NULLIF(trim(v_meta->>'avatar_url'), ''),
      NULLIF(trim(v_meta->>'picture'), '')
    );

    v_raw_handle := COALESCE(
      NULLIF(trim(v_meta->>'handle'), ''),
      NULLIF(trim(v_meta->>'user_name'), ''),
      NULLIF(trim(v_meta->>'preferred_username'), ''),
      NULLIF(split_part(v_email, '@', 1), ''),
      ''
    );
    v_base_handle := regexp_replace(lower(regexp_replace(v_raw_handle, '^@+', '')), '[^a-z0-9_]+', '_', 'g');
    v_base_handle := trim(both '_' from v_base_handle);
    v_suffix := lower(substr(replace(p_user_id::text, '-', ''), 1, 6));
    IF length(v_base_handle) < 3 THEN
      v_base_handle := 'trader_' || v_suffix;
    END IF;

    v_candidate_handle := '@' || v_base_handle;
    IF EXISTS (
      SELECT 1 FROM public.profiles WHERE lower(handle) = lower(v_candidate_handle)
    ) THEN
      v_candidate_handle := '@' || left(v_base_handle, 20) || '_' || v_suffix;
    END IF;

    v_referral_code := 'REF-ALPHAJOURNAL-' || upper(v_suffix);
    v_affiliate_requested := COALESCE((v_meta->>'affiliate_application_requested')::boolean, false);
    v_referred_by_raw := upper(trim(COALESCE(v_meta->>'referred_by_code', '')));
    v_campaign_slug := lower(trim(COALESCE(v_meta->>'utm_campaign', '')));

    IF NOT v_affiliate_requested AND v_referred_by_raw <> ''
       AND to_regclass('public.affiliate_profiles') IS NOT NULL THEN
      SELECT a.id, a.affiliate_code
        INTO v_aff_id, v_aff_code
        FROM public.affiliate_profiles a
       WHERE a.status = 'active'
         AND a.id <> p_user_id
         AND (upper(a.affiliate_code) = v_referred_by_raw OR upper(COALESCE(a.custom_slug, '')) = v_referred_by_raw)
         AND (a.offer_valid_from IS NULL OR v_now >= a.offer_valid_from)
         AND (a.offer_valid_until IS NULL OR v_now <= a.offer_valid_until)
       LIMIT 1;
    END IF;

    PERFORM set_config('app.allow_profile_server_write', 'on', true);
    BEGIN
      INSERT INTO public.profiles (
        id,
        handle,
        email,
        display_name,
        role,
        status,
        referral_code,
        referred_by_code,
        avatar_url,
        terms_accepted_at,
        terms_version,
        privacy_policy_accepted_at,
        privacy_policy_version,
        created_at,
        updated_at
      )
      VALUES (
        p_user_id,
        v_candidate_handle,
        v_email,
        v_display_name,
        'customer',
        'active',
        v_referral_code,
        v_aff_code,
        v_avatar,
        CASE WHEN v_terms_accepted THEN v_now ELSE NULL END,
        v_terms_version,
        CASE WHEN v_privacy_accepted THEN v_now ELSE NULL END,
        v_privacy_version,
        v_now,
        v_now
      )
      ON CONFLICT (id) DO NOTHING;
    EXCEPTION WHEN unique_violation THEN
      v_candidate_handle := '@' || left(v_base_handle, 16) || '_' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
      INSERT INTO public.profiles (
        id,
        handle,
        email,
        display_name,
        role,
        status,
        referral_code,
        referred_by_code,
        avatar_url,
        terms_accepted_at,
        terms_version,
        privacy_policy_accepted_at,
        privacy_policy_version,
        created_at,
        updated_at
      )
      VALUES (
        p_user_id,
        v_candidate_handle,
        v_email,
        v_display_name,
        'customer',
        'active',
        v_referral_code,
        v_aff_code,
        v_avatar,
        CASE WHEN v_terms_accepted THEN v_now ELSE NULL END,
        v_terms_version,
        CASE WHEN v_privacy_accepted THEN v_now ELSE NULL END,
        v_privacy_version,
        v_now,
        v_now
      )
      ON CONFLICT (id) DO NOTHING;
    END;

    IF v_aff_id IS NOT NULL AND to_regclass('public.affiliate_referrals') IS NOT NULL THEN
      IF v_campaign_slug <> '' AND to_regclass('public.affiliate_campaigns') IS NOT NULL THEN
        SELECT id INTO v_campaign_id
          FROM public.affiliate_campaigns
         WHERE affiliate_id = v_aff_id AND slug = v_campaign_slug AND status = 'active'
         LIMIT 1;
      END IF;

      INSERT INTO public.affiliate_referrals (
        affiliate_id,
        referred_user_id,
        referral_code,
        status,
        channel,
        campaign_id,
        created_at,
        updated_at
      ) VALUES (
        v_aff_id,
        p_user_id,
        v_aff_code,
        'pending',
        COALESCE(NULLIF(v_campaign_slug, ''), 'signup'),
        v_campaign_id,
        v_now,
        v_now
      )
      ON CONFLICT (referred_user_id) WHERE referred_user_id IS NOT NULL DO NOTHING;
    END IF;
  END IF;

  IF to_regclass('public.user_legal_consents') IS NOT NULL THEN
    IF v_terms_accepted AND NOT EXISTS (
      SELECT 1 FROM public.user_legal_consents
      WHERE user_id = p_user_id AND consent_type = 'terms_of_service' AND status = 'accepted'
    ) THEN
      INSERT INTO public.user_legal_consents (
        user_id, consent_type, document_version, legal_framework, status, consent_source, accepted_at
      ) VALUES (
        p_user_id,
        'terms_of_service',
        COALESCE(v_terms_version, 'Rev 2026.2-INR (2026-11-21)'),
        'DPDP_ACT_2023',
        'accepted',
        v_consent_source,
        v_now
      );
    END IF;

    IF v_privacy_accepted AND NOT EXISTS (
      SELECT 1 FROM public.user_legal_consents
      WHERE user_id = p_user_id AND consent_type = 'privacy_policy' AND status = 'accepted'
    ) THEN
      INSERT INTO public.user_legal_consents (
        user_id, consent_type, document_version, legal_framework, status, consent_source, accepted_at
      ) VALUES (
        p_user_id,
        'privacy_policy',
        COALESCE(v_privacy_version, 'DPDP-2023-v2 (2026-11-22)'),
        'DPDP_ACT_2023',
        'accepted',
        v_consent_source,
        v_now
      );
    END IF;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION private.provision_profile_for_user(uuid) FROM PUBLIC, anon, authenticated;
