(() => {
  'use strict';

  const BUILD_STAMP_KEY = 'aj_web_build_v1';
  const LEGACY_WORKER_PATH = '/flutter_service_worker.js';
  const CLEANUP_TIMEOUT_MS = 3000;
  const CHUNK_COOLDOWN_MS = 60000;
  const EPHEMERAL_PREFIXES = [
    'flutter.aj_swr_v1:',
    'flutter.aj_throttle_v1:',
    'flutter.aj_recent_ids_v1:',
  ];
  const EPHEMERAL_EXACT_KEYS = [
    'flutter.auth_session_profile',
    'flutter.auth_session_affiliate_profile',
    'flutter.app_scaffold_last_destination',
  ];

  let reloading = false;

  const withTimeout = (promise, ms) => {
    if (typeof setTimeout !== 'function' || ms <= 0) return promise;
    let timer;
    const timeoutPromise = new Promise(resolve => {
      timer = setTimeout(resolve, ms);
    });
    return Promise.race([
      promise.catch(() => {}),
      timeoutPromise,
    ]).finally(() => {
      if (typeof clearTimeout === 'function' && timer !== undefined) {
        clearTimeout(timer);
      }
    });
  };

  const isLegacyFlutterWorker = scriptUrl => {
    if (!scriptUrl || typeof scriptUrl !== 'string') return false;
    try {
      const base =
        (typeof window !== 'undefined' && window.location && window.location.href) ||
        'https://alphajournal.in/';
      return new URL(scriptUrl, base).pathname.endsWith(LEGACY_WORKER_PATH);
    } catch (_) {
      return scriptUrl.endsWith(LEGACY_WORKER_PATH);
    }
  };

  const clearFlutterCaches = async () => {
    const cacheApi =
      (typeof window !== 'undefined' && window.caches) ||
      (typeof caches !== 'undefined' ? caches : null);
    if (!cacheApi || typeof cacheApi.keys !== 'function') return;
    const names = await cacheApi.keys();
    await Promise.all(
      names
        .filter(name => typeof name === 'string' && name.startsWith('flutter-'))
        .map(name => cacheApi.delete(name)),
    );
  };

  const removeLegacyWorkers = async () => {
    if (
      typeof navigator === 'undefined' ||
      !navigator.serviceWorker ||
      typeof navigator.serviceWorker.getRegistrations !== 'function'
    ) {
      return;
    }
    const registrations = await navigator.serviceWorker.getRegistrations();
    await Promise.all(
      registrations
        .filter(registration => {
          const worker =
            registration.active ||
            registration.waiting ||
            registration.installing;
          return worker && isLegacyFlutterWorker(worker.scriptURL);
        })
        .map(registration => registration.unregister()),
    );
  };

  const clearCachesAndLegacyWorkers = async (timeoutMs = CLEANUP_TIMEOUT_MS) => {
    await withTimeout(
      Promise.all([
        clearFlutterCaches().catch(() => {}),
        removeLegacyWorkers().catch(() => {}),
      ]),
      timeoutMs,
    );
  };

  const getBuildId = () => {
    try {
      if (typeof document === 'undefined' || !document.querySelector) return '';
      const meta = document.querySelector('meta[name="aj-build-id"]');
      return String((meta && meta.getAttribute('content')) || '').trim();
    } catch (_) {
      return '';
    }
  };

  const safeLocalStorage = () => {
    try {
      if (typeof window !== 'undefined' && window.localStorage) {
        return window.localStorage;
      }
      if (typeof localStorage !== 'undefined') return localStorage;
    } catch (_) {}
    return null;
  };

  const safeSessionStorage = () => {
    try {
      if (typeof window !== 'undefined' && window.sessionStorage) {
        return window.sessionStorage;
      }
      if (typeof sessionStorage !== 'undefined') return sessionStorage;
    } catch (_) {}
    return null;
  };

  const clearEphemeralLocalStorage = () => {
    const store = safeLocalStorage();
    if (!store) return 0;
    let removed = 0;
    try {
      const keysToRemove = [];
      for (let i = 0; i < store.length; i++) {
        const key = store.key(i);
        if (!key) continue;
        if (
          EPHEMERAL_EXACT_KEYS.includes(key) ||
          EPHEMERAL_PREFIXES.some(prefix => key.startsWith(prefix))
        ) {
          keysToRemove.push(key);
        }
      }
      for (const key of keysToRemove) {
        try {
          store.removeItem(key);
          removed++;
        } catch (_) {}
      }
    } catch (_) {}
    return removed;
  };

  const clearRecoverySessionFlags = () => {
    const store = safeSessionStorage();
    if (!store) return;
    try {
      const toRemove = [];
      for (let i = 0; i < store.length; i++) {
        const key = store.key(i);
        if (
          key &&
          (key.startsWith('aj_startup_reload_') ||
            key.startsWith('aj_chunk_reload_') ||
            key === 'aj_flutter_worker_cleanup_v1')
        ) {
          toRemove.push(key);
        }
      }
      for (const key of toRemove) {
        try {
          store.removeItem(key);
        } catch (_) {}
      }
    } catch (_) {}
  };

  const expireAllReadableCookies = () => {
    try {
      if (typeof document === 'undefined' || typeof document.cookie !== 'string') {
        return;
      }
      const host = String(
        (typeof window !== 'undefined' &&
          window.location &&
          window.location.hostname) ||
          '',
      ).toLowerCase();
      const isProd =
        host === 'alphajournal.in' || host.endsWith('.alphajournal.in');
      const secure =
        typeof window !== 'undefined' &&
        window.location &&
        window.location.protocol === 'https:'
          ? '; Secure'
          : '';
      const names = new Set();
      for (const part of document.cookie.split(';')) {
        const eq = part.indexOf('=');
        if (eq > 0) {
          const name = part.slice(0, eq).trim();
          if (name) names.add(name);
        }
      }
      names.forEach(name => {
        document.cookie =
          name + '=; Path=/; Max-Age=0; SameSite=Lax' + secure;
        if (isProd) {
          document.cookie =
            name +
            '=; Domain=.alphajournal.in; Path=/; Max-Age=0; SameSite=Lax' +
            secure;
        }
      });
    } catch (_) {}
  };

  const pruneStaleBuildStorage = explicitBuildId => {
    const currentBuild = String(
      explicitBuildId !== undefined ? explicitBuildId : getBuildId(),
    ).trim();
    if (!currentBuild) return false;
    const store = safeLocalStorage();
    if (!store) return false;
    try {
      const previousBuild = String(store.getItem(BUILD_STAMP_KEY) || '').trim();
      if (previousBuild === currentBuild) return false;
      if (previousBuild) {
        // Build changed: drop only ephemeral caches and cached profile snapshots
        // while keeping auth session tokens, consent choices, and theme prefs.
        clearEphemeralLocalStorage();
      }
      store.setItem(BUILD_STAMP_KEY, currentBuild);
      return Boolean(previousBuild);
    } catch (_) {
      return false;
    }
  };

  const isOAuthCallbackUrl = rawHref => {
    try {
      const href = String(
        rawHref ||
          (typeof window !== 'undefined' &&
            window.location &&
            window.location.href) ||
          '',
      );
      if (!href) return false;
      const parsed = new URL(href);
      if (
        parsed.searchParams.has('code') ||
        parsed.searchParams.has('token_hash') ||
        parsed.searchParams.get('app_return') === '1'
      ) {
        return true;
      }
      const hash = String(parsed.hash || '');
      return /(?:^|[#&])(id_token|access_token|refresh_token)=/i.test(hash);
    } catch (_) {
      return false;
    }
  };

  const clearRefreshQueryParam = () => {
    try {
      if (
        typeof window === 'undefined' ||
        !window.location ||
        !window.history ||
        typeof window.history.replaceState !== 'function'
      ) {
        return;
      }
      const parsed = new URL(window.location.href);
      if (!parsed.searchParams.has('app_version_refresh')) return;
      parsed.searchParams.delete('app_version_refresh');
      const query = parsed.searchParams.toString();
      const clean = parsed.pathname + (query ? '?' + query : '') + parsed.hash;
      window.history.replaceState(null, '', clean);
    } catch (_) {}
  };

  const navigateCacheBusted = () => {
    const target = new URL(window.location.href);
    target.searchParams.set('app_version_refresh', Date.now().toString());
    window.location.replace(target.toString());
  };

  window.alphajournalUpdate = {
    getBuildId,
    isOAuthCallbackUrl,
    clearCachesAndLegacyWorkers,
    clearRefreshQueryParam,
    pruneStaleBuildStorage,
    async reload() {
      if (reloading) return true;
      reloading = true;
      try {
        await clearCachesAndLegacyWorkers();
      } catch (_) {
        // Reloading is still the safe fallback when browser cache APIs fail.
      }
      navigateCacheBusted();
      return true;
    },
    async reloadOnceForChunk(prefix = 'aj_chunk_reload_v1') {
      if (reloading || isOAuthCallbackUrl()) return false;
      const buildId = getBuildId();
      const key = buildId ? `${prefix}:${buildId}` : prefix;
      const store = safeSessionStorage();
      const now = Date.now();
      if (store) {
        try {
          const prev = store.getItem(key);
          if (buildId && prev === '1') return false;
          if (!buildId && prev && now - Number(prev) < CHUNK_COOLDOWN_MS) {
            return false;
          }
          store.setItem(key, buildId ? '1' : String(now));
        } catch (_) {
          return false;
        }
      } else {
        return false;
      }
      return this.reload();
    },
    async resetCachedDataAndReload(options) {
      if (reloading) return true;
      reloading = true;
      const includeSession = Boolean(options && options.includeSession);
      try {
        clearRecoverySessionFlags();
        if (includeSession) {
          const local = safeLocalStorage();
          const session = safeSessionStorage();
          try {
            if (local) local.clear();
          } catch (_) {}
          try {
            if (session) session.clear();
          } catch (_) {}
          expireAllReadableCookies();
        } else {
          clearEphemeralLocalStorage();
          const currentBuild = getBuildId();
          const local = safeLocalStorage();
          if (local && currentBuild) {
            try {
              local.setItem(BUILD_STAMP_KEY, currentBuild);
            } catch (_) {}
          }
        }
        await clearCachesAndLegacyWorkers();
      } catch (_) {
        // Proceed with cache-busted reload even if a storage API throws.
      }
      navigateCacheBusted();
      return true;
    },
  };
})();
