const ALLOWED_ORIGINS = new Set([
  'https://alphajournal.in',
  'https://www.alphajournal.in',
  'https://app.alphajournal.in',
  'https://community.alphajournal.in',
  'https://affiliate.alphajournal.in',
  'https://admin.alphajournal.in',
]);

function baseAppUrl() {
  return new URL('../', self.registration.scope).href;
}

function clampText(raw, max, fallback) {
  if (typeof raw !== 'string') return fallback;
  const clean = raw.replace(/[\r\n\t]+/g, ' ').replace(/\s+/g, ' ').trim();
  if (!clean) return fallback;
  return clean.length <= max ? clean : `${clean.slice(0, max - 1).trimEnd()}…`;
}

function sanitizeImageUrl(raw) {
  if (typeof raw !== 'string' || !raw.trim()) return undefined;
  try {
    const parsed = new URL(raw.trim());
    if (parsed.protocol !== 'https:' || parsed.username || parsed.password || parsed.port) {
      return undefined;
    }
    const host = parsed.hostname.toLowerCase();
    const isSupabasePublic =
      host.endsWith('.supabase.co') &&
      parsed.pathname.startsWith('/storage/v1/object/public/');
    const isAlphaJournal =
      host === 'alphajournal.in' || host.endsWith('.alphajournal.in');
    return isSupabasePublic || isAlphaJournal ? parsed.toString() : undefined;
  } catch (_) {
    return undefined;
  }
}

function sanitizeDeepLink(raw) {
  const fallback = baseAppUrl();
  if (typeof raw !== 'string' || !raw.trim()) return fallback;
  try {
    const scopeOrigin = new URL(fallback).origin;
    const parsed = new URL(raw.trim(), fallback);
    if (
      parsed.protocol === 'https:' &&
      (ALLOWED_ORIGINS.has(parsed.origin) || parsed.origin === scopeOrigin)
    ) {
      return parsed.toString();
    }
    if (
      parsed.origin === scopeOrigin &&
      (parsed.hostname === 'localhost' || parsed.hostname === '127.0.0.1')
    ) {
      return parsed.toString();
    }
    return fallback;
  } catch (_) {
    return fallback;
  }
}

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));

self.addEventListener('push', event => {
  let data = {};
  try {
    data = event.data?.json() || {};
  } catch (_) {
    /* Never display raw unparsed payloads. */
  }
  const title = clampText(data.title, 72, 'AlphaJournal');
  const body = clampText(
    data.body,
    180,
    'You have new activity. Open AlphaJournal to view it.',
  );
  const tag = clampText(
    typeof data.tag === 'string' && data.tag ? data.tag : data.id,
    64,
    'activity',
  );
  const notificationId = typeof data.id === 'string' ? data.id : '';
  const deepLink = sanitizeDeepLink(data.deep_link);
  const image = sanitizeImageUrl(data.image);
  const options = {
    body,
    tag,
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    data: {
      url: deepLink,
      notificationId,
      type: typeof data.type === 'string' ? data.type : '',
      category: typeof data.category === 'string' ? data.category : '',
    },
  };
  if (image) {
    options.image = image;
  }
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener('notificationclick', event => {
  event.notification.close();
  const payload = event.notification.data || {};
  const targetUrl = sanitizeDeepLink(payload.url);
  const notificationId =
    typeof payload.notificationId === 'string' ? payload.notificationId : '';
  const targetOrigin = new URL(targetUrl).origin;

  event.waitUntil((async () => {
    const clients = await self.clients.matchAll({
      type: 'window',
      includeUncontrolled: true,
    });
    const sameOriginClient = clients.find(c => {
      try {
        return new URL(c.url).origin === targetOrigin;
      } catch (_) {
        return false;
      }
    });
    if (sameOriginClient) {
      sameOriginClient.postMessage({
        type: 'alphajournal:open-notification',
        notificationId,
        deepLink: targetUrl,
      });
      return sameOriginClient.focus();
    }
    return self.clients.openWindow(targetUrl);
  })());
});
