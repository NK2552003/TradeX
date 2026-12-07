// Cloudflare Worker:
// - Serves the Flutter web app and enforces canonical subdomain routing across
//   alphajournal.in / app. / community. / affiliate. / admin.
// - Generates dynamic edge-cached /sitemap.xml and host-aware /robots.txt
// - Injects per-subdomain, per-route, per-post, and per-profile canonical URLs,
//   SEO meta tags, Open Graph / Twitter cards, and X-Robots-Tag headers.
//
// Required vars (wrangler secrets / vars): SUPABASE_URL, SUPABASE_ANON_KEY.
// Only public, approved posts & public profiles are exposed (enforced by Supabase RLS).

const ROOT_DOMAIN = 'alphajournal.in';
const POST_PATH = /^\/(?:community\/post|p|posts?)\/([0-9a-fA-F-]{36})\/?$/;
const HANDLE_PATH = /^\/@([a-zA-Z0-9_][a-zA-Z0-9_.-]*)\/?$/;
const STATIC_EXT = /\.[a-zA-Z0-9]{1,8}$/;

const ASSET_PREFIXES = ['/assets/', '/canvaskit/', '/icons/', '/.well-known/'];
const NEUTRAL_PREFIXES = ['/auth/', '/r/', '/join/', '/open/', '/help'];
const FLUTTER_RUNTIME_PATH = /^\/main\.dart\.js(?:_\d+\.part\.js)?$/;
const FLUTTER_FONT_PATH =
  /^\/assets\/(?:fonts\/|assets\/fonts\/|packages\/.+\/).+\.(?:otf|ttf|woff2?)$/i;
const FLUTTER_ENGINE_ASSET_PATH =
  /^(?:\/canvaskit\/.+|\/[^/]+\.wasm|\/assets\/shaders\/.+)$/i;
const REVALIDATED_RUNTIME_PATHS = new Set([
  '/adsense.js',
  '/app_install.js',
  '/keyboard_viewport.js',
  '/assets/assets/legal/cookie_notice.json',
  '/assets/assets/legal/publication_library.json',
]);
const FRESH_RUNTIME_PATHS = new Set([
  '/app-update.json',
  '/app_update.js',
  '/assets/AssetManifest.bin',
  '/assets/AssetManifest.bin.json',
  '/assets/AssetManifest.json',
  '/assets/FontManifest.json',
  '/assets/assets/config/client.env',
  '/flutter.js',
  '/flutter_bootstrap.js',
  '/flutter_service_worker.js',
  '/manifest.json',
  '/nav_transition.js',
  '/push-sw.js',
  '/push_notifications.js',
  '/razorpay_checkout.js',
  '/version.json',
]);
// Host-only generation cookie so each *.alphajournal.in origin receives a
// one-time Clear-Site-Data: "cache" header (never "cookies" or "storage") to
// evict legacy 1-year `immutable` disk-cache entries from prior deploys.
const CACHE_GEN_COOKIE = 'aj_cache_gen';
const CACHE_GEN_VALUE = '2';

const COMMUNITY_PREFIXES = ['/community', '/p/', '/post/', '/posts/'];
const AFFILIATE_SEGMENTS = new Set([
  'affiliate_application',
  'referrals',
  'marketing',
  'payouts',
  'settings_affiliate',
]);
const ADMIN_SEGMENTS = new Set([
  'admin_console',
  'affiliate_reviews',
  'settings_platform',
]);
const APP_SEGMENTS = new Set([
  'workspace',
  'journal',
  'strategies',
  'strategy',
  'notes',
  'note',
  'calculators',
  'market',
  'messages',
  'message',
  'thread',
  'ai_copilot',
  'ai',
  'copilot',
  'notifications',
  'search',
  'settings_billing',
  'settings_affiliate_perks',
]);
const PRIVATE_APP_SEGMENTS = new Set([
  'workspace',
  'journal',
  'strategies',
  'strategy',
  'notes',
  'note',
  'calculators',
  'messages',
  'message',
  'thread',
  'ai_copilot',
  'ai',
  'copilot',
  'notifications',
  'search',
  'settings',
  'settings_profile',
  'settings_security',
  'settings_notifications',
  'settings_privacy',
  'settings_appearance',
  'settings_help',
  'settings_billing',
  'settings_affiliate_perks',
  'settings_affiliate',
  'settings_platform',
  'overview',
  'referrals',
  'marketing',
  'payouts',
]);

const DEFAULT_ROBOTS_INDEX =
  'index, follow, max-image-preview:large, max-snippet:-1, max-video-preview:-1';
const NOINDEX_ROBOTS = 'noindex, nofollow';

const escXml = (s) =>
  String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');

export function isAlphajournalHost(hostname) {
  const host = String(hostname || '').toLowerCase();
  return host === ROOT_DOMAIN || host.endsWith(`.${ROOT_DOMAIN}`);
}

export function runtimeCacheControl(pathname) {
  if (
    FLUTTER_RUNTIME_PATH.test(pathname) ||
    FLUTTER_FONT_PATH.test(pathname) ||
    FLUTTER_ENGINE_ASSET_PATH.test(pathname) ||
    REVALIDATED_RUNTIME_PATHS.has(pathname)
  ) {
    return 'no-cache, max-age=0, must-revalidate';
  }
  if (FRESH_RUNTIME_PATHS.has(pathname)) {
    return 'no-cache, no-store, must-revalidate';
  }
  return null;
}

export function hasCookieValue(cookieHeader, name, expectedValue) {
  if (!cookieHeader || typeof cookieHeader !== 'string') return false;
  const prefix = `${name}=`;
  for (const part of cookieHeader.split(';')) {
    const trimmed = part.trim();
    if (
      trimmed.startsWith(prefix) &&
      trimmed.slice(prefix.length).trim() === expectedValue
    ) {
      return true;
    }
  }
  return false;
}

