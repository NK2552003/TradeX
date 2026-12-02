const {test} = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {resolve} = require('node:path');

const migrationSql = readFileSync(
  resolve(
    __dirname,
    '../../supabase/migrations/20261202020000_realtime_push_and_pricing_optimizations.sql',
  ),
  'utf8',
);

const pushCronSql = readFileSync(
  resolve(__dirname, '../../scripts/configure_push_cron.sql'),
  'utf8',
);

test('push-dispatch uses event-driven insert trigger + conditional 10m retry sweep instead of every-minute polling', () => {
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_push_deliveries_pending_available/);
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION private\.dispatch_pending_push/);
  assert.match(migrationSql, /pg_try_advisory_xact_lock/);
  assert.match(migrationSql, /REVOKE ALL ON FUNCTION private\.dispatch_pending_push\(integer\) FROM PUBLIC, anon, authenticated/);
  assert.match(migrationSql, /CREATE TRIGGER trigger_dispatch_push_on_insert[\s\S]+AFTER INSERT ON public\.push_deliveries[\s\S]+FOR EACH STATEMENT/);
  assert.match(migrationSql, /'\*\/10 \* \* \* \*'/);
  assert.doesNotMatch(pushCronSql, /'\* \* \* \* \*'/);
  assert.match(pushCronSql, /'\*\/10 \* \* \* \*'/);
  assert.match(pushCronSql, /private\.dispatch_pending_push\(0\)/);
});

test('community_posts moves live feed notifications to Realtime Broadcast and drops table from supabase_realtime', () => {
  assert.match(migrationSql, /CREATE OR REPLACE FUNCTION private\.broadcast_community_post_event/);
  assert.match(migrationSql, /'community:feed_updates'/);
  assert.match(migrationSql, /ALTER PUBLICATION supabase_realtime DROP TABLE public\.community_posts/);
  assert.match(migrationSql, /REVOKE ALL ON FUNCTION private\.broadcast_community_post_event\(\) FROM PUBLIC, anon, authenticated/);
});

test('stock_details adds detail_hash column for diff-based market sync upserts', () => {
  assert.match(migrationSql, /ALTER TABLE public\.stock_details[\s\S]+ADD COLUMN IF NOT EXISTS detail_hash text/);
});

test('pricing_catalogues updates default catalogue with all four comparison categories', () => {
  assert.match(migrationSql, /'id', 'workspace_journaling'/);
  assert.match(migrationSql, /'id', 'markets_calculators_ai'/);
  assert.match(migrationSql, /'id', 'community_messaging'/);
  assert.match(migrationSql, /'id', 'sync_performance_security'/);
  assert.match(migrationSql, /'id', 'private_messages'/);
  assert.match(migrationSql, /'id', 'ad_free'/);
  assert.match(migrationSql, /'id', 'offline_stale_cache'/);
  assert.match(migrationSql, /'id', 'world_indices_assets'/);
});
