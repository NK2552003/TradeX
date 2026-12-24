-- ============================================================================
-- AlphaJournal Forward-Only Migration:
-- 1. Avatar Storage Bucket MIME/Size Configuration & Owner-Scoped Storage RLS
-- 2. Mutual-Follow Privacy RPCs for Profile Followers & Following Lists
-- 3. Automated Subscription Lifecycle Notifications (Renewals, Expiring Soon,
--    Payment Failed, and 30-Day Badge Revocation Alerts)
--
-- Rollback / Remediation Notes:
--   - Storage: DROP POLICY IF EXISTS "avatars_public_select" / "avatars_owner_insert"
--     / "avatars_owner_update" / "avatars_owner_delete" ON storage.objects;
--   - Connections RPCs: DROP FUNCTION IF EXISTS public.get_profile_connections(uuid, text, integer, integer);
--     DROP FUNCTION IF EXISTS public.check_mutual_follow(uuid);
--   - Subscription Notifications: DROP TRIGGER IF EXISTS trg_profiles_subscription_notifications ON public.profiles;
--     DROP FUNCTION IF EXISTS alphajournal_private.notify_subscription_lifecycle_events();
--     DROP FUNCTION IF EXISTS alphajournal_private.dispatch_subscription_expiry_reminders();
--     DROP FUNCTION IF EXISTS alphajournal_private.emit_subscription_notification(uuid, text, text, text, text, text, jsonb);
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS alphajournal_private;
REVOKE ALL ON SCHEMA alphajournal_private FROM PUBLIC;

-- ============================================================================
-- 1. AVATARS STORAGE BUCKET & OWNER-SCOPED RLS POLICIES
--    Fixes profile photo upload failures caused by missing image/webp MIME
--    allowlist or incomplete upsert (SELECT + INSERT + UPDATE + DELETE) RLS.
-- ============================================================================

DO $$
BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL THEN
    INSERT INTO storage.buckets (
      id,
      name,
      public,
      file_size_limit,
      allowed_mime_types
    )
    VALUES (
      'avatars',
      'avatars',
      true,
      5242880, -- 5 MB max processed avatar size
      ARRAY[
        'image/webp',
        'image/jpeg',
        'image/jpg',
        'image/png',
        'image/gif'
      ]
    )
    ON CONFLICT (id) DO UPDATE SET
      public = true,
      file_size_limit = GREATEST(COALESCE(storage.buckets.file_size_limit, 0), 5242880),
      allowed_mime_types = ARRAY[
        'image/webp',
        'image/jpeg',
        'image/jpg',
        'image/png',
        'image/gif'
      ];
  END IF;
END;
$$;

