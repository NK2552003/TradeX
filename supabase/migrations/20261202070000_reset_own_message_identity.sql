-- ============================================================================
-- Migration: 20261202070000_reset_own_message_identity.sql
-- Purpose:
--   Allow an authenticated account owner who forgot their E2EE recovery
--   passphrase to explicitly reset their own encrypted messaging / AI
--   workspace identity via an owner-scoped RPC (`public.reset_own_message_identity`),
--   while continuing to block arbitrary direct UPDATEs of public_key /
--   signing_key on `public.message_identities`.
--
-- Rollback notes:
--   DROP FUNCTION IF EXISTS public.reset_own_message_identity(text, text, text, jsonb);
--   Restore `private.enforce_immutable_message_identity_keys()` from
--   `20261115141500_message_identity_rekey.sql`.
-- ============================================================================

-- 1. Keep direct table UPDATEs of public_key / signing_key forbidden while
--    allowing explicit transaction-scoped owner resets via the RPC below.
CREATE OR REPLACE FUNCTION private.enforce_immutable_message_identity_keys()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
    RAISE EXCEPTION 'Message identity owner is immutable.'
      USING ERRCODE = '42501';
  END IF;

  IF (NEW.public_key IS DISTINCT FROM OLD.public_key
      OR NEW.signing_key IS DISTINCT FROM OLD.signing_key)
     AND COALESCE(
       NULLIF(current_setting('alphajournal.allow_identity_reset', true), ''),
       'off'
     ) <> 'on' THEN
    RAISE EXCEPTION 'Message identity public keys are immutable.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.enforce_immutable_message_identity_keys()
  FROM PUBLIC, anon, authenticated;

-- 2. Owner-scoped RPC to atomically rotate message_identities +
--    message_public_keys and clear unreadable self-encrypted AI workspace state.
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
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  IF p_public_key IS NULL OR length(p_public_key) <> 44 THEN
    RAISE EXCEPTION 'Invalid public_key length'
      USING ERRCODE = '22023';
  END IF;

  IF p_signing_key IS NULL OR length(p_signing_key) <> 44 THEN
    RAISE EXCEPTION 'Invalid signing_key length'
      USING ERRCODE = '22023';
  END IF;

  IF p_salt IS NULL OR length(trim(p_salt)) = 0 THEN
    RAISE EXCEPTION 'Invalid salt'
      USING ERRCODE = '22023';
  END IF;

  IF p_backup IS NULL
     OR jsonb_typeof(p_backup) <> 'object'
     OR COALESCE(length(p_backup->>'n'), 0) = 0
     OR COALESCE(length(p_backup->>'c'), 0) = 0
     OR COALESCE(length(p_backup->>'t'), 0) = 0 THEN
    RAISE EXCEPTION 'Invalid encrypted backup envelope'
      USING ERRCODE = '22023';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.message_identities WHERE user_id = v_uid
  ) THEN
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
      SET
        public_key = EXCLUDED.public_key,
        signing_key = EXCLUDED.signing_key;
  ELSE
    DELETE FROM public.message_public_keys WHERE user_id = v_uid;
    INSERT INTO public.message_identities (
      user_id,
      public_key,
      signing_key,
      salt,
      backup,
      created_at
    ) VALUES (
      v_uid,
      p_public_key,
      p_signing_key,
      p_salt,
      p_backup,
      v_now
    );
  END IF;

  -- Previous self-encrypted AI workspace ciphertext cannot be decrypted under
  -- the rotated key; clear it so Copilot starts cleanly without MAC failures.
  IF to_regclass('public.copilot_workspaces') IS NOT NULL THEN
    DELETE FROM public.copilot_workspaces WHERE user_id = v_uid;
  END IF;

  RETURN jsonb_build_object(
    'user_id', v_uid,
    'reset_at', v_now
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reset_own_message_identity(text, text, text, jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reset_own_message_identity(text, text, text, jsonb)
  TO authenticated;
