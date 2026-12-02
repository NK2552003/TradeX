const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.cwd();
const migrationPath = path.join(
  root,
  'supabase/migrations/20261202070000_reset_own_message_identity.sql',
);
const sql = fs.readFileSync(migrationPath, 'utf8');

test('reset_own_message_identity migration enforces strict auth.uid(), privileges, and immutability', () => {
  assert.match(sql, /CREATE OR REPLACE FUNCTION public\.reset_own_message_identity\(/);
  assert.match(sql, /SECURITY DEFINER[\s\S]*SET search_path = ''/);
  assert.match(sql, /v_uid uuid := auth\.uid\(\);/);
  assert.match(sql, /IF v_uid IS NULL THEN[\s\S]*ERRCODE = '42501'/);
  assert.match(
    sql,
    /REVOKE ALL ON FUNCTION public\.reset_own_message_identity\(text, text, text, jsonb\)\s+FROM PUBLIC, anon;/,
  );
  assert.match(
    sql,
    /GRANT EXECUTE ON FUNCTION public\.reset_own_message_identity\(text, text, text, jsonb\)\s+TO authenticated;/,
  );
  assert.match(
    sql,
    /REVOKE ALL ON FUNCTION private\.enforce_immutable_message_identity_keys\(\)\s+FROM PUBLIC, anon, authenticated;/,
  );
  assert.match(sql, /length\(p_public_key\) <> 44/);
  assert.match(sql, /length\(p_signing_key\) <> 44/);
  assert.match(sql, /DELETE FROM public\.copilot_workspaces WHERE user_id = v_uid;/);
  assert.match(sql, /set_config\('alphajournal\.allow_identity_reset', 'off', true\)/);
});

test('reset_own_message_identity executes safely in PGlite when available', async (t) => {
  let PGlite;
  try {
    ({ PGlite } = require('@electric-sql/pglite'));
  } catch (_) {
    t.skip('@electric-sql/pglite not installed in local NODE_PATH');
    return;
  }

  const db = new PGlite();
  try {
    await db.exec(`
      CREATE ROLE anon;
      CREATE ROLE authenticated;
      CREATE ROLE service_role BYPASSRLS;
      CREATE SCHEMA auth;
      CREATE SCHEMA storage;
      CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
        SELECT nullif(current_setting('test.uid', true), '')::uuid
      $$;
      GRANT USAGE ON SCHEMA auth TO authenticated;
      CREATE TABLE public.profiles(id uuid PRIMARY KEY);
      CREATE TABLE public.notifications(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, actor_id uuid, type text, category text NOT NULL, title text NOT NULL, body text, data jsonb, read_at timestamptz);
      CREATE TABLE public.chat_threads(id uuid PRIMARY KEY, last_message_preview text, last_message_at timestamptz, updated_at timestamptz);
      CREATE TABLE public.chat_participants(thread_id uuid, user_id uuid);
      CREATE TABLE public.chat_messages(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), thread_id uuid, sender_id uuid, body text, created_at timestamptz DEFAULT now());
      CREATE TABLE public.messages(content text);
      CREATE TABLE public.ai_messages(body text);
      CREATE TABLE public.copilot_workspaces(user_id uuid PRIMARY KEY, state jsonb);
      CREATE TABLE public.chat_attachments(id uuid);
      CREATE TABLE public.chat_shared_refs(id uuid);
      CREATE TABLE storage.buckets(id text, allowed_mime_types text[]);
      INSERT INTO public.profiles VALUES
        ('00000000-0000-0000-0000-000000000001'),
        ('00000000-0000-0000-0000-000000000002');
    `);
    await db.exec(
      fs.readFileSync(
        path.join(
          root,
          'supabase/migrations/20261115014637_private_messaging_and_web_push.sql',
        ),
        'utf8',
      ),
    );
    await db.exec(
      fs.readFileSync(
        path.join(
          root,
          'supabase/migrations/20261115141500_message_identity_rekey.sql',
        ),
        'utf8',
      ),
    );
    await db.exec(sql);

    const owner = '00000000-0000-0000-0000-000000000001';
    const peer = '00000000-0000-0000-0000-000000000002';

    // Anon cannot call reset_own_message_identity.
    const anonPriv = await db.query(
      "SELECT has_function_privilege('anon', 'public.reset_own_message_identity(text,text,text,jsonb)', 'EXECUTE') AS allowed",
    );
    assert.equal(anonPriv.rows[0].allowed, false);

    // Seed owner and peer identities + encrypted workspaces.
    await db.exec(`SET ROLE authenticated; SET test.uid = '${owner}';`);
    await db.query(
      'INSERT INTO public.message_identities(user_id,public_key,signing_key,salt,backup) VALUES ($1,$2,$3,$4,$5)',
      [owner, 'A'.repeat(44), 'B'.repeat(44), 'salt1', { n: 'n1', c: 'c1', t: 't1' }],
    );
    await db.exec(`RESET ROLE;`);
    await db.query(
      `INSERT INTO public.copilot_workspaces(user_id, state) VALUES ($1, '{"encrypted":"e2ee:v1:old"}'), ($2, '{"encrypted":"e2ee:v1:peer"}')`,
      [owner, peer],
    );
    await db.exec(`SET ROLE authenticated; SET test.uid = '${peer}';`);
    await db.query(
      'INSERT INTO public.message_identities(user_id,public_key,signing_key,salt,backup) VALUES ($1,$2,$3,$4,$5)',
      [peer, 'P'.repeat(44), 'Q'.repeat(44), 'saltp', { n: 'np', c: 'cp', t: 'tp' }],
    );

    // Direct table UPDATE of public_key must still be rejected.
    await db.exec(`SET test.uid = '${owner}';`);
    await assert.rejects(
      db.query('UPDATE public.message_identities SET public_key = $1 WHERE user_id = $2', [
        'C'.repeat(44),
        owner,
      ]),
    );

    // Owner RPC atomically updates owner keys and clears only owner's copilot workspace.
    await db.query(
      'SELECT public.reset_own_message_identity($1, $2, $3, $4::jsonb)',
      [
        'C'.repeat(44),
        'D'.repeat(44),
        'salt2',
        JSON.stringify({ n: 'n2', c: 'c2', t: 't2' }),
      ],
    );

    const ownerId = await db.query(
      'SELECT public_key, signing_key, salt FROM public.message_identities WHERE user_id = $1',
      [owner],
    );
    assert.deepEqual(ownerId.rows[0], {
      public_key: 'C'.repeat(44),
      signing_key: 'D'.repeat(44),
      salt: 'salt2',
    });

    const pubKeys = await db.query(
      'SELECT user_id, public_key, signing_key FROM public.message_public_keys ORDER BY user_id',
    );
    assert.deepEqual(pubKeys.rows, [
      { user_id: owner, public_key: 'C'.repeat(44), signing_key: 'D'.repeat(44) },
      { user_id: peer, public_key: 'P'.repeat(44), signing_key: 'Q'.repeat(44) },
    ]);

    await db.exec('RESET ROLE;');
    const wsRows = await db.query(
      'SELECT user_id FROM public.copilot_workspaces ORDER BY user_id',
    );
    assert.deepEqual(wsRows.rows, [{ user_id: peer }]);
  } finally {
    await db.close();
  }
});
