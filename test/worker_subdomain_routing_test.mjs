import test from 'node:test';
import assert from 'node:assert/strict';
import worker, {
  buildChildSafetyHtml,
  buildDynamicSitemapXml,
  canonicalSubdomainHost,
  isAlphajournalHost,
  logWorkerEvent,
  runtimeCacheControl,
  resolvePageSeo,
  resolvePublicStorageUrl,
  resolveRedirectUrl,
} from '../worker/index.js';

test('Flutter runtime files always revalidate across deployments', async () => {
  assert.equal(
    runtimeCacheControl('/main.dart.js'),
    'no-cache, max-age=0, must-revalidate',
  );
  assert.equal(
    runtimeCacheControl('/main.dart.js_12.part.js'),
    'no-cache, max-age=0, must-revalidate',
  );
  assert.equal(
    runtimeCacheControl('/assets/fonts/MaterialIcons-Regular.otf'),
    'no-cache, max-age=0, must-revalidate',
  );
  assert.equal(runtimeCacheControl('/assets/logo.svg'), null);

  for (const pathname of [
    '/main.dart.js',
    '/main.dart.js_1.part.js',
    '/flutter_bootstrap.js',
    '/flutter_service_worker.js',
    '/assets/AssetManifest.bin.json',
    '/assets/FontManifest.json',
    '/assets/fonts/MaterialIcons-Regular.otf',
    '/assets/assets/fonts/NotoSans-Regular.ttf',
    '/assets/packages/cupertino_icons/assets/CupertinoIcons.ttf',
    '/assets/assets/config/client.env',
    '/assets/assets/legal/cookie_notice.json',
    '/assets/shaders/ink_sparkle.frag',
    '/canvaskit/canvaskit.wasm',
    '/app-update.json',
    '/app_update.js',
    '/app_install.js',
    '/adsense.js',
    '/keyboard_viewport.js',
    '/nav_transition.js',
    '/push-sw.js',
    '/push_notifications.js',
  ]) {
    const response = await worker.fetch(
      new Request(`https://app.alphajournal.in${pathname}`),
      {
        ASSETS: {
          fetch: async () =>
            new Response('runtime', {
              headers: {
                'content-type': 'application/javascript',
                'Cache-Control': 'public, max-age=604800',
              },
            }),
        },
      },
    );
    assert.match(response.headers.get('Cache-Control'), /must-revalidate/);
    assert.doesNotMatch(response.headers.get('Cache-Control'), /604800/);
  }
});

test('missing runtime chunks return 404 instead of SPA HTML fallback', async () => {
  for (const pathname of [
    '/main.dart.js_99.part.js',
    '/assets/missing.json',
    '/canvaskit/missing.wasm',
  ]) {
    const response = await worker.fetch(
      new Request(`https://app.alphajournal.in${pathname}`),
      {
        ASSETS: {
          fetch: async () =>
            new Response('<!doctype html><html></html>', {
              status: 200,
              headers: { 'content-type': 'text/html; charset=utf-8' },
            }),
        },
      },
    );
    assert.equal(response.status, 404, pathname);
    assert.equal(
      response.headers.get('Cache-Control'),
      'no-cache, no-store, must-revalidate',
    );
  }
});

test('SPA deep routes force no-store HTML and emit one-time per-origin cache clear header', async () => {
  const htmlAssets = {
    ASSETS: {
      fetch: async () =>
        new Response('<!doctype html><html><head><title>AJ</title></head></html>', {
          status: 200,
          headers: {
            'content-type': 'text/html; charset=utf-8',
            'Cache-Control': 'public, max-age=14400',
          },
        }),
    },
  };

  const first = await worker.fetch(
    new Request('https://app.alphajournal.in/workspace'),
    htmlAssets,
  );
  assert.equal(
    first.headers.get('Cache-Control'),
    'no-cache, no-store, must-revalidate',
  );
  assert.equal(first.headers.get('Clear-Site-Data'), '"cache"');
  const setCookie = first.headers.get('Set-Cookie') || '';
  assert.match(setCookie, /^aj_cache_gen=2; Path=\/;/);
  assert.doesNotMatch(setCookie, /Domain=/i);

  const returning = await worker.fetch(
    new Request('https://app.alphajournal.in/workspace', {
      headers: { cookie: 'aj_cache_gen=1; aj_cache_gen=2' },
    }),
    htmlAssets,
  );
  assert.equal(
    returning.headers.get('Cache-Control'),
    'no-cache, no-store, must-revalidate',
  );
  assert.equal(returning.headers.get('Clear-Site-Data'), null);
});

