-- ============================================================================
-- AlphaJournal Forward-Only Migration:
-- 1. Shorten Unpaid Verified Badge Removal Grace Period from 30 Days to 7 Days
--    (Server Policy, Batch Sweep, Lifecycle Trigger & Expiry Reminders)
-- 2. Storage Bucket MIME/Size Configuration & Owner-Scoped Storage RLS for All
--    Image & Attachment Buckets (community-attachments, note-attachments,
--    journal-attachments, strategy-attachments)
--
-- Rollback / Remediation Notes:
--   - 7-Day Badge Policy: Re-run the `interval '30 days'` versions of
--     `alphajournal_private.is_subscription_badge_expired`,
--     `alphajournal_private.revoke_expired_subscription_badges`,
--     `alphajournal_private.notify_subscription_lifecycle_events`, and
--     `alphajournal_private.dispatch_subscription_expiry_reminders` from
--     migrations 20261223120000 and 20261224120000.
--   - Storage Policies: DROP POLICY IF EXISTS
--     "community_attachments_public_select" / "community_attachments_owner_insert" /
--     "community_attachments_owner_update" / "community_attachments_owner_delete" /
--     "note_attachments_owner_select" / "note_attachments_owner_insert" /
--     "note_attachments_owner_update" / "note_attachments_owner_delete" /
--     "journal_attachments_owner_select" / "journal_attachments_owner_insert" /
--     "journal_attachments_owner_update" / "journal_attachments_owner_delete" /
--     "strategy_attachments_owner_select" / "strategy_attachments_owner_insert" /
--     "strategy_attachments_owner_update" / "strategy_attachments_owner_delete"
--     ON storage.objects;
-- ============================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS alphajournal_private;
REVOKE ALL ON SCHEMA alphajournal_private FROM PUBLIC;

-- ============================================================================
-- 1. 7-DAY UNPAID VERIFIED BADGE REMOVAL POLICY & NOTIFICATIONS
-- ============================================================================

