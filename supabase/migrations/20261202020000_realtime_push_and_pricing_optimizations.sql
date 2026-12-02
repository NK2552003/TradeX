-- Forward-only migration:
--   1. Event-driven push-dispatch (replaces unconditional * * * * * pg_cron
--      polling with an AFTER INSERT statement trigger + coalesced rate guard
--      and a conditional 10-minute retry sweep that skips HTTP calls when idle).
--   2. Move public.community_posts live feed updates from postgres_changes
--      (O(N) RLS fanout & high realtime.list_changes CPU) to lightweight
--      Realtime Broadcast ('community:feed_updates').
--   3. Add stock_details.detail_hash for diff-based market sync upserts.
--   4. Update public.pricing_catalogues ('default') with complete feature
--      comparison tables across all active AlphaJournal capabilities.
--
-- Rollback / remediation notes:
--   DROP TRIGGER IF EXISTS trigger_dispatch_push_on_insert ON public.push_deliveries;
--   DROP FUNCTION IF EXISTS private.on_push_delivery_queued();
--   DROP FUNCTION IF EXISTS private.dispatch_pending_push(integer);
--   DROP TABLE IF EXISTS private.push_dispatch_state;
--   DROP INDEX IF EXISTS public.idx_push_deliveries_pending_available;
--   DROP TRIGGER IF EXISTS broadcast_community_post_event ON public.community_posts;
--   DROP FUNCTION IF EXISTS private.broadcast_community_post_event();
--   ALTER PUBLICATION supabase_realtime ADD TABLE public.community_posts;
--   ALTER TABLE public.stock_details DROP COLUMN IF EXISTS detail_hash;

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Event-driven push-dispatch + conditional 10-minute retry safety net
-- ---------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS private;

CREATE INDEX IF NOT EXISTS idx_push_deliveries_pending_available
  ON public.push_deliveries (available_at)
  WHERE completed_at IS NULL AND attempts < 6;

CREATE TABLE IF NOT EXISTS private.push_dispatch_state (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  last_triggered_at timestamptz NOT NULL DEFAULT '-infinity'
);

INSERT INTO private.push_dispatch_state (singleton, last_triggered_at)
VALUES (true, '-infinity')
ON CONFLICT (singleton) DO NOTHING;

REVOKE ALL ON TABLE private.push_dispatch_state FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.dispatch_pending_push(
  p_min_interval_seconds integer DEFAULT 10
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_url text;
  v_secret text;
  v_interval interval := make_interval(secs => GREATEST(0, COALESCE(p_min_interval_seconds, 10)));
  v_updated boolean := false;
BEGIN
  -- Fast O(1) partial-index check: do zero HTTP/Vault work when queue is empty.
  IF NOT EXISTS (
    SELECT 1
    FROM public.push_deliveries
    WHERE completed_at IS NULL
      AND available_at <= now()
      AND attempts < 6
    LIMIT 1
  ) THEN
    RETURN false;
  END IF;

  -- Skip gracefully in local/CI Postgres environments without Vault or pg_net.
  IF to_regclass('vault.decrypted_secrets') IS NULL
     OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.pg_proc p
       JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'net' AND p.proname = 'http_post'
     ) THEN
    RETURN false;
  END IF;

  -- Non-blocking transaction advisory lock coalesces burst inserts without
  -- stalling concurrent notification or chat-message transactions.
  IF NOT pg_catalog.pg_try_advisory_xact_lock(728194651) THEN
    RETURN false;
  END IF;

  EXECUTE $q$
    SELECT decrypted_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_dispatch_url'
    LIMIT 1
  $q$ INTO v_url;

  EXECUTE $q$
    SELECT decrypted_secret
    FROM vault.decrypted_secrets
    WHERE name = 'push_dispatch_secret'
    LIMIT 1
  $q$ INTO v_secret;

  IF v_url IS NULL OR btrim(v_url) = '' OR v_secret IS NULL OR btrim(v_secret) = '' THEN
    RETURN false;
  END IF;

  UPDATE private.push_dispatch_state
  SET last_triggered_at = now()
  WHERE singleton = true
    AND (
      v_interval = interval '0 seconds'
      OR last_triggered_at <= now() - v_interval
    )
  RETURNING true INTO v_updated;

  IF COALESCE(v_updated, false) IS NOT TRUE THEN
    RETURN false;
  END IF;

  EXECUTE $q$
    SELECT net.http_post(
      url := $1,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-push-secret', $2
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 60000
    )
  $q$ USING v_url, v_secret;

  RETURN true;