DO $$
BEGIN
  IF to_regclass('storage.objects') IS NOT NULL THEN
    DROP POLICY IF EXISTS "avatars_public_select" ON storage.objects;
    CREATE POLICY "avatars_public_select"
      ON storage.objects
      FOR SELECT
      TO public
      USING (bucket_id = 'avatars');

    DROP POLICY IF EXISTS "avatars_owner_insert" ON storage.objects;
    CREATE POLICY "avatars_owner_insert"
      ON storage.objects
      FOR INSERT
      TO authenticated
      WITH CHECK (
        bucket_id = 'avatars'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "avatars_owner_update" ON storage.objects;
    CREATE POLICY "avatars_owner_update"
      ON storage.objects
      FOR UPDATE
      TO authenticated
      USING (
        bucket_id = 'avatars'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      )
      WITH CHECK (
        bucket_id = 'avatars'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "avatars_owner_delete" ON storage.objects;
    CREATE POLICY "avatars_owner_delete"
      ON storage.objects
      FOR DELETE
      TO authenticated
      USING (
        bucket_id = 'avatars'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );
  END IF;
END;
$$;

-- ============================================================================
-- 2. MUTUAL-FOLLOW CONNECTIONS PRIVACY RPCS
--    - Users can always view their own Followers and Following lists.
--    - Another user's Followers and Following lists are strictly visible ONLY
--      when BOTH users follow each other (or caller is an active Desk Admin).
-- ============================================================================

CREATE INDEX IF NOT EXISTS idx_community_follows_follower_following
  ON public.community_follows (follower_id, following_id);

CREATE INDEX IF NOT EXISTS idx_community_follows_following_follower
  ON public.community_follows (following_id, follower_id);

CREATE OR REPLACE FUNCTION public.check_mutual_follow(
  p_target_user_id uuid
)
RETURNS TABLE (
  viewer_follows_target boolean,
  target_follows_viewer boolean,
  is_mutual boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_viewer uuid := (SELECT auth.uid());
  v_vf boolean := false;
  v_tf boolean := false;
BEGIN
  IF v_viewer IS NULL OR p_target_user_id IS NULL THEN
    RETURN QUERY SELECT false, false, false;
    RETURN;
  END IF;

  IF v_viewer = p_target_user_id THEN
    RETURN QUERY SELECT true, true, true;
    RETURN;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.community_follows cf
    WHERE cf.follower_id = v_viewer
      AND cf.following_id = p_target_user_id
  ) INTO v_vf;

  SELECT EXISTS (
    SELECT 1
    FROM public.community_follows cf
    WHERE cf.follower_id = p_target_user_id
      AND cf.following_id = v_viewer
  ) INTO v_tf;

  RETURN QUERY SELECT v_vf, v_tf, (v_vf AND v_tf);
END;
$$;

REVOKE ALL ON FUNCTION public.check_mutual_follow(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_mutual_follow(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_profile_connections(
  p_profile_id uuid,
  p_kind text DEFAULT 'followers',
  p_limit integer DEFAULT 60,
  p_offset integer DEFAULT 0
)
RETURNS TABLE (
  id uuid,
  handle text,
  display_name text,
  avatar_url text,
  bio text,
  role text,
  verified boolean,
  subscription_tier text,
  subscription_expires_at timestamptz,
  subscription_status text,
  badge_revoked_at timestamptz,
  followers_count integer,
  following_count integer,
  posts_count integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_viewer uuid := (SELECT auth.uid());
  v_kind text := lower(btrim(COALESCE(p_kind, 'followers')));
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 60), 1), 100);
  v_offset integer := GREATEST(COALESCE(p_offset, 0), 0);
  v_is_mutual boolean := false;
  v_is_admin boolean := false;
BEGIN
  IF v_viewer IS NULL THEN
    RAISE EXCEPTION 'Authentication required to view profile connections'
      USING ERRCODE = '42501';
  END IF;

  IF p_profile_id IS NULL THEN
    RAISE EXCEPTION 'Target profile ID is required'
      USING ERRCODE = '22023';
  END IF;

  IF v_kind NOT IN ('followers', 'following') THEN
    RAISE EXCEPTION 'Connection kind must be followers or following'
      USING ERRCODE = '22023';
  END IF;

  IF v_viewer <> p_profile_id THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.community_follows f1
      INNER JOIN public.community_follows f2
        ON f2.follower_id = p_profile_id
       AND f2.following_id = v_viewer
      WHERE f1.follower_id = v_viewer
        AND f1.following_id = p_profile_id
    ) INTO v_is_mutual;

    IF NOT v_is_mutual THEN
      BEGIN
        SELECT alphajournal_private.is_desk_admin(v_viewer) INTO v_is_admin;
      EXCEPTION WHEN undefined_function THEN
        v_is_admin := false;
      END;
    END IF;

    IF NOT v_is_mutual AND NOT v_is_admin THEN
      RAISE EXCEPTION 'Followers and Following lists are visible only to mutual followers'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_kind = 'following' THEN
    RETURN QUERY
    SELECT
      p.id,
      p.handle,
      p.display_name,
      p.avatar_url,
      p.bio,
      p.role,
      p.verified,
      p.subscription_tier,
      p.subscription_expires_at,
      p.subscription_status,
      p.badge_revoked_at,
      COALESCE(p.followers_count, 0)::integer AS followers_count,
      COALESCE(p.following_count, 0)::integer AS following_count,
      COALESCE(p.posts_count, 0)::integer AS posts_count
    FROM public.community_follows cf
    INNER JOIN public.profiles p ON p.id = cf.following_id
    WHERE cf.follower_id = p_profile_id
    ORDER BY cf.created_at DESC
    LIMIT v_limit
    OFFSET v_offset;
  ELSE
    RETURN QUERY
    SELECT
      p.id,
      p.handle,
      p.display_name,
      p.avatar_url,
      p.bio,
      p.role,
      p.verified,
      p.subscription_tier,
      p.subscription_expires_at,
      p.subscription_status,
      p.badge_revoked_at,
      COALESCE(p.followers_count, 0)::integer AS followers_count,
      COALESCE(p.following_count, 0)::integer AS following_count,
      COALESCE(p.posts_count, 0)::integer AS posts_count
    FROM public.community_follows cf
    INNER JOIN public.profiles p ON p.id = cf.follower_id
    WHERE cf.following_id = p_profile_id
    ORDER BY cf.created_at DESC
    LIMIT v_limit
    OFFSET v_offset;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.get_profile_connections(uuid, text, integer, integer)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_profile_connections(uuid, text, integer, integer)
  TO authenticated;

-- ============================================================================
-- 3. SUBSCRIPTION LIFECYCLE NOTIFICATIONS
--    - Emits deduplicated billing notifications for renewals/upgrades,
--      payment failures, upcoming expiry / 30-day badge revocation warnings,
--      and automatic verified badge removal.
-- ============================================================================

CREATE OR REPLACE FUNCTION alphajournal_private.emit_subscription_notification(
  p_user_id uuid,
  p_type text,
  p_title text,
  p_body text,
  p_priority text DEFAULT 'normal',
  p_group_key text DEFAULT NULL,
  p_data jsonb DEFAULT '{}'::jsonb
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_recent_exists boolean := false;
BEGIN
  IF p_user_id IS NULL OR to_regclass('public.notifications') IS NULL THEN
    RETURN false;
  END IF;

  -- Deduplicate identical subscription alerts within 24 hours
  BEGIN
    SELECT EXISTS (
      SELECT 1
      FROM public.notifications n
      WHERE n.user_id = p_user_id
        AND n.type = p_type
        AND n.created_at > now() - interval '24 hours'
        AND (p_group_key IS NULL OR n.group_key = p_group_key)
    ) INTO v_recent_exists;
  EXCEPTION WHEN undefined_column THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.notifications n
      WHERE n.user_id = p_user_id
        AND n.type = p_type
        AND n.created_at > now() - interval '24 hours'
    ) INTO v_recent_exists;
  END;

  IF v_recent_exists THEN
    RETURN false;
  END IF;

  -- Insert rich v2 notification row; gracefully fall back to minimal v1 schema
  BEGIN
    INSERT INTO public.notifications (
      user_id,
      type,
      category,
      title,
      body,
      target_kind,
      deep_link,
      group_key,
      priority,
      is_read,
      data,
      created_at
    )
    VALUES (
      p_user_id,
      p_type,
      'billing',
      p_title,
      p_body,
      'billing',
      'https://app.alphajournal.in/settings_billing',
      p_group_key,
      p_priority,
      false,
      COALESCE(p_data, '{}'::jsonb),
      now()
    );
    RETURN true;
  EXCEPTION WHEN undefined_column THEN
    BEGIN
      INSERT INTO public.notifications (
        user_id,
        type,
        title,
        body,
        is_read,
        created_at
      )
      VALUES (
        p_user_id,
        p_type,
        p_title,
        p_body,
        false,
        now()
      );
      RETURN true;
    EXCEPTION WHEN OTHERS THEN
      RETURN false;
    END;
  WHEN OTHERS THEN
    RETURN false;
  END;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.emit_subscription_notification(
  uuid, text, text, text, text, text, jsonb
) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION alphajournal_private.notify_subscription_lifecycle_events()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_old_tier text := lower(btrim(COALESCE(OLD.subscription_tier, 'free')));
  v_new_tier text := lower(btrim(COALESCE(NEW.subscription_tier, 'free')));
  v_old_status text := lower(btrim(COALESCE(OLD.subscription_status, '')));
  v_new_status text := lower(btrim(COALESCE(NEW.subscription_status, '')));
  v_plan_label text;
BEGIN
  -- 1. Automatic 30-day unpaid verified badge removal
  IF OLD.badge_revoked_at IS NULL AND NEW.badge_revoked_at IS NOT NULL THEN
    PERFORM alphajournal_private.emit_subscription_notification(
      NEW.id,
      'subscription_badge_expired',
      'Verified badge removed',
      'Your subscription remained unpaid for 30 days past expiry. Renew Basic or Pro to restore your verified badge and full access.',
      'high',
      'sub_badge_revoked:' || to_char(NEW.badge_revoked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'badge_revoked',
        'previous_tier', v_old_tier,
        'revoked_at', NEW.badge_revoked_at
      )
    );
    RETURN NEW;
  END IF;

  -- 2. Payment failed / past due
  IF v_new_status IN ('past_due', 'payment_failed', 'unpaid')
     AND v_old_status IS DISTINCT FROM v_new_status THEN
    PERFORM alphajournal_private.emit_subscription_notification(
      NEW.id,
      'payment_failed',
      'Subscription payment needs attention',
      'We could not renew your AlphaJournal plan. Update your payment method to keep Pro analytics and your verified badge active.',
      'high',
      'sub_payment_failed:' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'payment_failed',
        'subscription_tier', v_new_tier,
        'subscription_status', v_new_status
      )
    );
    RETURN NEW;
  END IF;

  -- 3. Plan upgraded or renewed
  IF v_new_tier IN ('basic', 'premium', 'pro', 'enterprise')
     AND (
       v_new_tier IS DISTINCT FROM v_old_tier
       OR (
         NEW.subscription_expires_at IS NOT NULL
         AND (
           OLD.subscription_expires_at IS NULL
           OR NEW.subscription_expires_at > OLD.subscription_expires_at + interval '1 day'
         )
       )
     ) THEN
    v_plan_label := CASE
      WHEN v_new_tier IN ('pro', 'enterprise') THEN 'Pro Plan'
      ELSE 'Basic Plan'
    END;

    PERFORM alphajournal_private.emit_subscription_notification(
      NEW.id,
      'subscription_updated',
      v_plan_label || ' active',
      'Your AlphaJournal ' || v_plan_label || ' and verified badge are active. Tap to view billing details.',
      'normal',
      'sub_active:' || v_new_tier || ':' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'subscription_active',
        'subscription_tier', v_new_tier,
        'subscription_expires_at', NEW.subscription_expires_at
      )
    );
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.notify_subscription_lifecycle_events()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_profiles_subscription_notifications ON public.profiles;
CREATE TRIGGER trg_profiles_subscription_notifications
  AFTER UPDATE OF subscription_tier, subscription_status, subscription_expires_at, badge_revoked_at
  ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION alphajournal_private.notify_subscription_lifecycle_events();