test('recognizes apex and subdomains', () => {
  assert.equal(isAlphajournalHost('alphajournal.in'), true);
  assert.equal(isAlphajournalHost('app.alphajournal.in'), true);
  assert.equal(isAlphajournalHost('community.alphajournal.in'), true);
  assert.equal(isAlphajournalHost('affiliate.alphajournal.in'), true);
  assert.equal(isAlphajournalHost('admin.alphajournal.in'), true);
  assert.equal(isAlphajournalHost('localhost'), false);
  assert.equal(isAlphajournalHost('alphajournal.pages.dev'), false);
});

test('upgrades http and canonicalizes www to apex', () => {
  assert.equal(
    resolveRedirectUrl('http://alphajournal.in/auth/login'),
    'https://alphajournal.in/auth/login',
  );
  assert.equal(
    resolveRedirectUrl('https://www.alphajournal.in/r/CODE123?utm_campaign=fall'),
    'https://alphajournal.in/r/CODE123?utm_campaign=fall',
  );
  assert.equal(
    resolveRedirectUrl('https://www.alphajournal.in/.well-known/assetlinks.json'),
    null,
    'the Digital Asset Links file must be served directly from www',
  );
  assert.equal(
    resolveRedirectUrl('http://www.alphajournal.in/.well-known/assetlinks.json'),
    'https://www.alphajournal.in/.well-known/assetlinks.json',
    'HTTP may upgrade to HTTPS without changing the host',
  );
});

test('canonicalizes community, affiliate, admin, and app routes', () => {
  assert.equal(
    resolveRedirectUrl('https://alphajournal.in/community_feed'),
    'https://community.alphajournal.in/community_feed',
  );
  assert.equal(
    resolveRedirectUrl(
      'https://app.alphajournal.in/community/post/12345678-1234-1234-1234-1234567890ab?public=true',
    ),
    'https://community.alphajournal.in/community/post/12345678-1234-1234-1234-1234567890ab?public=true',
  );
  assert.equal(
    resolveRedirectUrl('https://alphajournal.in/@nitish'),
    'https://community.alphajournal.in/@nitish',
  );
  assert.equal(
    resolveRedirectUrl('https://community.alphajournal.in/community_explore'),
    null,
  );
  assert.equal(
    resolveRedirectUrl('https://alphajournal.in/affiliate_application'),
    'https://affiliate.alphajournal.in/affiliate_application',
  );
  assert.equal(
    resolveRedirectUrl('https://app.alphajournal.in/referrals'),
    'https://affiliate.alphajournal.in/referrals',
  );
  assert.equal(
    resolveRedirectUrl('https://alphajournal.in/admin_console'),
    'https://admin.alphajournal.in/admin_console',
  );
  assert.equal(
    resolveRedirectUrl('https://affiliate.alphajournal.in/affiliate_reviews'),
    'https://admin.alphajournal.in/affiliate_reviews',
  );
  assert.equal(
    resolveRedirectUrl('https://alphajournal.in/workspace'),
    'https://app.alphajournal.in/workspace',
  );
  assert.equal(
    resolveRedirectUrl('https://community.alphajournal.in/messages'),
    'https://app.alphajournal.in/messages',
  );
});

test('preserves static assets, auth callbacks, referral links, root, and preview', () => {
  for (const url of [
    'https://alphajournal.in/',
    'https://alphajournal.in/auth/login?next=/workspace',
    'https://alphajournal.in/r/TRADER50',
    'https://alphajournal.in/join/TRADER50',
    'https://app.alphajournal.in/open/notification/12345678-1234-1234-1234-1234567890ab',
    'https://app.alphajournal.in/open/review',
    'https://alphajournal.in/help/privacy',
    'https://app.alphajournal.in/flutter_bootstrap.js',
    'https://community.alphajournal.in/assets/AssetManifest.json',
    'https://community.alphajournal.in/icons/Icon-512.png',
    'https://alphajournal.in/community_feed?preview=customer',
    'http://localhost:8080/workspace',
  ]) {
    assert.equal(resolveRedirectUrl(url), null, url);
  }
  assert.equal(canonicalSubdomainHost(new URL('https://alphajournal.in/journal')), 'app.alphajournal.in');
});