EXCEPTION
  WHEN OTHERS THEN
    -- Never fail an upstream notification/chat insert because of pg_net dispatch.
    RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION private.dispatch_pending_push(integer) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.on_push_delivery_queued()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  PERFORM private.dispatch_pending_push(10);
  RETURN NULL;
EXCEPTION
  WHEN OTHERS THEN
    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION private.on_push_delivery_queued() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trigger_dispatch_push_on_insert ON public.push_deliveries;
CREATE TRIGGER trigger_dispatch_push_on_insert
  AFTER INSERT ON public.push_deliveries
  FOR EACH STATEMENT
  EXECUTE FUNCTION private.on_push_delivery_queued();

-- Replace the high-frequency * * * * * polling cron with a conditional
-- 10-minute retry sweep that makes 0 HTTP requests when no deliveries are due.
DO $$
DECLARE
  v_job_id bigint;
BEGIN
  IF to_regclass('cron.job') IS NOT NULL
     AND EXISTS (
       SELECT 1
       FROM pg_catalog.pg_proc p
       JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'cron' AND p.proname = 'schedule'
     ) THEN
    FOR v_job_id IN
      EXECUTE $q$SELECT jobid FROM cron.job WHERE jobname = 'deliver-private-push'$q$
    LOOP
      EXECUTE 'SELECT cron.unschedule($1)' USING v_job_id;
    END LOOP;

    EXECUTE $q$
      SELECT cron.schedule(
        'deliver-private-push',
        '*/10 * * * *',
        'SELECT private.dispatch_pending_push(0);'
      )
    $q$;
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    -- Allow migration to succeed in environments without pg_cron privileges.
    NULL;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Switch public.community_posts live feed updates to Realtime Broadcast
--    Eliminates unfiltered postgres_changes WAL polling & O(N) RLS fanout on
--    every like/comment/view counter update while keeping instant new-post
--    pills via lightweight header broadcasts on 'community:feed_updates'.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.broadcast_community_post_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_event text;
  v_payload jsonb;
BEGIN
  IF to_regprocedure('realtime.send(jsonb,text,text,boolean)') IS NULL THEN
    RETURN NULL;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF COALESCE(OLD.is_public, false) IS NOT TRUE THEN
      RETURN NULL;
    END IF;
    v_event := 'post_deleted';
    v_payload := jsonb_build_object(
      'event_type', 'DELETE',
      'id', OLD.id,
      'author_id', OLD.author_id,
      'is_public', false,
      'moderation_status', OLD.moderation_status,
      'created_at', OLD.created_at
    );
  ELSIF TG_OP = 'INSERT' THEN
    IF COALESCE(NEW.is_public, false) IS NOT TRUE
       OR COALESCE(lower(btrim(NEW.moderation_status)), 'approved') <> 'approved' THEN
      RETURN NULL;
    END IF;
    v_event := 'post_published';
    v_payload := jsonb_build_object(
      'event_type', 'INSERT',
      'id', NEW.id,
      'author_id', NEW.author_id,
      'is_public', true,
      'moderation_status', NEW.moderation_status,
      'created_at', NEW.created_at
    );
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.is_public IS NOT DISTINCT FROM NEW.is_public
       AND OLD.moderation_status IS NOT DISTINCT FROM NEW.moderation_status THEN
      RETURN NULL;
    END IF;
    IF COALESCE(NEW.is_public, false) IS TRUE
       AND COALESCE(lower(btrim(NEW.moderation_status)), 'approved') = 'approved' THEN
      v_event := 'post_published';
    ELSE
      v_event := 'post_deleted';
    END IF;
    v_payload := jsonb_build_object(
      'event_type', 'UPDATE',
      'id', NEW.id,
      'author_id', NEW.author_id,
      'is_public', COALESCE(NEW.is_public, false),
      'moderation_status', NEW.moderation_status,
      'created_at', NEW.created_at
    );
  ELSE
    RETURN NULL;
  END IF;

  EXECUTE 'SELECT realtime.send($1, $2, $3, $4)'
    USING v_payload, v_event, 'community:feed_updates', false;

  RETURN NULL;