function withRuntimeCacheHeaders(response, pathname) {
  const cacheControl = runtimeCacheControl(pathname);
  if (!cacheControl) return response;
  const headers = new Headers(response.headers);
  headers.set('Cache-Control', cacheControl);
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

export function canonicalSubdomainHost(url) {
  const pathname = url.pathname || '/';
  const lower = pathname.toLowerCase();
  if (lower === '/' || STATIC_EXT.test(lower)) return null;
  if (ASSET_PREFIXES.some((prefix) => lower.startsWith(prefix))) return null;
  if (
    lower === '/help' ||
    NEUTRAL_PREFIXES.some((prefix) => lower.startsWith(prefix))
  ) {
    return null;
  }

  const firstSegment = lower.split('/').filter(Boolean)[0] || '';

  if (
    HANDLE_PATH.test(pathname) ||
    firstSegment === 'community' ||
    firstSegment.startsWith('community_') ||
    COMMUNITY_PREFIXES.some((prefix) => lower === prefix || lower.startsWith(prefix))
  ) {
    return `community.${ROOT_DOMAIN}`;
  }

  if (
    ADMIN_SEGMENTS.has(firstSegment) ||
    firstSegment.startsWith('admin_') ||
    firstSegment.startsWith('org_')
  ) {
    return `admin.${ROOT_DOMAIN}`;
  }

  if (
    AFFILIATE_SEGMENTS.has(firstSegment) ||
    (firstSegment.startsWith('affiliate_') && firstSegment !== 'affiliate_reviews')
  ) {
    return `affiliate.${ROOT_DOMAIN}`;
  }

  if (APP_SEGMENTS.has(firstSegment) || firstSegment.startsWith('market_')) {
    return `app.${ROOT_DOMAIN}`;
  }

  return null;
}

export function resolveRedirectUrl(requestUrl, method = 'GET') {
  const url = new URL(requestUrl);
  const host = url.hostname.toLowerCase();
  if (!isAlphajournalHost(host)) return null;

  const upperMethod = String(method || 'GET').toUpperCase();
  const canSubdomainRedirect =
    (upperMethod === 'GET' || upperMethod === 'HEAD') &&
    !url.searchParams.has('preview');
  const targetHost = canSubdomainRedirect ? canonicalSubdomainHost(url) : null;
  // Android fetches Digital Asset Links from each declared host directly.
  // Keep the www host for this well-known file while still upgrading HTTP.
  const preserveWwwForAssetLinks =
    url.pathname.toLowerCase() === '/.well-known/assetlinks.json';

  // Clipboard, cookies, and Web Share require HTTPS. Combine protocol upgrade
  // and canonical subdomain resolution into a single 308 hop when possible.
  if (url.protocol === 'http:') {
    url.protocol = 'https:';
    if (targetHost) {
      url.hostname = targetHost;
    } else if (host === `www.${ROOT_DOMAIN}` && !preserveWwwForAssetLinks) {
      url.hostname = ROOT_DOMAIN;
    }
    return url.toString();
  }

  if (targetHost && targetHost !== host) {
    url.hostname = targetHost;
    return url.toString();
  }

  if (host === `www.${ROOT_DOMAIN}` && !preserveWwwForAssetLinks) {
    url.hostname = ROOT_DOMAIN;
    return url.toString();
  }

  return null;
}

function excerpt(text, max) {
  const clean = String(text || '').replace(/\s+/g, ' ').trim();
  return clean.length <= max ? clean : clean.slice(0, max - 1).trimEnd() + '…';
}

export function resolvePageSeo(url, { post = null, profile = null } = {}) {
  const host = String(url.hostname || ROOT_DOMAIN).toLowerCase();
  const pathname = url.pathname || '/';
  const lower = pathname.toLowerCase();
  const firstSegment = lower.split('/').filter(Boolean)[0] || '';
  const origin = isAlphajournalHost(host) ? `https://${host}` : url.origin;
  const fallbackImage = `${origin}/icons/Icon-512.png`;

  if (host === `admin.${ROOT_DOMAIN}` || ADMIN_SEGMENTS.has(firstSegment) || firstSegment.startsWith('admin_') || firstSegment.startsWith('org_')) {
    return {
      title: 'AlphaJournal Admin Console',
      description: 'Restricted administration console for AlphaJournal.',
      canonical: `${origin}${pathname}`,
      image: fallbackImage,
      ogType: 'website',
      robots: NOINDEX_ROBOTS,
      noindex: true,
      hasCustomImage: false,
    };
  }

  const isExplicitPublicShare =
    url.searchParams.get('public') === 'true' &&
    ['notes', 'note', 'journal', 'strategies', 'strategy'].includes(firstSegment);

  const isPrivateRoute =
    lower.startsWith('/auth/') ||
    lower.startsWith('/r/') ||
    lower.startsWith('/join/') ||
    (!isExplicitPublicShare && PRIVATE_APP_SEGMENTS.has(firstSegment));

  if (post) {
    const name = post.profiles?.display_name || post.profiles?.handle || 'A trader';
    const handle = post.profiles?.handle ? ` (@${String(post.profiles.handle).replace(/^@/, '')})` : '';
    const img = (post.community_post_attachments || []).find(
      (a) => a.kind === 'image' && /^https?:\/\//.test(a.url || ''),
    )?.url;
    const postMatch = POST_PATH.exec(pathname);
    const canonicalPath = postMatch
      ? `/community/post/${postMatch[1]}`
      : pathname;
    return {
      title: `${name}${handle} on AlphaJournal`,
      description: excerpt(post.body, 200) || 'Verified trade commentary on AlphaJournal Community.',
      canonical: `https://community.${ROOT_DOMAIN}${canonicalPath}?public=true`,
      image: img || `https://community.${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'article',
      robots: DEFAULT_ROBOTS_INDEX,
      noindex: false,
      hasCustomImage: Boolean(img),
    };
  }

  if (profile) {
    const cleanHandle = String(profile.handle || '').replace(/^@/, '');
    const display = profile.display_name || `@${cleanHandle}` || 'Trader';
    const avatar = /^https?:\/\//.test(profile.avatar_url || '') ? profile.avatar_url : '';
    return {
      title: `${display} (@${cleanHandle}) — AlphaJournal Trader Profile`,
      description:
        excerpt(profile.bio, 200) ||
        `Follow @${cleanHandle} on AlphaJournal Community for trading insights, execution breakdowns, and market notes.`,
      canonical: `https://community.${ROOT_DOMAIN}/@${cleanHandle}`,
      image: avatar || `https://community.${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'profile',
      robots: DEFAULT_ROBOTS_INDEX,
      noindex: false,
      hasCustomImage: Boolean(avatar),
    };
  }

  if (host === `community.${ROOT_DOMAIN}`) {
    return {
      title: 'AlphaJournal Community — Live Trade Ideas & Verified Traders',
      description:
        'Browse real-time trade setups, market commentary, and verified trader profiles on AlphaJournal Community.',
      canonical: `https://community.${ROOT_DOMAIN}${pathname === '/' ? '/' : pathname}`,
      image: `https://community.${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: isPrivateRoute ? NOINDEX_ROBOTS : DEFAULT_ROBOTS_INDEX,
      noindex: isPrivateRoute,
      hasCustomImage: false,
    };
  }

  if (host === `affiliate.${ROOT_DOMAIN}`) {
    return {
      title: 'AlphaJournal Affiliate Partner Program — Earn Recurring Commissions',
      description:
        'Partner with AlphaJournal. Share institutional trading journal and AI market tools with your audience and track live referrals and payouts.',
      canonical: `https://affiliate.${ROOT_DOMAIN}${pathname === '/' ? '/affiliate_application' : pathname}`,
      image: `https://affiliate.${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: isPrivateRoute ? NOINDEX_ROBOTS : DEFAULT_ROBOTS_INDEX,
      noindex: isPrivateRoute,
      hasCustomImage: false,
    };
  }

  if (host === `app.${ROOT_DOMAIN}`) {
    if (firstSegment === 'market' || firstSegment.startsWith('market_')) {
      const segments = pathname.split('/').filter(Boolean);
      let symbol = '';
      if (segments.length >= 2) {
        try {
          symbol = decodeURIComponent(segments[1]).trim().toUpperCase().slice(0, 24);
        } catch {
          symbol = '';
        }
      }
      if (symbol) {
        return {
          title: `${symbol} Live Quote, Charts & Analysis — AlphaJournal Markets`,
          description: `View ${symbol} real-time market price, technical charts, fundamentals, and company news on AlphaJournal.`,
          canonical: `https://app.${ROOT_DOMAIN}/market/${encodeURIComponent(symbol)}`,
          image: `https://app.${ROOT_DOMAIN}/icons/Icon-512.png`,
          ogType: 'website',
          robots: DEFAULT_ROBOTS_INDEX,
          noindex: false,
          hasCustomImage: false,
        };
      }
      return {
        title: 'AlphaJournal Markets — Live Quotes, Screeners & Market Movers',
        description:
          'Track live market movers, instruments, news, and institutional screeners inside AlphaJournal.',
        canonical: `https://app.${ROOT_DOMAIN}${pathname}`,
        image: `https://app.${ROOT_DOMAIN}/icons/Icon-512.png`,
        ogType: 'website',
        robots: DEFAULT_ROBOTS_INDEX,
        noindex: false,
        hasCustomImage: false,
      };
    }
    if (isExplicitPublicShare) {
      const shareLabel = firstSegment.startsWith('journal')
        ? 'Shared Trade Execution'
        : firstSegment.startsWith('strateg')
          ? 'Shared Strategy Playbook'
          : 'Shared Research Note';
      return {
        title: `${shareLabel} — AlphaJournal`,
        description:
          'View shared trading research, execution breakdowns, and risk analytics published from AlphaJournal Workspace.',
        canonical: `https://app.${ROOT_DOMAIN}${pathname}?public=true`,
        image: `https://app.${ROOT_DOMAIN}/icons/Icon-512.png`,
        ogType: 'article',
        robots: DEFAULT_ROBOTS_INDEX,
        noindex: false,
        hasCustomImage: false,
      };
    }
    return {
      title: 'AlphaJournal Workspace — Trading Journal, Research Notes & AI Copilot',
      description:
        'Log executions, build linked strategy notes, analyze risk metrics, and run real-time AI market research on AlphaJournal.',
      canonical: `https://app.${ROOT_DOMAIN}${pathname === '/' ? '/' : pathname}`,
      image: `https://app.${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: isPrivateRoute ? NOINDEX_ROBOTS : DEFAULT_ROBOTS_INDEX,
      noindex: isPrivateRoute,
      hasCustomImage: false,
    };
  }

  if (lower === '/help/privacy' || lower === '/help/privacy/') {
    return {
      title: 'Privacy Policy — AlphaJournal',
      description:
        'How AlphaJournal handles account, Google Sign-In, trading journal, community, and DPDP Act 2023 privacy rights.',
      canonical: `https://${ROOT_DOMAIN}/help/privacy`,
      image: `https://${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: DEFAULT_ROBOTS_INDEX,
      noindex: false,
      hasCustomImage: false,
      legalNoscriptHtml:
        '<main style="max-width:760px;margin:40px auto;padding:24px;color:#F5F2EE;font-family:system-ui,-apple-system,sans-serif;line-height:1.6;">' +
        '<h1>AlphaJournal Privacy Policy</h1>' +
        '<p>Effective 9 November 2026. This Privacy Policy explains how AlphaJournal collects, uses, protects, and deletes information when you use AlphaJournal web and mobile apps.</p>' +
        '<h2>Google Sign-In &amp; Account Information</h2>' +
        '<p>When you choose Sign in with Google, AlphaJournal requests only standard OpenID Connect scopes (openid, email, profile) to receive your Google email address, display name, and profile picture. We use this information strictly to authenticate your account, provision your trader profile, and synchronize your workspace across alphajournal.in subdomains. We never sell personal data or access Google Drive, Gmail, or third-party Google user data.</p>' +
        '<h2>Data Retention &amp; Privacy Requests</h2>' +
        '<p>AlphaJournal is intended for adults aged 18 or older under the DPDP Act, 2023. You may review, export, or request account deletion in Privacy settings or by emailing <a href="mailto:alphajournalin@gmail.com" style="color:#F5F2EE;">alphajournalin@gmail.com</a>.</p>' +
        '<p><a href="https://alphajournal.in/" style="color:#F5F2EE;">AlphaJournal Home</a> · <a href="https://alphajournal.in/help/terms" style="color:#F5F2EE;">Terms of Service</a></p>' +
        '</main>',
    };
  }

  if (lower === '/help/terms' || lower === '/help/terms/') {
    return {
      title: 'Terms of Service — AlphaJournal',
      description:
        'Terms of Service governing access to AlphaJournal trading journals, linked research notes, AI workspace, and verified trader community.',
      canonical: `https://${ROOT_DOMAIN}/help/terms`,
      image: `https://${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: DEFAULT_ROBOTS_INDEX,
      noindex: false,
      hasCustomImage: false,
      legalNoscriptHtml:
        '<main style="max-width:760px;margin:40px auto;padding:24px;color:#F5F2EE;font-family:system-ui,-apple-system,sans-serif;line-height:1.6;">' +
        '<h1>AlphaJournal Terms of Service</h1>' +
        '<p>Effective 9 November 2026. These Terms of Service govern access to AlphaJournal and its free and paid features.</p>' +
        '<h2>Eligibility &amp; Service Scope</h2>' +
        '<p>You must be at least 18 years old and legally able to enter a binding agreement. AlphaJournal provides self-directed trading journals, linked research notes, strategy playbooks, calculators, and community tools. AlphaJournal is not a bank, custodian, or brokerage and does not provide investment, legal, or tax advice.</p>' +
        '<h2>Contact</h2>' +
        '<p>For support or legal inquiries, contact <a href="mailto:alphajournalin@gmail.com" style="color:#F5F2EE;">alphajournalin@gmail.com</a>.</p>' +
        '<p><a href="https://alphajournal.in/" style="color:#F5F2EE;">AlphaJournal Home</a> · <a href="https://alphajournal.in/help/privacy" style="color:#F5F2EE;">Privacy Policy</a></p>' +
        '</main>',
    };
  }

  if (lower === '/help/child-safety' || lower === '/help/child-safety/') {
    return {
      title: 'Child Safety Standards & CSAE Policy — AlphaJournal',
      description:
        'AlphaJournal published standards prohibiting Child Sexual Abuse and Exploitation (CSAE) and CSAM, in-app reporting, legal compliance, and child safety contact.',
      canonical: `https://${ROOT_DOMAIN}/help/child-safety`,
      image: `https://${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: DEFAULT_ROBOTS_INDEX,
      noindex: false,
      hasCustomImage: false,
      legalNoscriptHtml:
        '<main style="max-width:760px;margin:40px auto;padding:24px;color:#F5F2EE;font-family:system-ui,-apple-system,sans-serif;line-height:1.6;">' +
        '<h1>AlphaJournal Child Safety Standards (CSAE &amp; CSAM Policy)</h1>' +
        '<p>AlphaJournal maintains a strict zero-tolerance policy against Child Sexual Abuse and Exploitation (CSAE) and Child Sexual Abuse Material (CSAM). Report child safety concerns in-app or by emailing <a href="mailto:alphajournalin@gmail.com" style="color:#F5F2EE;">alphajournalin@gmail.com</a>.</p>' +
        '</main>',
    };
  }

  if (lower === '/help' || lower.startsWith('/help/')) {
    return {
      title: 'AlphaJournal Help, Security & Legal Policies',
      description:
        'Documentation, end-to-end encryption overview, privacy policy, and platform guides for AlphaJournal.',
      canonical: `https://${ROOT_DOMAIN}${pathname}`,
      image: `https://${ROOT_DOMAIN}/icons/Icon-512.png`,
      ogType: 'website',
      robots: DEFAULT_ROBOTS_INDEX,
      noindex: false,
      hasCustomImage: false,
    };
  }

  return {
    title: 'AlphaJournal — Institutional Trading Journal, AI Playbooks & Market Community',
    description:
      'Log trades, write linked research notes, track strategy playbooks, and collaborate with verified traders on AlphaJournal. Available in Free, Basic (₹299/mo), and Pro (₹499/mo) tiers.',
    canonical: `${origin}${pathname === '/' ? '/' : pathname}`,
    image: fallbackImage,
    ogType: 'website',
    robots: isPrivateRoute ? NOINDEX_ROBOTS : DEFAULT_ROBOTS_INDEX,
    noindex: isPrivateRoute,
    hasCustomImage: false,
  };
}

