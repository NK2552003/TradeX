-- Forward-only migration: DPDP Act, 2023 Legal Consent Audit Ledger & Revocation-to-Deletion Flow
-- Stores explicit Terms of Service & Privacy Policy acceptance timestamps/versions,
-- captures signup consent automatically via auth.users provisioning, and provides an atomic
-- consent withdrawal RPC that triggers account lock + deletion under DPDP Act, 2023 Section 6(4)-(6).
--
-- Rollback / remediation notes:
--   DROP FUNCTION IF EXISTS public.revoke_legal_consent_and_delete_account(text[], text, text, boolean);
--   DROP FUNCTION IF EXISTS public.record_legal_consent(text, text, text);
--   DROP TABLE IF EXISTS public.user_legal_consents;
--   ALTER TABLE public.profiles
--     DROP COLUMN IF EXISTS legal_consent_revoked_at,
--     DROP COLUMN IF EXISTS privacy_policy_version,
--     DROP COLUMN IF EXISTS privacy_policy_accepted_at,
--     DROP COLUMN IF EXISTS terms_version,
--     DROP COLUMN IF EXISTS terms_accepted_at;

BEGIN;

-- 1. Convenience consent columns on public.profiles
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS terms_accepted_at timestamptz,
  ADD COLUMN IF NOT EXISTS terms_version text,
  ADD COLUMN IF NOT EXISTS privacy_policy_accepted_at timestamptz,
  ADD COLUMN IF NOT EXISTS privacy_policy_version text,
  ADD COLUMN IF NOT EXISTS legal_consent_revoked_at timestamptz;

-- 2. Immutable-style legal consent ledger table (DPDP Act, 2023 Section 6(10) proof of consent)
CREATE TABLE IF NOT EXISTS public.user_legal_consents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  consent_type text NOT NULL CHECK (consent_type IN ('terms_of_service', 'privacy_policy')),
  document_version text NOT NULL,
  legal_framework text NOT NULL DEFAULT 'DPDP_ACT_2023',
  status text NOT NULL DEFAULT 'accepted' CHECK (status IN ('accepted', 'revoked')),
  consent_source text NOT NULL DEFAULT 'signup',
  accepted_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz,
  revocation_reason text,
  deletion_request_id uuid REFERENCES public.account_deletion_requests(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS user_legal_consents_user_type_idx
  ON public.user_legal_consents (user_id, consent_type, created_at DESC);

CREATE INDEX IF NOT EXISTS user_legal_consents_deletion_idx
  ON public.user_legal_consents (deletion_request_id)
  WHERE deletion_request_id IS NOT NULL;

ALTER TABLE public.user_legal_consents ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.user_legal_consents FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.user_legal_consents TO authenticated;
GRANT ALL ON public.user_legal_consents TO service_role;

DROP POLICY IF EXISTS user_legal_consents_select_own ON public.user_legal_consents;
CREATE POLICY user_legal_consents_select_own
  ON public.user_legal_consents
  FOR SELECT
  TO authenticated
  USING (
    user_id = (select auth.uid())
    OR (
      to_regprocedure('tradex_private.is_admin()') IS NOT NULL
      AND tradex_private.is_admin()
    )
  );

-- 3. Update profile provisioning helper to persist signup consent metadata automatically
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
  v_terms_version text;
  v_privacy_version text;
  v_terms_accepted_at timestamptz;
  v_privacy_accepted_at timestamptz;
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

  BEGIN
    IF NULLIF(trim(v_meta->>'terms_accepted_at'), '') IS NOT NULL THEN
      v_terms_accepted_at := (v_meta->>'terms_accepted_at')::timestamptz;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_terms_accepted_at := now();
  END;

  BEGIN
    IF NULLIF(trim(v_meta->>'privacy_policy_accepted_at'), '') IS NOT NULL THEN
      v_privacy_accepted_at := (v_meta->>'privacy_policy_accepted_at')::timestamptz;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_privacy_accepted_at := now();
  END;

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

    BEGIN
      INSERT INTO public.profiles (
        id,
        handle,
        email,
        display_name,
        role,
        status,
        referral_code,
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
        v_avatar,
        v_terms_accepted_at,
        v_terms_version,
        v_privacy_accepted_at,
        v_privacy_version,
        now(),
        now()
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
        v_avatar,
        v_terms_accepted_at,
        v_terms_version,
        v_privacy_accepted_at,
        v_privacy_version,
        now(),
        now()
      )
      ON CONFLICT (id) DO NOTHING;
    END;
  END IF;

  -- Record DPDP Act legal consent ledger rows if signup included affirmative acceptance
  IF v_terms_accepted_at IS NOT NULL AND NOT EXISTS (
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
      v_terms_accepted_at
    );
  END IF;

  IF v_privacy_accepted_at IS NOT NULL AND NOT EXISTS (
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
      v_privacy_accepted_at
    );
  END IF;
END $$;

REVOKE ALL ON FUNCTION private.provision_profile_for_user(uuid) FROM PUBLIC, anon, authenticated;

-- 4. Authenticated RPC: record explicit Terms of Service & Privacy Policy acceptance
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
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_legal_consents
    WHERE user_id = v_uid
      AND consent_type = 'terms_of_service'
      AND document_version = v_terms_ver
      AND status = 'accepted'
  ) THEN
    INSERT INTO public.user_legal_consents (
      user_id, consent_type, document_version, legal_framework, status, consent_source, accepted_at
    ) VALUES (
      v_uid, 'terms_of_service', v_terms_ver, 'DPDP_ACT_2023', 'accepted', v_source, v_now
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
      user_id, consent_type, document_version, legal_framework, status, consent_source, accepted_at
    ) VALUES (
      v_uid, 'privacy_policy', v_privacy_ver, 'DPDP_ACT_2023', 'accepted', v_source, v_now
    );
  END IF;

  UPDATE public.profiles
  SET
    terms_accepted_at = COALESCE(terms_accepted_at, v_now),
    terms_version = v_terms_ver,
    privacy_policy_accepted_at = COALESCE(privacy_policy_accepted_at, v_now),
    privacy_policy_version = v_privacy_ver,
    legal_consent_revoked_at = NULL,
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
END $$;

