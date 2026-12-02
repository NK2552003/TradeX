const {test} = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {resolve} = require('node:path');

const migrationSql = readFileSync(
  resolve(
    __dirname,
    '../../supabase/migrations/20261202050000_db_cpu_memory_rls_rpc_and_index_optimization.sql',
  ),
  'utf8',
);

const pushDispatchTs = readFileSync(
  resolve(__dirname, '../../supabase/functions/push-dispatch/index.ts'),
  'utf8',
);

const aiChatTs = readFileSync(
  resolve(__dirname, '../../supabase/functions/ai-chat/index.ts'),
  'utf8',
);

const marketSyncWorkflow = readFileSync(
  resolve(__dirname, '../../.github/workflows/supabase-market-sync.yml'),
  'utf8',
);

test('SQL migration creates missing hot indexes with IF NOT EXISTS and guards long URL B-tree indexes', () => {
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_stock_quotes_change_pct_desc/);
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_stock_quotes_volume_desc/);
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_stock_price_history_date/);
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_community_comments_author_created/);
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_community_post_attachments_post_id/);
  assert.match(
    migrationSql,
    /CREATE INDEX IF NOT EXISTS idx_community_post_attachments_url[\s\S]+length\(url\) < 2048/,
  );
  assert.match(
    migrationSql,
    /CREATE INDEX IF NOT EXISTS idx_chat_attachments_url[\s\S]+length\(url\) < 2048/,
  );
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_chat_threads_last_message_at/);
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_notifications_user_unread/);
  assert.match(migrationSql, /DROP INDEX IF EXISTS public\.idx_history_ticker_date/);
  assert.match(migrationSql, /DROP INDEX IF EXISTS public\.idx_news_articles_published_desc/);
  // PostgreSQL regex engine does not support lookbehinds.
  assert.doesNotMatch(migrationSql, /\(\?<!/);
});

test('SQL migration hoists market & chat RLS checks into InitPlans without weakening paid/ownership boundaries', () => {
  assert.match(
    migrationSql,
    /CREATE POLICY paid_market_read ON public\.%I[\s\S]+\(SELECT tradex_private\.has_paid_tier\(\(SELECT auth\.uid\(\)\)\) OR public\.is_user_admin\(\)\)/,
  );
  assert.match(
    migrationSql,
    /FOR INSERT TO authenticated WITH CHECK \(\(SELECT public\.is_user_admin\(\)\)\)/,
  );
  assert.match(
    migrationSql,
    /CREATE OR REPLACE FUNCTION tradex_private\.is_chat_member_only\(p_thread uuid\)/,
  );
  assert.match(
    migrationSql,
    /REVOKE ALL ON FUNCTION tradex_private\.is_chat_member_only\(uuid\) FROM PUBLIC, anon/,
  );
  assert.match(
    migrationSql,
    /GRANT EXECUTE ON FUNCTION tradex_private\.is_chat_member_only\(uuid\) TO authenticated/,
  );
  assert.match(
    migrationSql,
    /CREATE POLICY messages_read ON public\.chat_messages[\s\S]+\(SELECT tradex_private\.has_paid_tier\(\(SELECT auth\.uid\(\)\)\)\)[\s\S]+tradex_private\.is_chat_member_only\(thread_id\)/,
  );
});

test('SQL migration optimizes hot RPCs, triggers, Realtime WAL overhead, and retention pruning', () => {
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION public\.market_overview_payload\(\)/);
  assert.match(migrationSql, /WITH RECURSIVE distinct_tickers AS/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION public\.community_market_preview\(\)/);
  assert.match(migrationSql, /LIMIT 250/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION public\.enforce_published_customer_quota\(\)/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION tradex_private\.my_access\(\)/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION tradex_private\.account_activity\(p_destination text\)/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION tradex_private\.refresh_chat_preview\(\)/);
  assert.match(migrationSql, /WHEN v_body LIKE 'e2ee:v1:%' THEN 'Encrypted message'/);
  assert.match(migrationSql, /DROP TRIGGER IF EXISTS trigger_chat_thread_last_message ON public\.chat_messages/);
  assert.match(migrationSql, /ALTER TABLE IF EXISTS public\.community_posts REPLICA IDENTITY DEFAULT/);
  assert.match(migrationSql, /ALTER PUBLICATION supabase_realtime DROP TABLE public\.%I/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION tradex_private\.prune_operational_history\(\)/);
  assert.match(migrationSql, /prune-operational-history/);
});

test('Edge Functions batch queries and market sync CI caps Micro-compute parallelism', () => {
  assert.match(pushDispatchTs, /\.from\('push_subscriptions'\)[\s\S]+\.in\('id', subIds\)/);
  assert.match(pushDispatchTs, /\.from\('notifications'\)[\s\S]+\.in\('id', notifIds\)/);
  assert.match(pushDispatchTs, /\.from\('trader_preferences'\)[\s\S]+\.in\('user_id', userIds\)/);
  assert.match(pushDispatchTs, /\.from\('push_deliveries'\)\.update\(\{completed_at: nowIso\}\)\.in\('id', completedJobIds\)/);
  assert.match(aiChatTs, /\.from\('trader_notes'\)[\s\S]+\.in\('id', noteIds\)/);
  assert.match(aiChatTs, /\.from\('journal_entries'\)[\s\S]+\.in\('id', journalIds\)/);
  assert.match(aiChatTs, /\.from\('strategies'\)[\s\S]+\.in\('id', strategyIds\)/);
  assert.match(marketSyncWorkflow, /max-parallel:\s*2/);
});