test('resolves per-subdomain canonical, robots, and social metadata', () => {
  const communitySeo = resolvePageSeo(
    new URL('https://community.alphajournal.in/community_feed'),
  );
  assert.equal(communitySeo.canonical, 'https://community.alphajournal.in/community_feed');
  assert.equal(communitySeo.noindex, false);

  const marketSeo = resolvePageSeo(new URL('https://app.alphajournal.in/market'));
  assert.equal(marketSeo.canonical, 'https://app.alphajournal.in/market');
  assert.equal(marketSeo.noindex, false);

  const affiliateSeo = resolvePageSeo(new URL('https://affiliate.alphajournal.in/'));
  assert.equal(affiliateSeo.canonical, 'https://affiliate.alphajournal.in/affiliate_application');
  assert.equal(affiliateSeo.noindex, false);

  const adminSeo = resolvePageSeo(new URL('https://admin.alphajournal.in/overview'));
  assert.equal(adminSeo.noindex, true);
  assert.equal(adminSeo.robots, 'noindex, nofollow');

  const messagesSeo = resolvePageSeo(new URL('https://app.alphajournal.in/messages'));
  assert.equal(messagesSeo.noindex, true);

  const marketSymbolSeo = resolvePageSeo(
    new URL('https://app.alphajournal.in/market/RELIANCE'),
  );
  assert.equal(marketSymbolSeo.canonical, 'https://app.alphajournal.in/market/RELIANCE');
  assert.match(marketSymbolSeo.title, /^RELIANCE Live Quote/);
  assert.equal(marketSymbolSeo.noindex, false);

  const publicJournalSeo = resolvePageSeo(
    new URL('https://app.alphajournal.in/journal/j-42?public=true'),
  );
  assert.equal(publicJournalSeo.canonical, 'https://app.alphajournal.in/journal/j-42?public=true');
  assert.equal(publicJournalSeo.ogType, 'article');
  assert.equal(publicJournalSeo.noindex, false);

  const legacyPostSeo = resolvePageSeo(
    new URL('https://community.alphajournal.in/p/12345678-1234-1234-1234-1234567890ab'),
    {
      post: {
        body: 'Nifty breakout call.',
        profiles: { display_name: 'Nitish', handle: 'nitish' },
      },
    },
  );
  assert.equal(
    legacyPostSeo.canonical,
    'https://community.alphajournal.in/community/post/12345678-1234-1234-1234-1234567890ab?public=true',
  );

  const profileSeo = resolvePageSeo(
    new URL('https://community.alphajournal.in/@nitish'),
    {
      profile: {
        display_name: 'Nitish',
        handle: '@nitish',
        bio: 'Systematic index trader',
        avatar_url: 'https://cdn.alphajournal.in/a.png',
      },
    },
  );
  assert.equal(profileSeo.ogType, 'profile');
  assert.equal(profileSeo.canonical, 'https://community.alphajournal.in/@nitish');
  assert.match(profileSeo.title, /Nitish \(@nitish\)/);
  assert.equal(profileSeo.image, 'https://cdn.alphajournal.in/a.png');

  // Exact AlphaJournal brand casing + crawler-readable Privacy & Terms metadata
  // required for Google OAuth Brand Verification.
  const rootSeo = resolvePageSeo(new URL('https://alphajournal.in/'));
  assert.match(rootSeo.title, /^AlphaJournal\b/);
  assert.doesNotMatch(rootSeo.title, /\balphajournal\b/);
  assert.match(communitySeo.title, /^AlphaJournal Community\b/);
  assert.match(marketSeo.title, /^AlphaJournal Markets\b/);
  assert.match(affiliateSeo.title, /^AlphaJournal Affiliate\b/);
  assert.match(adminSeo.title, /^AlphaJournal Admin\b/);

  const privacySeo = resolvePageSeo(new URL('https://alphajournal.in/help/privacy'));
  assert.equal(privacySeo.title, 'Privacy Policy — AlphaJournal');
  assert.equal(privacySeo.canonical, 'https://alphajournal.in/help/privacy');
  assert.equal(privacySeo.noindex, false);
  assert.match(privacySeo.legalNoscriptHtml, /AlphaJournal Privacy Policy/);
  assert.match(privacySeo.legalNoscriptHtml, /Sign in with Google/);
  assert.match(privacySeo.legalNoscriptHtml, /alphajournalin@gmail\.com/);

  const termsSeo = resolvePageSeo(new URL('https://alphajournal.in/help/terms'));
  assert.equal(termsSeo.title, 'Terms of Service — AlphaJournal');
  assert.equal(termsSeo.canonical, 'https://alphajournal.in/help/terms');
  assert.equal(termsSeo.noindex, false);
  assert.match(termsSeo.legalNoscriptHtml, /AlphaJournal Terms of Service/);
  assert.match(termsSeo.legalNoscriptHtml, /alphajournalin@gmail\.com/);

  const childSafetySeo = resolvePageSeo(
    new URL('https://alphajournal.in/help/child-safety'),
  );
  assert.equal(
    childSafetySeo.title,
    'Child Safety Standards & CSAE Policy — AlphaJournal',
  );
  assert.equal(
    childSafetySeo.canonical,
    'https://alphajournal.in/help/child-safety',
  );
  assert.equal(childSafetySeo.noindex, false);
  assert.match(childSafetySeo.legalNoscriptHtml, /CSAE/);
  assert.match(childSafetySeo.legalNoscriptHtml, /alphajournalin@gmail\.com/);
});

