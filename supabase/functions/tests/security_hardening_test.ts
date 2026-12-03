import {
  BodyTooLargeError,
  readBoundedJson,
  readBoundedText,
  timingSafeEqualString,
} from '../_shared/security.ts';
import { validAttachment } from '../ai-gateway/attachments.ts';
import { generateResponses, OpenAiKeyInvalidError } from '../ai-gateway/responses.ts';
import { resolveOpenAiKeys } from '../_shared/openai_keys.ts';
import { normalizeHandleCandidates } from '../auth-handle-signin/index.ts';

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) {
    throw new Error(message);
  }
}

Deno.test('timingSafeEqualString matches equal secrets and rejects mismatches or empty secrets', async () => {
  assert(
    await timingSafeEqualString('secret-token-123', 'secret-token-123'),
    'expected identical tokens to match',
  );
  assert(
    !(await timingSafeEqualString('secret-token-124', 'secret-token-123')),
    'expected differing token to fail',
  );
  assert(
    !(await timingSafeEqualString('short', 'secret-token-123')),
    'expected length mismatch to fail',
  );
  assert(
    !(await timingSafeEqualString('', '')),
    'expected empty expected secret to fail closed',
  );
  assert(
    !(await timingSafeEqualString(null, 'secret')),
    'expected null input to fail',
  );
});

Deno.test('readBoundedText and readBoundedJson enforce byte limits on streamed bodies', async () => {
  const okReq = new Request('https://alphajournal.in/test', {
    method: 'POST',
    body: JSON.stringify({ hello: 'world' }),
  });
  const parsed = await readBoundedJson(okReq, 128);
  assert(parsed.hello === 'world', 'expected valid bounded JSON payload');

  const bigBody = 'x'.repeat(256);
  const bigReq = new Request('https://alphajournal.in/test', {
    method: 'POST',
    body: bigBody,
  });
  let threw = false;
  try {
    await readBoundedText(bigReq, 64);
  } catch (err) {
    threw = err instanceof BodyTooLargeError;
  }
  assert(threw, 'expected BodyTooLargeError for oversized payload');
});

Deno.test('validAttachment rejects SSRF / untrusted hosts and allows AlphaJournal & Supabase HTTPS images', () => {
  const blockedUrls = [
    'http://169.254.169.254/latest/meta-data/',
    'https://169.254.169.254/latest/meta-data/',
    'https://127.0.0.1/secret.png',
    'https://evil.example.com/pixel.png',
    'https://user:pass@alphajournal.in/img.png',
    'http://alphajournal.in/img.png',
    'https://alphajournal.in.evil.com/img.png',
  ];
  for (const url of blockedUrls) {
    assert(
      !validAttachment({ type: 'input_image', image_url: url }),
      `expected remote image URL to be rejected: ${url}`,
    );
  }

  const allowedUrls = [
    'https://alphajournal.in/assets/chart.png',
    'https://community.alphajournal.in/media/1.webp',
    'https://projectref.supabase.co/storage/v1/object/public/avatars/u/a.png',
    'data:image/png;base64,iVBORw0KGgo=',
  ];
  for (const url of allowedUrls) {
    assert(
      validAttachment({ type: 'input_image', image_url: url }),
      `expected safe image URL to be allowed: ${url}`,
    );
  }
});

Deno.test('normalizeHandleCandidates accepts @handle and bare username while rejecting invalid inputs', () => {
  const withAt = normalizeHandleCandidates(' @NK2552003 ');
  assert(withAt.valid && withAt.bare === 'nk2552003' && withAt.prefixed === '@nk2552003', 'expected @handle normalization');

  const bare = normalizeHandleCandidates('trader_alpha.1');
  assert(bare.valid && bare.bare === 'trader_alpha.1' && bare.prefixed === '@trader_alpha.1', 'expected bare username normalization');

  for (const bad of ['', '@', 'a', 'user@example.com', '@bad handle', '@drop;table', 'x'.repeat(50)]) {
    assert(!normalizeHandleCandidates(bad).valid, `expected invalid handle to be rejected: ${bad}`);
  }
});

Deno.test('generateResponses distinguishes expired OpenAI keys and resolveOpenAiKeys prioritizes OPEN_AI_KEY', async () => {
  const keys = resolveOpenAiKeys((name) =>
    ({ OPEN_AI_KEY: ' "sk-proj-primary" ', OPENAI_API_KEY: 'sk-proj-backup' }[name]),
  );
  assert(keys.length === 2 && keys[0] === 'sk-proj-primary' && keys[1] === 'sk-proj-backup', 'expected OPEN_AI_KEY first');

  const fakeFetch: typeof fetch = () =>
    Promise.resolve(
      new Response(
        JSON.stringify({
          error: {
            code: 'expired_secret_key',
            message: 'Your API key has expired. Create a new API key to continue.',
          },
        }),
        { status: 401, headers: { 'Content-Type': 'application/json' } },
      ),
    );

  let caught: unknown;
  try {
    await generateResponses(
      [{ role: 'user', content: 'ping' }],
      [],
      'auto',
      'gpt-4o',
      'sk-proj-expired',
      fakeFetch,
    );
  } catch (err) {
    caught = err;
  }
  assert(caught instanceof OpenAiKeyInvalidError, 'expected OpenAiKeyInvalidError');
  assert(
    caught.message.includes('has expired') && caught.message.includes('OPEN_AI_KEY'),
    `expected expiration guidance in error message, got: ${caught.message}`,
  );
});