async function fetchSupabaseJson(env, pathAndQuery, cacheTtl = 300) {
  if (!env?.SUPABASE_URL || !env?.SUPABASE_ANON_KEY) return null;
  const url = `${env.SUPABASE_URL}${pathAndQuery}`;
  try {
    const res = await fetch(url, {
      headers: {
        apikey: env.SUPABASE_ANON_KEY,
        Authorization: `Bearer ${env.SUPABASE_ANON_KEY}`,
      },
      cf: { cacheTtl, cacheEverything: true },
    });
    if (!res.ok) return null;
    return await res.json();
  } catch (_) {
    return null;
  }
}

export function resolvePublicStorageUrl(env, bucket, rawValue) {
  const raw = String(rawValue || '').trim();
  if (!raw || raw.startsWith('data:') || raw.startsWith('file:')) return '';

  const base = String(env?.SUPABASE_URL || '').trim().replace(/\/+$/, '');
  const marker = `/storage/v1/object/`;
  if (/^https?:\/\//i.test(raw)) {
    try {
      const u = new URL(raw);
      const idx = u.pathname.indexOf(marker);
      if (idx !== -1) {
        const tail = u.pathname.slice(idx + marker.length);
        const parts = tail.split('/').filter(Boolean);
        // Expected: <accessType>/<bucket>/<...key>
        if (parts.length >= 3 && parts[1] === bucket) {
          const objectPath = parts.slice(2).join('/');
          return `${u.origin}/storage/v1/object/public/${bucket}/${objectPath}`;
        }
      }
    } catch (_) {
      return raw;
    }
    return raw;
  }

  if (!base) return '';
  const cleanPath = raw.replace(new RegExp(`^/+|^${bucket}/+`), '').replace(/^\/+/, '');
  if (!cleanPath || cleanPath.includes('..')) return '';
  return `${base}/storage/v1/object/public/${bucket}/${cleanPath}`;
}