-- Batch reminder dispatcher (for pg_cron or scheduled Edge Function):
-- Sends renewal warnings 5 days before expiry AND 7 days before the 30-day
-- unpaid verified badge revocation cutoff.
CREATE OR REPLACE FUNCTION alphajournal_private.dispatch_subscription_expiry_reminders()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_sent integer := 0;
  v_row record;
  v_ok boolean;
BEGIN
  -- Upcoming expiry within 5 days
  FOR v_row IN
    SELECT p.id, p.subscription_tier, p.subscription_expires_at
    FROM public.profiles p
    WHERE lower(COALESCE(p.role, 'customer')) = 'customer'
      AND lower(COALESCE(p.subscription_tier, 'free')) IN ('basic', 'premium', 'pro', 'enterprise')
      AND p.subscription_expires_at IS NOT NULL
      AND p.subscription_expires_at > now()
      AND p.subscription_expires_at <= now() + interval '5 days'
  LOOP
    v_ok := alphajournal_private.emit_subscription_notification(
      v_row.id,
      'subscription_expiring_soon',
      'Subscription renewing soon',
      'Your AlphaJournal plan expires within 5 days. Renew now to avoid interruption to Market Intelligence and your verified badge.',
      'normal',
      'sub_expiring_5d:' || to_char(v_row.subscription_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'expiring_soon',
        'subscription_tier', v_row.subscription_tier,
        'subscription_expires_at', v_row.subscription_expires_at
      )
    );
    IF v_ok THEN
      v_sent := v_sent + 1;
    END IF;
  END LOOP;

  -- Grace-period warning: 23 to 29 days unpaid (7 days before 30-day badge removal)
  FOR v_row IN
    SELECT p.id, p.subscription_tier, p.subscription_expires_at
    FROM public.profiles p
    WHERE lower(COALESCE(p.role, 'customer')) = 'customer'
      AND lower(COALESCE(p.subscription_tier, 'free')) IN ('basic', 'premium', 'pro', 'enterprise')
      AND p.badge_revoked_at IS NULL
      AND p.subscription_expires_at IS NOT NULL
      AND p.subscription_expires_at <= now() - interval '23 days'
      AND p.subscription_expires_at > now() - interval '30 days'
  LOOP
    v_ok := alphajournal_private.emit_subscription_notification(
      v_row.id,
      'subscription_expiring_soon',
      'Verified badge expires soon',
      'Your subscription has been unpaid for over 3 weeks. Renew before day 30 to keep your verified badge active.',
      'high',
      'sub_badge_grace_7d:' || to_char(v_row.subscription_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'badge_grace_warning',
        'subscription_tier', v_row.subscription_tier,
        'subscription_expires_at', v_row.subscription_expires_at
      )
    );
    IF v_ok THEN
      v_sent := v_sent + 1;
    END IF;
  END LOOP;

  RETURN v_sent;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.dispatch_subscription_expiry_reminders()
  FROM PUBLIC, anon, authenticated;

COMMIT;
