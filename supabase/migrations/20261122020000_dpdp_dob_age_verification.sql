-- Forward-only migration: DPDP Act, 2023 Section 9 (18+ Age Verification) & OAuth Legal Onboarding
-- Adds date_of_birth and age_verified_at to public.profiles, updates signup provisioning to capture
-- DOB metadata, and provides an atomic server-validated complete_legal_onboarding RPC for Google OAuth
-- and returning signups.
--
-- Rollback / remediation notes:
--   DROP FUNCTION IF EXISTS public.complete_legal_onboarding(date, text, text, text);
--   ALTER TABLE public.user_legal_consents DROP COLUMN IF EXISTS date_of_birth;
--   ALTER TABLE public.profiles
--     DROP COLUMN IF EXISTS age_verified_at,
--     DROP COLUMN IF EXISTS date_of_birth;

BEGIN;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS date_of_birth date,
  ADD COLUMN IF NOT EXISTS age_verified_at timestamptz;

ALTER TABLE public.user_legal_consents
  ADD COLUMN IF NOT EXISTS date_of_birth date;

-- Server-validated RPC for completing Date of Birth (18+) + DPDP Act legal consent
-- after Google OAuth sign-in or onboarding.
CREATE OR REPLACE FUNCTION public.complete_legal_onboarding(
  p_date_of_birth date,
  p_terms_version text DEFAULT 'Rev 2026.2-INR (2026-11-21)',
  p_privacy_version text DEFAULT 'DPDP-2023-v2 (2026-11-22)',
  p_source text DEFAULT 'oauth_signup'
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
END $$;

REVOKE ALL ON FUNCTION public.complete_legal_onboarding(date, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_legal_onboarding(date, text, text, text) TO authenticated;

COMMIT;