async function loadPost(env, id) {
  const select =
    'body,created_at,profiles!community_posts_author_id_fkey(display_name,handle),' +
    'community_post_attachments(kind,url)';
  const rows = await fetchSupabaseJson(
    env,
    `/rest/v1/community_posts?id=eq.${id}&select=${encodeURIComponent(select)}&limit=1`,
    300,
  );
  const row = Array.isArray(rows) ? rows[0] || null : null;
  if (row && Array.isArray(row.community_post_attachments)) {
    row.community_post_attachments = row.community_post_attachments.map((att) => {
      if (att && att.kind === 'image' && att.url) {
        const normalized = resolvePublicStorageUrl(env, 'community-attachments', att.url);
        return normalized ? { ...att, url: normalized } : att;
      }
      return att;
    });
  }
  return row;
}

async function loadProfile(env, rawHandle) {
  const clean = String(rawHandle || '').replace(/^@/, '');
  if (!clean) return null;
  const filter = encodeURIComponent(`(handle.eq.${clean},handle.eq.@${clean})`);
  const rows = await fetchSupabaseJson(
    env,
    `/rest/v1/profiles?select=display_name,handle,bio,avatar_url&or=${filter}&limit=1`,
    300,
  );
  const profile = Array.isArray(rows) ? rows[0] || null : null;
  if (profile && profile.avatar_url) {
    const normalized = resolvePublicStorageUrl(env, 'avatars', profile.avatar_url);
    if (normalized) profile.avatar_url = normalized;
  }
  return profile;
}