CREATE OR REPLACE FUNCTION alphajournal_private.is_subscription_badge_expired(
  p_role text,
  p_tier text,
  p_expires_at timestamptz,
  p_status text,
  p_now timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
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

  -- Revoke verified badge & paid tier once 7 days have elapsed unpaid past expiry
  IF p_expires_at IS NOT NULL THEN
    RETURN (p_now - p_expires_at) >= interval '7 days';
  END IF;

  IF v_status IN ('revoked', 'unpaid', 'expired') THEN
    RETURN true;
  END IF;

  RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.is_subscription_badge_expired(text, text, timestamptz, text, timestamptz)
  FROM PUBLIC, anon, authenticated;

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
    WHERE lower(COALESCE(p.role, 'customer')) = 'customer'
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

    -- Emit billing notification (deduplicated via emit_subscription_notification
    -- when the trigger did not already emit one on the same UTC date).
    IF to_regprocedure('alphajournal_private.emit_subscription_notification(uuid,text,text,text,text,text,jsonb)') IS NOT NULL THEN
      PERFORM alphajournal_private.emit_subscription_notification(
        v_row.id,
        'subscription_badge_expired',
        'Verified badge removed',
        'Your paid subscription remained unpaid for 7 days past expiry. Renew Basic or Pro to restore your verified badge.',
        'high',
        'sub_badge_revoked:' || to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
        jsonb_build_object(
          'event', 'badge_revoked',
          'grace_days', 7
        )
      );
    ELSIF to_regclass('public.notifications') IS NOT NULL THEN
      BEGIN
        INSERT INTO public.notifications (
          user_id, type, title, body, is_read, created_at
        )
        VALUES (
          v_row.id,
          'subscription_badge_expired',
          'Verified badge removed',
          'Your paid subscription remained unpaid for 7 days past expiry. Renew Basic or Pro to restore your verified badge.',
          false,
          now()
        );
      EXCEPTION WHEN OTHERS THEN
        NULL;
      END;
    END IF;
  END LOOP;

  RETURN v_revoked_count;
END;
$$;

REVOKE ALL ON FUNCTION alphajournal_private.revoke_expired_subscription_badges()
  FROM PUBLIC, anon, authenticated;

-- Lifecycle notification trigger updated for 7-day unpaid verified badge removal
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
  -- 1. Automatic 7-day unpaid verified badge removal
  IF OLD.badge_revoked_at IS NULL AND NEW.badge_revoked_at IS NOT NULL THEN
    PERFORM alphajournal_private.emit_subscription_notification(
      NEW.id,
      'subscription_badge_expired',
      'Verified badge removed',
      'Your subscription remained unpaid for 7 days past expiry. Renew Basic or Pro to restore your verified badge and full access.',
      'high',
      'sub_badge_revoked:' || to_char(NEW.badge_revoked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'badge_revoked',
        'previous_tier', v_old_tier,
        'revoked_at', NEW.badge_revoked_at,
        'grace_days', 7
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
      'We could not renew your AlphaJournal plan. Update your payment method within 7 days to keep Pro analytics and your verified badge active.',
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

-- Batch reminder dispatcher:
-- Sends renewal warnings 5 days before expiry AND 2 days before the 7-day
-- unpaid verified badge revocation cutoff (days 5..7 past expiry).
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

  -- Grace-period warning: 5 to 7 days unpaid (final 48 hours before 7-day badge removal)
  FOR v_row IN
    SELECT p.id, p.subscription_tier, p.subscription_expires_at
    FROM public.profiles p
    WHERE lower(COALESCE(p.role, 'customer')) = 'customer'
      AND lower(COALESCE(p.subscription_tier, 'free')) IN ('basic', 'premium', 'pro', 'enterprise')
      AND p.badge_revoked_at IS NULL
      AND p.subscription_expires_at IS NOT NULL
      AND p.subscription_expires_at <= now() - interval '5 days'
      AND p.subscription_expires_at > now() - interval '7 days'
  LOOP
    v_ok := alphajournal_private.emit_subscription_notification(
      v_row.id,
      'subscription_expiring_soon',
      'Verified badge expires in 48 hours',
      'Your subscription has been unpaid for 5 days. Renew before day 7 to keep your verified badge active.',
      'high',
      'sub_badge_grace_2d:' || to_char(v_row.subscription_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
      jsonb_build_object(
        'event', 'badge_grace_warning',
        'subscription_tier', v_row.subscription_tier,
        'subscription_expires_at', v_row.subscription_expires_at,
        'grace_days', 7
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

-- ============================================================================
-- 2. MEDIA STORAGE BUCKETS & OWNER-SCOPED RLS FOR ALL IMAGE UPLOAD BUCKETS
--    Ensures image/webp, image/jpeg, image/png, image/gif (plus audio/PDF)
--    uploads succeed across Community, Notes, Journal, and Strategies.
-- ============================================================================

DO $$
BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL THEN
    -- Community attachments (public CDN bucket for post charts & audio clips)
    INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    VALUES (
      'community-attachments',
      'community-attachments',
      true,
      20971520, -- 20 MB ceiling (supports audio clips + compressed chart images)
      ARRAY[
        'image/webp',
        'image/jpeg',
        'image/jpg',
        'image/png',
        'image/gif',
        'audio/mpeg',
        'audio/mp4',
        'audio/wav',
        'audio/aac',
        'audio/ogg',
        'audio/webm',
        'audio/flac',
        'application/pdf'
      ]
    )
    ON CONFLICT (id) DO UPDATE SET
      public = true,
      file_size_limit = GREATEST(COALESCE(storage.buckets.file_size_limit, 0), 20971520),
      allowed_mime_types = ARRAY[
        'image/webp',
        'image/jpeg',
        'image/jpg',
        'image/png',
        'image/gif',
        'audio/mpeg',
        'audio/mp4',
        'audio/wav',
        'audio/aac',
        'audio/ogg',
        'audio/webm',
        'audio/flac',
        'application/pdf'
      ];

    -- Private workspace attachment buckets (Notes, Journal, Strategies)
    INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    VALUES
      (
        'note-attachments',
        'note-attachments',
        false,
        10485760,
        ARRAY[
          'image/webp', 'image/jpeg', 'image/jpg', 'image/png', 'image/gif',
          'application/pdf', 'text/plain', 'text/markdown', 'text/csv',
          'application/octet-stream'
        ]
      ),
      (
        'journal-attachments',
        'journal-attachments',
        false,
        10485760,
        ARRAY[
          'image/webp', 'image/jpeg', 'image/jpg', 'image/png', 'image/gif',
          'application/pdf', 'text/plain', 'text/markdown', 'text/csv',
          'application/octet-stream'
        ]
      ),
      (
        'strategy-attachments',
        'strategy-attachments',
        false,
        10485760,
        ARRAY[
          'image/webp', 'image/jpeg', 'image/jpg', 'image/png', 'image/gif',
          'application/pdf', 'text/plain', 'text/markdown', 'text/csv',
          'application/octet-stream'
        ]
      )
    ON CONFLICT (id) DO UPDATE SET
      file_size_limit = GREATEST(COALESCE(storage.buckets.file_size_limit, 0), 10485760),
      allowed_mime_types = ARRAY[
        'image/webp', 'image/jpeg', 'image/jpg', 'image/png', 'image/gif',
        'application/pdf', 'text/plain', 'text/markdown', 'text/csv',
        'application/octet-stream'
      ];
  END IF;
END;
$$;

DO $$
BEGIN
  IF to_regclass('storage.objects') IS NOT NULL THEN
    -- community-attachments: public read, owner-scoped write/update/delete
    DROP POLICY IF EXISTS "community_attachments_public_select" ON storage.objects;
    CREATE POLICY "community_attachments_public_select"
      ON storage.objects
      FOR SELECT
      TO public
      USING (bucket_id = 'community-attachments');

    DROP POLICY IF EXISTS "community_attachments_owner_insert" ON storage.objects;
    CREATE POLICY "community_attachments_owner_insert"
      ON storage.objects
      FOR INSERT
      TO authenticated
      WITH CHECK (
        bucket_id = 'community-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "community_attachments_owner_update" ON storage.objects;
    CREATE POLICY "community_attachments_owner_update"
      ON storage.objects
      FOR UPDATE
      TO authenticated
      USING (
        bucket_id = 'community-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      )
      WITH CHECK (
        bucket_id = 'community-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "community_attachments_owner_delete" ON storage.objects;
    CREATE POLICY "community_attachments_owner_delete"
      ON storage.objects
      FOR DELETE
      TO authenticated
      USING (
        bucket_id = 'community-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    -- note-attachments: strictly owner-scoped CRUD
    DROP POLICY IF EXISTS "note_attachments_owner_select" ON storage.objects;
    CREATE POLICY "note_attachments_owner_select"
      ON storage.objects
      FOR SELECT
      TO authenticated
      USING (
        bucket_id = 'note-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "note_attachments_owner_insert" ON storage.objects;
    CREATE POLICY "note_attachments_owner_insert"
      ON storage.objects
      FOR INSERT
      TO authenticated
      WITH CHECK (
        bucket_id = 'note-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "note_attachments_owner_update" ON storage.objects;
    CREATE POLICY "note_attachments_owner_update"
      ON storage.objects
      FOR UPDATE
      TO authenticated
      USING (
        bucket_id = 'note-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      )
      WITH CHECK (
        bucket_id = 'note-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "note_attachments_owner_delete" ON storage.objects;
    CREATE POLICY "note_attachments_owner_delete"
      ON storage.objects
      FOR DELETE
      TO authenticated
      USING (
        bucket_id = 'note-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    -- journal-attachments: strictly owner-scoped CRUD
    DROP POLICY IF EXISTS "journal_attachments_owner_select" ON storage.objects;
    CREATE POLICY "journal_attachments_owner_select"
      ON storage.objects
      FOR SELECT
      TO authenticated
      USING (
        bucket_id = 'journal-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "journal_attachments_owner_insert" ON storage.objects;
    CREATE POLICY "journal_attachments_owner_insert"
      ON storage.objects
      FOR INSERT
      TO authenticated
      WITH CHECK (
        bucket_id = 'journal-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "journal_attachments_owner_update" ON storage.objects;
    CREATE POLICY "journal_attachments_owner_update"
      ON storage.objects
      FOR UPDATE
      TO authenticated
      USING (
        bucket_id = 'journal-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      )
      WITH CHECK (
        bucket_id = 'journal-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "journal_attachments_owner_delete" ON storage.objects;
    CREATE POLICY "journal_attachments_owner_delete"
      ON storage.objects
      FOR DELETE
      TO authenticated
      USING (
        bucket_id = 'journal-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    -- strategy-attachments: strictly owner-scoped CRUD
    DROP POLICY IF EXISTS "strategy_attachments_owner_select" ON storage.objects;
    CREATE POLICY "strategy_attachments_owner_select"
      ON storage.objects
      FOR SELECT
      TO authenticated
      USING (
        bucket_id = 'strategy-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "strategy_attachments_owner_insert" ON storage.objects;
    CREATE POLICY "strategy_attachments_owner_insert"
      ON storage.objects
      FOR INSERT
      TO authenticated
      WITH CHECK (
        bucket_id = 'strategy-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "strategy_attachments_owner_update" ON storage.objects;
    CREATE POLICY "strategy_attachments_owner_update"
      ON storage.objects
      FOR UPDATE
      TO authenticated
      USING (
        bucket_id = 'strategy-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      )
      WITH CHECK (
        bucket_id = 'strategy-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );

    DROP POLICY IF EXISTS "strategy_attachments_owner_delete" ON storage.objects;
    CREATE POLICY "strategy_attachments_owner_delete"
      ON storage.objects
      FOR DELETE
      TO authenticated
      USING (
        bucket_id = 'strategy-attachments'
        AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
      );
  END IF;
END;
$$;

COMMIT;
