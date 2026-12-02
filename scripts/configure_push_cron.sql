-- Run once after configuring Supabase Cron, pg_net and Vault.
-- First create Vault secrets named push_dispatch_url (the full Edge function URL)
-- and push_dispatch_secret (the same random value as PUSH_DISPATCH_SECRET).
-- Do not place literal secrets in this committed file.
--
-- Primary delivery is event-driven via trigger_dispatch_push_on_insert on
-- public.push_deliveries (which calls private.dispatch_pending_push(10)).
-- This low-frequency 10-minute safety-net sweep only invokes push-dispatch when
-- due/retryable rows exist (0 HTTP calls when the queue is empty).
select cron.schedule(
  'deliver-private-push',
  '*/10 * * * *',
  $$select private.dispatch_pending_push(0);$$
);