export async function buildDynamicSitemapXml(env) {
  const staticUrls = [
    { loc: `https://${ROOT_DOMAIN}/`, changefreq: 'daily', priority: '1.0' },
    { loc: `https://${ROOT_DOMAIN}/help`, changefreq: 'weekly', priority: '0.6' },
    { loc: `https://${ROOT_DOMAIN}/help/privacy`, changefreq: 'monthly', priority: '0.5' },
    { loc: `https://${ROOT_DOMAIN}/help/terms`, changefreq: 'monthly', priority: '0.5' },
    { loc: `https://${ROOT_DOMAIN}/help/child-safety`, changefreq: 'monthly', priority: '0.5' },
    { loc: `https://app.${ROOT_DOMAIN}/`, changefreq: 'daily', priority: '0.9' },
    { loc: `https://app.${ROOT_DOMAIN}/market`, changefreq: 'hourly', priority: '0.9' },
    { loc: `https://community.${ROOT_DOMAIN}/`, changefreq: 'hourly', priority: '0.9' },
    { loc: `https://community.${ROOT_DOMAIN}/community_feed`, changefreq: 'hourly', priority: '0.9' },
    { loc: `https://affiliate.${ROOT_DOMAIN}/affiliate_application`, changefreq: 'weekly', priority: '0.8' },
  ];

  const [posts, profiles] = await Promise.all([
    fetchSupabaseJson(
      env,
      '/rest/v1/community_posts?select=id,created_at&order=created_at.desc&limit=200',
      1800,
    ),
    fetchSupabaseJson(
      env,
      '/rest/v1/profiles?select=handle,created_at&handle=not.is.null&limit=200',
      1800,
    ),
  ]);

  const dynamicUrls = [];
  if (Array.isArray(posts)) {
    for (const p of posts) {
      if (!p?.id || !/^[0-9a-fA-F-]{36}$/.test(p.id)) continue;
      dynamicUrls.push({
        loc: `https://community.${ROOT_DOMAIN}/community/post/${p.id}?public=true`,
        lastmod: p.created_at ? String(p.created_at).slice(0, 10) : null,
        changefreq: 'daily',
        priority: '0.7',
      });
    }
  }
  if (Array.isArray(profiles)) {
    for (const pr of profiles) {
      const clean = String(pr?.handle || '').replace(/^@/, '').trim();
      if (!clean || !/^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/.test(clean)) continue;
      dynamicUrls.push({
        loc: `https://community.${ROOT_DOMAIN}/@${encodeURIComponent(clean)}`,
        lastmod: pr.created_at ? String(pr.created_at).slice(0, 10) : null,
        changefreq: 'weekly',
        priority: '0.6',
      });
    }
  }

  const lines = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">',
    ...[...staticUrls, ...dynamicUrls].map((entry) => {
      const parts = [
        '  <url>',
        `    <loc>${escXml(entry.loc)}</loc>`,
        ...(entry.lastmod ? [`    <lastmod>${escXml(entry.lastmod)}</lastmod>`] : []),
        `    <changefreq>${entry.changefreq}</changefreq>`,
        `    <priority>${entry.priority}</priority>`,
        '  </url>',
      ];
      return parts.join('\n');
    }),
    '</urlset>',
    '',
  ];
  return lines.join('\n');
}

