'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repoRoot = path.resolve(__dirname, '..', '..');
const migrationPath = path.join(
  repoRoot,
  'supabase',
  'migrations',
  '20261202030000_community_topics_audio_and_blocks_rls_fix.sql',
);

const sql = fs.readFileSync(migrationPath, 'utf8');

test('fixes blocks 42P01 by pinning search_path = public, pg_temp on feed delta & counter RPCs', () => {
  assert.match(
    sql,
    /ALTER\s+FUNCTION\s+public\.community_feed_delta_check\s*\([^)]*\)\s*SET\s+search_path\s*=\s*public,\s*pg_temp/i,
  );
  assert.match(
    sql,
    /ALTER\s+FUNCTION\s+public\.community_posts_counters_sync\s*\([^)]*\)\s*SET\s+search_path\s*=\s*public,\s*pg_temp/i,
  );
});

test('enables audio MIME types and >= 20 MB limit on community-attachments bucket', () => {
  assert.match(sql, /UPDATE\s+storage\.buckets/i);
  assert.match(sql, /id\s*=\s*'community-attachments'/i);
  assert.match(sql, /20971520/);
  for (const mime of ['audio/mpeg', 'audio/mp4', 'audio/wav', 'audio/ogg', 'audio/webm']) {
    assert.ok(sql.includes(mime), `Missing audio MIME type ${mime}`);
  }
});

test('adds community_posts.topic column and partial index', () => {
  assert.match(sql, /ALTER\s+TABLE\s+public\.community_posts[\s\S]*ADD\s+COLUMN\s+IF\s+NOT\s+EXISTS\s+topic\s+text/i);
  assert.match(sql, /idx_community_posts_topic_created_desc/i);
});

test('creates community_topics and community_topic_memberships with owner-aware RLS and revoked SECURITY DEFINER trigger', () => {
  assert.match(sql, /CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.community_topics/i);
  assert.match(sql, /CREATE\s+TABLE\s+IF\s+NOT\s+EXISTS\s+public\.community_topic_memberships/i);
  assert.match(sql, /ALTER\s+TABLE\s+public\.community_topics\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i);
  assert.match(sql, /ALTER\s+TABLE\s+public\.community_topic_memberships\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY/i);
  assert.match(sql, /WITH\s+CHECK\s*\(\s*user_id\s*=\s*\(\s*SELECT\s+auth\.uid\(\)\s*\)\s*\)/i);
  assert.match(sql, /USING\s*\(\s*user_id\s*=\s*\(\s*SELECT\s+auth\.uid\(\)\s*\)\s*\)/i);
  assert.match(sql, /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+private\.sync_community_topic_members_count\s*\(\)/i);
  assert.match(
    sql,
    /REVOKE\s+ALL\s+ON\s+FUNCTION\s+private\.sync_community_topic_members_count\(\)\s+FROM\s+PUBLIC,\s*anon,\s*authenticated/i,
  );
  // Ensure user_metadata is never used for authorization
  assert.doesNotMatch(sql, /user_metadata|raw_user_meta_data/i);
});