test('serves standalone Child Safety Standards HTML page for Google Play review', async () => {
  const html = buildChildSafetyHtml();
  assert.match(html, /AlphaJournal/);
  assert.match(html, /com\.nk2552003\.alphajournal/);
  assert.match(html, /Child Sexual Abuse and Exploitation \(CSAE\)/);
  assert.match(html, /Child Sexual Abuse Material \(CSAM\)/);
  assert.match(html, /In-App Reporting/i);
  assert.match(html, /authorities/i);
  assert.match(html, /alphajournalin@gmail\.com/);

  const res = await worker.fetch(
    new Request('https://alphajournal.in/help/child-safety'),
    {
      ASSETS: {
        fetch: async () => {
          throw new Error('ASSETS should not be needed for standalone child safety page');
        },
      },
    },
  );
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('Content-Type'), 'text/html; charset=utf-8');
  assert.equal(res.headers.get('X-Frame-Options'), 'DENY');
  const body = await res.text();
  assert.match(body, /Child Safety Standards \(CSAE &amp; CSAM Policy\)/);
  assert.match(body, /alphajournalin@gmail\.com/);

  const headRes = await worker.fetch(
    new Request('https://alphajournal.in/help/child-safety', { method: 'HEAD' }),
    { ASSETS: { fetch: async () => new Response('unused') } },
  );
  assert.equal(headRes.status, 200);
  assert.equal(await headRes.text(), '');

  const redirectRes = await worker.fetch(
    new Request('https://alphajournal.in/child-safety'),
    { ASSETS: { fetch: async () => new Response('unused') } },
  );
  assert.equal(redirectRes.status, 308);
  assert.equal(
    redirectRes.headers.get('Location'),
    'https://alphajournal.in/help/child-safety',
  );
});