REVOKE ALL ON FUNCTION public.record_legal_consent(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_legal_consent(text, text, text) TO authenticated;

-- 5. Authenticated RPC: revoke Privacy Policy / Terms of Service consent and trigger account deletion
CREATE OR REPLACE FUNCTION public.revoke_legal_consent_and_delete_account(
  p_consent_types text[] DEFAULT ARRAY['terms_of_service', 'privacy_policy'],
  p_reason text DEFAULT 'User withdrew Privacy Policy / Terms of Service consent under DPDP Act, 2023',
  p_data_purge_condition text DEFAULT 'immediate_purge',
  p_export_before_delete boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_types text[];
  v_reason text;
  v_deletion jsonb;
  v_deletion_id uuid;
  v_type text;
  v_updated_count integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- Filter to valid consent types; revoking either mandatory agreement revokes essential processing
  SELECT ARRAY(
    SELECT DISTINCT t
    FROM unnest(COALESCE(p_consent_types, ARRAY['terms_of_service', 'privacy_policy'])) AS t
    WHERE t IN ('terms_of_service', 'privacy_policy')
  ) INTO v_types;

  IF v_types IS NULL OR array_length(v_types, 1) IS NULL THEN
    RAISE EXCEPTION 'At least one valid consent type (terms_of_service or privacy_policy) is required' USING ERRCODE = '22023';
  END IF;

  v_reason := COALESCE(
    NULLIF(trim(p_reason), ''),
    'User withdrew Privacy Policy / Terms of Service consent under DPDP Act, 2023'
  );

  -- Invoke the canonical deletion request RPC so account lock, admin protection,
  -- and audit receipts follow the exact server-enforced deletion workflow.
  v_deletion := public.request_account_deletion_with_conditions(
    v_reason,
    'DPDP Act, 2023 Section 6(4) consent withdrawal for: ' || array_to_string(v_types, ', '),
    COALESCE(NULLIF(trim(p_data_purge_condition), ''), 'immediate_purge'),
    true,
    true,
    true,
    true,
    COALESCE(p_export_before_delete, false)
  );

  v_deletion_id := NULLIF(v_deletion->>'id', '')::uuid;

  FOREACH v_type IN ARRAY v_types LOOP
    UPDATE public.user_legal_consents
    SET
      status = 'revoked',
      revoked_at = v_now,
      revocation_reason = v_reason,
      deletion_request_id = v_deletion_id,
      updated_at = v_now
    WHERE user_id = v_uid
      AND consent_type = v_type
      AND status = 'accepted';

    GET DIAGNOSTICS v_updated_count = ROW_COUNT;

    -- Ensure legacy accounts without prior consent rows still get an explicit revocation audit entry
    IF v_updated_count = 0 THEN
      INSERT INTO public.user_legal_consents (
        user_id,
        consent_type,
        document_version,
        legal_framework,
        status,
        consent_source,
        accepted_at,
        revoked_at,
        revocation_reason,
        deletion_request_id
      ) VALUES (
        v_uid,
        v_type,
        CASE WHEN v_type = 'terms_of_service' THEN 'Rev 2026.2-INR (2026-11-21)' ELSE 'DPDP-2023-v2 (2026-11-22)' END,
        'DPDP_ACT_2023',
        'revoked',
        'settings_revocation',
        v_now,
        v_now,
        v_reason,
        v_deletion_id
      );
    END IF;
  END LOOP;

  UPDATE public.profiles
  SET
    legal_consent_revoked_at = v_now,
    updated_at = v_now
  WHERE id = v_uid;

  RETURN jsonb_build_object(
    'revoked_at', v_now,
    'revoked_consents', to_jsonb(v_types),
    'deletion_request', v_deletion
  );
END $$;

REVOKE ALL ON FUNCTION public.revoke_legal_consent_and_delete_account(text[], text, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_legal_consent_and_delete_account(text[], text, text, boolean) TO authenticated;

COMMIT;