function applySeoRewriter(response, seo) {
  const setMeta = (attr, key, value) => ({
    element(el) {
      if (el.getAttribute(attr) === key) el.setAttribute('content', value);
    },
  });

  let rewriter = new HTMLRewriter()
    .on('title', { element: (el) => el.setInnerContent(seo.title) })
    .on('link', {
      element(el) {
        if (el.getAttribute('rel') === 'canonical') {
          el.setAttribute('href', seo.canonical);
        }
      },
    })
    .on('meta', setMeta('name', 'title', seo.title))
    .on('meta', setMeta('name', 'description', seo.description))
    .on('meta', setMeta('name', 'robots', seo.robots))
    .on('meta', setMeta('property', 'og:type', seo.ogType))
    .on('meta', setMeta('property', 'og:title', seo.title))
    .on('meta', setMeta('property', 'og:description', seo.description))
    .on('meta', setMeta('property', 'og:url', seo.canonical))
    .on('meta', setMeta('property', 'og:image', seo.image))
    .on('meta', setMeta('name', 'twitter:title', seo.title))
    .on('meta', setMeta('name', 'twitter:description', seo.description))
    .on('meta', setMeta('name', 'twitter:url', seo.canonical))
    .on('meta', setMeta('name', 'twitter:image', seo.image));

  if (seo.hasCustomImage) {
    rewriter = rewriter
      .on('meta', setMeta('property', 'og:image:width', '1200'))
      .on('meta', setMeta('property', 'og:image:height', '630'));
  }

  if (seo.legalNoscriptHtml) {
    rewriter = rewriter.on('noscript', {
      element(el) {
        el.setInnerContent(seo.legalNoscriptHtml, { html: true });
      },
    });
  }

  return rewriter.transform(response);
}