test('serves host-aware robots.txt, noindex header on admin, and dynamic sitemap.xml', async () => {
  const adminRobots = await worker.fetch(
    new Request('https://admin.alphajournal.in/robots.txt'),
    { ASSETS: { fetch: async () => new Response('unused') } },
  );
  assert.equal(adminRobots.status, 200);
  assert.match(await adminRobots.text(), /Disallow: \//);

  const adminHtml = await worker.fetch(
    new Request('https://admin.alphajournal.in/overview'),
    {
      ASSETS: {
        fetch: async () =>
          new Response('<html></html>', {
            headers: { 'content-type': 'text/html' },
          }),
      },
    },
  );
  assert.equal(adminHtml.headers.get('X-Robots-Tag'), 'noindex, nofollow');

  const adminSitemap = await worker.fetch(
    new Request('https://admin.alphajournal.in/sitemap.xml'),
    { ASSETS: { fetch: async () => new Response('unused') } },
  );
  assert.equal(adminSitemap.status, 404);

  const origFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    if (String(url).includes('/community_posts')) {
      return new Response(
        JSON.stringify([
          {
            id: '12345678-1234-1234-1234-1234567890ab',
            created_at: '2026-11-15T10:00:00Z',
          },
        ]),
        { status: 200, headers: { 'content-type': 'application/json' } },
      );
    }
    return new Response(
      JSON.stringify([{ handle: '@alpha_trader', created_at: '2026-11-10T10:00:00Z' }]),
      { status: 200, headers: { 'content-type': 'application/json' } },
    );
  };
  try {
    const xml = await buildDynamicSitemapXml({
      SUPABASE_URL: 'https://example.supabase.co',
      SUPABASE_ANON_KEY: 'anon-key',
    });
    assert.match(xml, /<loc>https:\/\/alphajournal\.in\/<\/loc>/);
    assert.match(xml, /<loc>https:\/\/alphajournal\.in\/help\/privacy<\/loc>/);
    assert.match(xml, /<loc>https:\/\/alphajournal\.in\/help\/terms<\/loc>/);
    assert.match(xml, /<loc>https:\/\/alphajournal\.in\/help\/child-safety<\/loc>/);
    assert.match(xml, /<loc>https:\/\/community\.alphajournal\.in\/community_feed<\/loc>/);
    assert.match(
      xml,
      /<loc>https:\/\/community\.alphajournal\.in\/community\/post\/12345678-1234-1234-1234-1234567890ab\?public=true<\/loc>/,
    );
    assert.match(xml, /<loc>https:\/\/community\.alphajournal\.in\/@alpha_trader<\/loc>/);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test('normalizes public community and avatar URLs to Smart CDN Cached Egress paths', () => {
  const env = { SUPABASE_URL: 'https://example.supabase.co' };
  assert.equal(
    resolvePublicStorageUrl(env, 'community-attachments', 'u1/p1/hash.webp'),
    'https://example.supabase.co/storage/v1/object/public/community-attachments/u1/p1/hash.webp',
  );
  assert.equal(
    resolvePublicStorageUrl(
      env,
      'avatars',
      'https://example.supabase.co/storage/v1/object/sign/avatars/u1_42.webp?token=jwt',
    ),
    'https://example.supabase.co/storage/v1/object/public/avatars/u1_42.webp',
  );
  assert.equal(
    resolvePublicStorageUrl(env, 'avatars', 'https://cdn.example.com/avatar.png'),
    'https://cdn.example.com/avatar.png',
  );
});

test('emits single-line structured JSON logs from Worker without leaking PII', () => {
  const logs = [];
  const errors = [];
  const origLog = console.log;
  const origError = console.error;
  console.log = (msg) => logs.push(msg);
  console.error = (msg) => errors.push(msg);
  try {
    logWorkerEvent('info', 'worker_seo_served', {
      host: 'community.alphajournal.in',
      path: '/@alpha_trader',
      status: 200,
    });
    logWorkerEvent('error', 'worker_upstream_error', {
      host: 'community.alphajournal.in',
      status: 502,
    });
  } finally {
    console.log = origLog;
    console.error = origError;
  }

  assert.equal(logs.length, 1);
  assert.equal(errors.length, 1);
  const infoPayload = JSON.parse(logs[0]);
  assert.equal(infoPayload.source, 'cloudflare_worker');
  assert.equal(infoPayload.level, 'info');
  assert.equal(infoPayload.event, 'worker_seo_served');
  assert.equal(infoPayload.host, 'community.alphajournal.in');
  const errPayload = JSON.parse(errors[0]);
  assert.equal(errPayload.level, 'error');
  assert.equal(errPayload.status, 502);
});