EXCEPTION
  WHEN OTHERS THEN
    -- Never block post writes if Realtime broadcast is temporarily unavailable.
    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION private.broadcast_community_post_event() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS broadcast_community_post_event ON public.community_posts;
CREATE TRIGGER broadcast_community_post_event
  AFTER INSERT OR UPDATE OF is_public, moderation_status OR DELETE
  ON public.community_posts
  FOR EACH ROW
  EXECUTE FUNCTION private.broadcast_community_post_event();

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'community_posts'
  ) THEN
    ALTER PUBLICATION supabase_realtime DROP TABLE public.community_posts;
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    NULL;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Content-hash column on public.stock_details for diff-based market sync
-- ---------------------------------------------------------------------------
ALTER TABLE public.stock_details
  ADD COLUMN IF NOT EXISTS detail_hash text;

-- ---------------------------------------------------------------------------
-- 4. Update public.pricing_catalogues ('default') with full comparison table
-- ---------------------------------------------------------------------------
UPDATE public.pricing_catalogues catalogue_row
SET catalogue = catalogue_row.catalogue || jsonb_build_object(
  'plans', (
    SELECT jsonb_agg(
      CASE plan->>'tier'
        WHEN 'free' THEN plan || jsonb_build_object(
          'subtitle', 'Community access, core calculators, offline cache & delta sync, and bounded market previews',
          'tagline', 'Community access, core calculators, offline cache & delta sync, and bounded market previews',
          'features_summary', jsonb_build_array(
            'Up to 3 research notes & 15 logged trades',
            '1 active playbook, 1 watchlist & 3 price alerts',
            'Up to 2 community posts/day & 10 replies/day',
            'Up to 5 AI Copilot prompts per month',
            'Core trading calculators & bounded Community market previews',
            'Instant offline cache, live delta sync & cross-subdomain SSO',
            'Ad-supported · No private Messages or full Market Intelligence'
          ),
          'features', jsonb_build_array(
            'Up to 3 research notes & 15 logged trades',
            '1 active playbook, 1 watchlist & 3 price alerts',
            'Up to 2 community posts/day & 10 replies/day',
            'Up to 5 AI Copilot prompts per month',
            'Core trading calculators & bounded Community market previews',
            'Instant offline cache, live delta sync & cross-subdomain SSO',
            'Ad-supported · No private Messages or full Market Intelligence'
          )
        )
        WHEN 'premium' THEN plan || jsonb_build_object(
          'subtitle', 'Full Market Intelligence, encrypted private Messages, advanced calculators, ad-free experience, and expanded quotas',
          'tagline', 'Full Market Intelligence, encrypted private Messages, advanced calculators, ad-free experience, and expanded quotas',
          'features_summary', jsonb_build_array(
            'Up to 25 research notes & 100 logged trades',
            'Up to 3 active playbooks, 5 watchlists & 25 price alerts',
            'Up to 15 community posts/day & 50 replies/day',
            'Up to 20 AI Copilot prompts per month',
            'Full Market Intelligence, World Indices & Screeners',
            'Encrypted Private Messages (E2EE) & push alerts',
            'All core & advanced calculators · Ad-free across every surface'
          ),
          'features', jsonb_build_array(
            'Up to 25 research notes & 100 logged trades',
            'Up to 3 active playbooks, 5 watchlists & 25 price alerts',
            'Up to 15 community posts/day & 50 replies/day',
            'Up to 20 AI Copilot prompts per month',
            'Full Market Intelligence, World Indices & Screeners',
            'Encrypted Private Messages (E2EE) & push alerts',
            'All core & advanced calculators · Ad-free across every surface'
          )
        )
        WHEN 'enterprise' THEN plan || jsonb_build_object(
          'subtitle', 'Everything in Basic plus CSV/PDF exports, advanced backtesting, expectancy analytics, and institutional-scale quotas',
          'tagline', 'Everything in Basic plus CSV/PDF exports, advanced backtesting, expectancy analytics, and institutional-scale quotas',
          'features_summary', jsonb_build_array(
            'Everything in Basic, including Markets, E2EE Messages & ad-free UX',
            'Up to 10,000 research notes & 50,000 logged trades',
            'Up to 250 playbooks, 100 watchlists & 500 price alerts',
            'Up to 100 community posts/day & 500 replies/day',
            'Up to 5,000 AI Copilot prompts per month',
            'CSV & PDF performance exports + advanced backtesting & analytics'
          ),
          'features', jsonb_build_array(
            'Everything in Basic, including Markets, E2EE Messages & ad-free UX',
            'Up to 10,000 research notes & 50,000 logged trades',
            'Up to 250 playbooks, 100 watchlists & 500 price alerts',
            'Up to 100 community posts/day & 500 replies/day',
            'Up to 5,000 AI Copilot prompts per month',
            'CSV & PDF performance exports + advanced backtesting & analytics'
          )
        )
        ELSE plan
      END
      ORDER BY plan_ordinality
    )
    FROM jsonb_array_elements(catalogue_row.catalogue->'plans')
      WITH ORDINALITY AS plans(plan, plan_ordinality)
  ),
  'categories', jsonb_build_array(
    jsonb_build_object(
      'id', 'workspace_journaling',
      'name', 'Workspace, Journaling & Playbooks',
      'rows', jsonb_build_array(
        jsonb_build_object(
          'id', 'notes',
          'title', 'Research Notes',
          'tooltip', 'Rich markdown research notes with chart embeds and trade cross-links.',
          'free_value', '3',
          'pro_value', '25',
          'enterprise_value', '10,000',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'trades',
          'title', 'Logged Journal Trades',
          'tooltip', 'Structured trade logs with R-multiple, screenshots, tags, and reviews.',
          'free_value', '15',
          'pro_value', '100',
          'enterprise_value', '50,000',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'live_playbooks',
          'title', 'Live Strategy Playbooks',
          'tooltip', 'Active strategy playbooks linked to trades and public thesis posts.',
          'free_value', '1',
          'pro_value', '3',
          'enterprise_value', '250',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'watchlists',
          'title', 'Custom Watchlists',
          'tooltip', 'Saved symbol groups synced across devices.',
          'free_value', '1',
          'pro_value', '5',
          'enterprise_value', '100',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'alerts',
          'title', 'Active Price Alerts',
          'tooltip', 'Threshold alerts delivered in-app and via web/mobile push.',
          'free_value', '3',
          'pro_value', '25',
          'enterprise_value', '500',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'pdf_export',
          'title', 'PDF & CSV Performance Exports',
          'tooltip', 'Download trade history, equity curves, and tax-ready CSV/PDF reports.',
          'free_value', false,
          'pro_value', false,
          'enterprise_value', true,
          'is_boolean', true
        ),
        jsonb_build_object(
          'id', 'advanced_backtest',
          'title', 'Advanced Backtesting & Analytics',
          'tooltip', 'Deep expectancy, drawdown breakdown, and strategy backtest analytics.',
          'free_value', false,
          'pro_value', false,
          'enterprise_value', true,
          'is_boolean', true
        )
      )
    ),
    jsonb_build_object(
      'id', 'markets_calculators_ai',
      'name', 'Market Intelligence, Calculators & AI Copilot',
      'rows', jsonb_build_array(
        jsonb_build_object(
          'id', 'market_intelligence',
          'title', 'Market Intelligence Workspace',
          'tooltip', 'Free gets bounded Community sidebar previews; Basic & Pro unlock full Market Intelligence, screeners, and instrument research.',
          'free_value', 'Limited Community previews',
          'pro_value', 'Full workspace & screeners',
          'enterprise_value', 'Full workspace & screeners',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'world_indices_assets',
          'title', 'World Indices, Commodities & Crypto',
          'tooltip', 'Consolidated live market tables for global indices, commodities, FX, yields, and crypto.',
          'free_value', 'Preview only',
          'pro_value', 'Included',
          'enterprise_value', 'Included',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'calculators',
          'title', 'Trading & Risk Calculators',
          'tooltip', 'Free includes core position-sizing & R:R calculators; Basic & Pro unlock options, Black-Scholes, forex, margin, and tax tools.',
          'free_value', 'Core calculators',
          'pro_value', 'All core & advanced tools',
          'enterprise_value', 'All core & advanced tools',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'ai_queries_per_month',
          'title', 'AI Copilot Prompts / Month',
          'tooltip', 'Multi-provider AI across trade analysis, chat, voice, and note refactoring.',
          'free_value', '5 / mo',
          'pro_value', '20 / mo',
          'enterprise_value', '5,000 / mo',
          'is_boolean', false
        )
      )
    ),
    jsonb_build_object(
      'id', 'community_messaging',
      'name', 'Community Threads & Private Messaging',
      'rows', jsonb_build_array(
        jsonb_build_object(
          'id', 'community_posts_per_day',
          'title', 'Community Posts / Day',
          'tooltip', 'Publish trade setups, theses, polls, charts, and articles on AlphaJournal Community.',
          'free_value', '2 / day',
          'pro_value', '15 / day',
          'enterprise_value', '100 / day',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'community_comments_per_day',
          'title', 'Threaded Replies & Comments / Day',
          'tooltip', 'Join threaded discussions, nested replies, and setup reviews.',
          'free_value', '10 / day',
          'pro_value', '50 / day',
          'enterprise_value', '500 / day',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'private_messages',
          'title', 'Encrypted Private Messages (E2EE)',
          'tooltip', 'End-to-end encrypted direct messaging with traders and push notifications. Not enabled on Free accounts.',
          'free_value', false,
          'pro_value', true,
          'enterprise_value', true,
          'is_boolean', true
        ),
        jsonb_build_object(
          'id', 'ad_free',
          'title', 'Ad-Free Experience',
          'tooltip', 'Zero promotional slots across Community feed, sidebars, and public views.',
          'free_value', false,
          'pro_value', true,
          'enterprise_value', true,
          'is_boolean', true
        )
      )
    ),
    jsonb_build_object(
      'id', 'sync_performance_security',
      'name', 'Sync, Offline Cache & Account Security',
      'rows', jsonb_build_array(
        jsonb_build_object(
          'id', 'offline_stale_cache',
          'title', 'Instant Offline Cache & Delta Sync',
          'tooltip', 'Instant reopen from local stale-while-revalidate cache with lightweight delta updates for new posts, replies, and stories.',
          'free_value', true,
          'pro_value', true,
          'enterprise_value', true,
          'is_boolean', true
        ),
        jsonb_build_object(
          'id', 'smart_cdn_media',
          'title', 'Smart CDN Media Delivery',
          'tooltip', 'Automatic WebP compression and Smart CDN edge caching for crisp, fast chart and attachment loading.',
          'free_value', 'Standard',
          'pro_value', 'High-res WebP',
          'enterprise_value', 'Priority CDN & archive',
          'is_boolean', false
        ),
        jsonb_build_object(
          'id', 'multi_device_sessions',
          'title', 'Cross-Subdomain SSO & Device Controls',
          'tooltip', 'Single sign-on across Workspace & Community with active session tracking and remote sign-out.',
          'free_value', true,
          'pro_value', true,
          'enterprise_value', true,
          'is_boolean', true
        ),
        jsonb_build_object(
          'id', 'billing_gst',
          'title', 'GST-Inclusive INR Billing & Invoices',
          'tooltip', 'Transparent INR pricing inclusive of 18% GST with itemized receipts via Razorpay.',
          'free_value', 'Free forever',
          'pro_value', '₹299/mo · ₹2,868/yr',
          'enterprise_value', '₹499/mo · ₹4,788/yr',
          'is_boolean', false
        )
      )
    )
  ),
  'footer_disclaimer',
    'Prices in INR (₹) inclusive of 18% GST. Free includes bounded Community previews, core calculators, and instant offline cache. Full Market Intelligence, E2EE Private Messages, and ad-free UX require Basic or Pro.',
  'copy', COALESCE(catalogue_row.catalogue->'copy', '{}'::jsonb) || jsonb_build_object(
    'description', 'Compare every workspace quota, Market Intelligence tool, E2EE messaging feature, AI allowance, and sync capability across Free, Basic, and Pro.'
  )
),
updated_at = now()
WHERE id = 'default';

COMMIT;
