-- ============================================================================
-- Migration: 20261202060000_oauth_dob_backfill_and_news_index_polish.sql
-- Purpose:
--   1. Backfill user_legal_consents.date_of_birth inside
--      public.complete_legal_onboarding() when prior OAuth signup consent rows
--      already exist with NULL date_of_birth.
--   2. Add (published_at DESC NULLS LAST, id DESC) index on news_articles so
--      community_market_preview() uses a pure Index Scan instead of a Seq Scan,
--      and drop the superseded idx_news_published index.
--   3. Drop the 4 remaining duplicate indexes detected on live retest.
--   4. Run tradex_private.prune_operational_history() once immediately to
--      reclaim the 13 MB cron.job_run_details backlog.
--
-- Safe to run directly in the Supabase SQL Editor or via `supabase db push`.
-- ============================================================================

-- 1. Ensure complete_legal_onboarding backfills date_of_birth on existing rows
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
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- DPDP Act, 2023 Section 9 & Indian Contract Act, 1872 Section 11: must be 18+
  IF p_date_of_birth IS NULL
     OR p_date_of_birth > (current_date - interval '18 years')::date
     OR p_date_of_birth < date '1900-01-01' THEN
    RAISE EXCEPTION 'You must be at least 18 years old to use AlphaJournal under the DPDP Act, 2023 and Indian Contract Act, 1872'
      USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid
      AND consent_type = 'terms_of_service'
      AND document_version = v_terms_ver
      AND status = 'accepted'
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
    WHERE user_id = v_uid
      AND consent_type = 'terms_of_service'
      AND document_version = v_terms_ver
      AND status = 'accepted'
      AND date_of_birth IS NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid
      AND consent_type = 'privacy_policy'
      AND document_version = v_privacy_ver
      AND status = 'accepted'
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
    WHERE user_id = v_uid
      AND consent_type = 'privacy_policy'
      AND document_version = v_privacy_ver
      AND status = 'accepted'
      AND date_of_birth IS NULL;
  END IF;

  UPDATE public.profiles
  SET
    date_of_birth = p_date_of_birth,
    age_verified_at = v_now,
    terms_accepted_at = COALESCE(terms_accepted_at, v_now),
    terms_version = v_terms_ver,
    privacy_policy_accepted_at = COALESCE(privacy_policy_accepted_at, v_now),
    privacy_policy_version = v_privacy_ver,
    legal_consent_revoked_at = NULL,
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

-- 2. Enable pure Index Scan for community_market_preview() & latest news feeds
CREATE INDEX IF NOT EXISTS idx_news_articles_published_nulls_last_id_desc
  ON public.news_articles (published_at DESC NULLS LAST, id DESC);
DROP INDEX IF EXISTS public.idx_news_published;

-- 3. Drop the 4 remaining duplicate indexes
DROP INDEX IF EXISTS public.idx_ai_insight_requests_user_requested_desc;
DROP INDEX IF EXISTS public.idx_live_room_messages_room_created;
DROP INDEX IF EXISTS public.idx_unified_comments_entity_created_asc;
DROP INDEX IF EXISTS public.idx_stock_quotes_change_pct_asc;

-- 4. Immediately reclaim historical cron.job_run_details & runtime logs
DO $$
BEGIN
  IF to_regprocedure('tradex_private.prune_operational_history()') IS NOT NULL THEN
    PERFORM tradex_private.prune_operational_history();
  END IF;
END $$;