export function buildChildSafetyHtml() {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Child Safety Standards &amp; CSAE Policy — AlphaJournal</title>
  <meta name="description" content="AlphaJournal published standards prohibiting Child Sexual Abuse and Exploitation (CSAE) and CSAM, in-app reporting, legal compliance, and child safety contact." />
  <meta name="robots" content="${DEFAULT_ROBOTS_INDEX}" />
  <link rel="canonical" href="https://${ROOT_DOMAIN}/help/child-safety" />
  <meta property="og:type" content="website" />
  <meta property="og:title" content="Child Safety Standards &amp; CSAE Policy — AlphaJournal" />
  <meta property="og:description" content="AlphaJournal published standards prohibiting Child Sexual Abuse and Exploitation (CSAE) and CSAM, in-app reporting, legal compliance, and child safety contact." />
  <meta property="og:url" content="https://${ROOT_DOMAIN}/help/child-safety" />
  <meta property="og:image" content="https://${ROOT_DOMAIN}/icons/Icon-512.png" />
  <link rel="icon" href="/favicon.ico" />
  <style>
    :root {
      color-scheme: dark;
      --bg: #0b0d11;
      --surface: #131720;
      --border: #242b38;
      --text: #f5f2ee;
      --muted: #b5bcc9;
      --accent: #e5c07b;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 0;
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      line-height: 1.65;
    }
    main {
      max-width: 800px;
      margin: 0 auto;
      padding: 40px 20px 64px;
    }
    header {
      border-bottom: 1px solid var(--border);
      padding-bottom: 20px;
      margin-bottom: 28px;
    }
    .eyebrow {
      font-size: 0.85rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
      color: var(--accent);
      margin: 0 0 8px;
    }
    h1 {
      font-size: clamp(1.65rem, 3.5vw, 2.25rem);
      line-height: 1.2;
      margin: 0 0 10px;
    }
    .meta {
      color: var(--muted);
      font-size: 0.92rem;
      margin: 0;
    }
    section {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 20px 22px;
      margin-bottom: 18px;
    }
    h2 {
      font-size: 1.15rem;
      margin: 0 0 10px;
      color: var(--text);
    }
    p, li {
      color: var(--muted);
      margin: 0 0 10px;
    }
    p:last-child, ul:last-child { margin-bottom: 0; }
    ul {
      padding-left: 20px;
      margin: 0 0 10px;
    }
    strong { color: var(--text); }
    a {
      color: var(--accent);
      text-decoration: underline;
    }
    footer {
      margin-top: 28px;
      padding-top: 20px;
      border-top: 1px solid var(--border);
      font-size: 0.92rem;
      color: var(--muted);
    }
    nav a { margin-right: 16px; }
  </style>
</head>
<body>
  <main>
    <header>
      <p class="eyebrow">AlphaJournal Safety &amp; Trust Policy</p>
      <h1>Child Safety Standards (CSAE &amp; CSAM Policy)</h1>
      <p class="meta">Applies to <strong>AlphaJournal</strong> (Android package <code>com.nk2552003.alphajournal</code>, iOS, desktop, and web at <code>alphajournal.in</code>) &middot; Updated 4 December 2026</p>
    </header>

    <section>
      <h2>1. Zero Tolerance for Child Sexual Abuse and Exploitation (CSAE)</h2>
      <p><strong>AlphaJournal</strong> strictly prohibits Child Sexual Abuse and Exploitation (CSAE) and Child Sexual Abuse Material (CSAM) across all product surfaces, including Community posts, comments, profiles, private messages, shared records, notes, attachments, and media uploads.</p>
      <ul>
        <li>Creating, uploading, storing, sharing, requesting, or linking to CSAM or any sexualized depiction of minors is strictly forbidden.</li>
        <li>Grooming, solicitation, sextortion, trafficking, or any form of sexual exploitation or endangerment of minors is strictly forbidden.</li>
        <li>Any account or content found to violate these standards is removed immediately and permanently banned.</li>
      </ul>
    </section>

    <section>
      <h2>2. Adults-Only Eligibility (18+)</h2>
      <p>AlphaJournal is a financial journaling, research, and trader community platform intended strictly for adults aged <strong>18 years or older</strong>. Minors are not permitted to create accounts or participate in AlphaJournal Community or Private Messages. If we learn that an account belongs to a minor or involves child endangerment, we take prompt action to restrict and remove the account.</p>
    </section>

    <section>
      <h2>3. In-App Reporting and User Safety Controls</h2>
      <p>Users can report child safety concerns, harmful content, or abusive accounts directly inside the AlphaJournal app:</p>
      <ul>
        <li><strong>Report content:</strong> Open the options menu on any Community post, profile, or message thread and select <strong>Report</strong> to flag child safety violations, abuse, or harmful material for urgent review.</li>
        <li><strong>Block users:</strong> Block any account directly from their profile or thread to immediately prevent further messages or interaction.</li>
        <li><strong>Direct escalation:</strong> Urgent child safety concerns may also be sent directly to our safety contact at <a href="mailto:alphajournalin@gmail.com">alphajournalin@gmail.com</a> with the subject <strong>Child Safety Report</strong>.</li>
      </ul>
    </section>

    <section>
      <h2>4. Enforcement, Moderation, and Evidence Preservation</h2>
      <p>All child safety reports are prioritized for immediate review. When CSAM or CSAE is detected or reported, AlphaJournal:</p>
      <ul>
        <li>Immediately removes or disables access to the offending content and attachments;</li>
        <li>Suspends and permanently terminates offending user accounts;</li>
        <li>Preserves relevant account and incident records securely as required by applicable law to assist law enforcement investigations.</li>
      </ul>
    </section>

    <section>
      <h2>5. Compliance with Child Safety Laws and Reporting to Authorities</h2>
      <p>AlphaJournal complies with all applicable regional, national, and international child safety laws, including India's Protection of Children from Sexual Offences (POCSO) Act and Information Technology Act/Rules. Confirmed instances of CSAM or CSAE are reported promptly to relevant regional and national authorities, including national cybercrime reporting portals and the National Center for Missing &amp; Exploited Children (NCMEC) where applicable.</p>
    </section>

    <section>
      <h2>6. Designated Child Safety Point of Contact</h2>
      <p>For child safety inquiries, CSAM/CSAE prevention practices, regulatory requests, or urgent reports regarding AlphaJournal, contact our designated Child Safety Point of Contact:</p>
      <p><strong>Email:</strong> <a href="mailto:alphajournalin@gmail.com">alphajournalin@gmail.com</a><br />
      <strong>Organization / App:</strong> AlphaJournal (<code>com.nk2552003.alphajournal</code>)<br />
      <strong>Website:</strong> <a href="https://${ROOT_DOMAIN}/">https://${ROOT_DOMAIN}/</a></p>
    </section>

    <footer>
      <nav aria-label="Related policies">
        <a href="https://${ROOT_DOMAIN}/">AlphaJournal Home</a>
        <a href="https://${ROOT_DOMAIN}/help/privacy">Privacy Policy</a>
        <a href="https://${ROOT_DOMAIN}/help/terms">Terms of Service</a>
        <a href="https://${ROOT_DOMAIN}/help">Help &amp; Policies</a>
      </nav>
    </footer>
  </main>
</body>
</html>`;
}

export function logWorkerEvent(level, event, details = {}) {
  const payload = {
    ts: new Date().toISOString(),
    source: 'cloudflare_worker',
    level,
    event,
    ...details,
  };
  const line = JSON.stringify(payload);
  if (level === 'error') {
    console.error(line);
  } else {
    console.log(line);
  }
}

export default {
  async fetch(request, env) {
    const startedAt = Date.now();
    const requestUrl = new URL(request.url);
    const redirectTo = resolveRedirectUrl(request.url, request.method);
    if (redirectTo) {
      logWorkerEvent('info', 'worker_redirect', {
        host: requestUrl.hostname.toLowerCase(),
        path: requestUrl.pathname,
        target_host: new URL(redirectTo).hostname.toLowerCase(),
        status: 308,
        duration_ms: Date.now() - startedAt,
      });
      return new Response(null, {
        status: 308,
        headers: {
          Location: redirectTo,
          'Strict-Transport-Security': 'max-age=63072000; includeSubDomains; preload',
          'X-Content-Type-Options': 'nosniff',
          'X-Frame-Options': 'DENY',
          'Referrer-Policy': 'strict-origin-when-cross-origin',
        },
      });
    }

    const url = requestUrl;
    const host = url.hostname.toLowerCase();
    const baseSecurityHeaders = {
      'Strict-Transport-Security': 'max-age=63072000; includeSubDomains; preload',
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'strict-origin-when-cross-origin',
    };

    if (url.pathname === '/robots.txt' && host === `admin.${ROOT_DOMAIN}`) {
      return new Response('User-agent: *\nDisallow: /\n', {
        status: 200,
        headers: {
          ...baseSecurityHeaders,
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'public, max-age=3600',
        },
      });
    }

    if (url.pathname === '/sitemap.xml' && (request.method === 'GET' || request.method === 'HEAD')) {
      if (host === `admin.${ROOT_DOMAIN}`) {
        logWorkerEvent('info', 'worker_sitemap_blocked', {
          host,
          status: 404,
          duration_ms: Date.now() - startedAt,
        });
        return new Response('Not Found', {
          status: 404,
          headers: { ...baseSecurityHeaders, 'X-Robots-Tag': NOINDEX_ROBOTS },
        });
      }
      const xml = await buildDynamicSitemapXml(env);
      const urlCount = (xml.match(/<url>/g) || []).length;
      logWorkerEvent('info', 'worker_sitemap_served', {
        host,
        status: 200,
        url_count: urlCount,
        duration_ms: Date.now() - startedAt,
      });
      return new Response(request.method === 'HEAD' ? null : xml, {
        status: 200,
        headers: {
          ...baseSecurityHeaders,
          'Content-Type': 'application/xml; charset=utf-8',
          'Cache-Control': 'public, max-age=1800',
        },
      });
    }

    const lowerPath = url.pathname.toLowerCase();
    if (
      (lowerPath === '/child-safety' || lowerPath === '/child-safety/') &&
      (request.method === 'GET' || request.method === 'HEAD')
    ) {
      return new Response(null, {
        status: 308,
        headers: {
          ...baseSecurityHeaders,
          Location: `https://${ROOT_DOMAIN}/help/child-safety`,
        },
      });
    }

    if (
      (lowerPath === '/help/child-safety' || lowerPath === '/help/child-safety/') &&
      (request.method === 'GET' || request.method === 'HEAD')
    ) {
      const html = buildChildSafetyHtml();
      logWorkerEvent('info', 'worker_legal_page_served', {
        host,
        path: url.pathname,
        status: 200,
        duration_ms: Date.now() - startedAt,
      });
      return new Response(request.method === 'HEAD' ? null : html, {
        status: 200,
        headers: {
          ...baseSecurityHeaders,
          'Content-Type': 'text/html; charset=utf-8',
          'Cache-Control': 'public, max-age=3600',
          'Content-Security-Policy':
            "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; base-uri 'self'; form-action 'none'; frame-ancestors 'none'",
        },
      });
    }

    const page = withRuntimeCacheHeaders(
      await env.ASSETS.fetch(request),
      url.pathname,
    );
    const ct = page.headers.get('content-type') || '';
    const isRuntimeAssetRequest =
      FLUTTER_RUNTIME_PATH.test(url.pathname) ||
      FLUTTER_ENGINE_ASSET_PATH.test(url.pathname) ||
      REVALIDATED_RUNTIME_PATHS.has(url.pathname) ||
      FRESH_RUNTIME_PATHS.has(url.pathname) ||
      lowerPath.startsWith('/assets/') ||
      lowerPath.startsWith('/canvaskit/');
    if (isRuntimeAssetRequest && ct.includes('text/html')) {
      return new Response('Not Found', {
        status: 404,
        headers: {
          ...baseSecurityHeaders,
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'no-cache, no-store, must-revalidate',
        },
      });
    }
    if (!ct.includes('text/html') && !POST_PATH.test(url.pathname) && !HANDLE_PATH.test(url.pathname)) {
      return page;
    }

    const postMatch = POST_PATH.exec(url.pathname);
    const handleMatch = HANDLE_PATH.exec(url.pathname);

    let post = null;
    let profile = null;
    if (request.method === 'GET') {
      if (postMatch) {
        post = await loadPost(env, postMatch[1]);
      } else if (handleMatch) {
        profile = await loadProfile(env, handleMatch[1]);
      }
    }

    const seo = resolvePageSeo(url, { post, profile });
    const headers = new Headers(page.headers);
    headers.set(
      'Cache-Control',
      post || profile
        ? 'no-cache, max-age=0, must-revalidate'
        : 'no-cache, no-store, must-revalidate',
    );
    if (
      request.method === 'GET' &&
      page.status === 200 &&
      url.protocol === 'https:' &&
      isAlphajournalHost(host) &&
      !hasCookieValue(request.headers.get('cookie'), CACHE_GEN_COOKIE, CACHE_GEN_VALUE)
    ) {
      headers.set('Clear-Site-Data', '"cache"');
      headers.append(
        'Set-Cookie',
        `${CACHE_GEN_COOKIE}=${CACHE_GEN_VALUE}; Path=/; Max-Age=31536000; SameSite=Lax; Secure`,
      );
    }
    if (seo.noindex) {
      headers.set('X-Robots-Tag', NOINDEX_ROBOTS);
    }

    logWorkerEvent('info', 'worker_seo_served', {
      host,
      path: url.pathname,
      status: page.status,
      seo_kind: post ? 'post' : profile ? 'profile' : 'static',
      entity_found: post ? true : profile ? true : undefined,
      noindex: Boolean(seo.noindex),
      duration_ms: Date.now() - startedAt,
    });

    const baseResponse = new Response(page.body, {
      status: page.status,
      statusText: page.statusText,
      headers,
    });

    if (typeof HTMLRewriter === 'undefined') {
      return baseResponse;
    }
    return applySeoRewriter(baseResponse, seo);
  },
};
