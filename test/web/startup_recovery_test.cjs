const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const appUpdateSource = fs.readFileSync('web/app_update.js', 'utf8');
const bootstrapRaw = fs.readFileSync('web/flutter_bootstrap.js', 'utf8');
const bootstrapSource = bootstrapRaw
  .replace('{{flutter_js}}', '')
  .replace('{{flutter_build_config}}', '');
const indexHtml = fs.readFileSync('web/index.html', 'utf8');

function createMemoryStorage(initial = {}, { throwOnRead = false } = {}) {
  const map = new Map(Object.entries(initial));
  return {
    get length() {
      if (throwOnRead) throw new Error('SecurityError');
      return map.size;
    },
    key(index) {
      if (throwOnRead) throw new Error('SecurityError');
      return [...map.keys()][index] ?? null;
    },
    getItem(key) {
      if (throwOnRead) throw new Error('SecurityError');
      return map.has(key) ? map.get(key) : null;
    },
    setItem(key, value) {
      if (throwOnRead) throw new Error('SecurityError');
      map.set(String(key), String(value));
    },
    removeItem(key) {
      if (throwOnRead) throw new Error('SecurityError');
      map.delete(String(key));
    },
    clear() {
      if (throwOnRead) throw new Error('SecurityError');
      map.clear();
    },
    dump() {
      return Object.fromEntries(map.entries());
    },
  };
}

function loadAppUpdate({
  href = 'https://app.alphajournal.in/workspace',
  buildId = '1.0.0-beta.4-5-abc12345',
  localInitial = {},
  sessionInitial = {},
  cookie = '',
  cachesList = ['flutter-app-manifest', 'other-cache'],
  registrations = [],
} = {}) {
  const local = createMemoryStorage(localInitial);
  const session = createMemoryStorage(sessionInitial);
  const deletedCaches = [];
  const replaced = [];
  const historyReplaced = [];
  const cookieWrites = [];
  const parsed = new URL(href);
  const cacheApi = {
    keys: async () => cachesList,
    delete: async (name) => deletedCaches.push(name),
  };
  const doc = {
    _cookie: cookie,
    get cookie() {
      return this._cookie;
    },
    set cookie(v) {
      cookieWrites.push(String(v));
    },
    querySelector(sel) {
      if (sel === 'meta[name="aj-build-id"]' && buildId) {
        return { getAttribute: () => buildId };
      }
      return null;
    },
  };
  const win = {
    caches: cacheApi,
    localStorage: local,
    sessionStorage: session,
    location: {
      href: parsed.href,
      hostname: parsed.hostname,
      protocol: parsed.protocol,
      origin: parsed.origin,
      replace: (v) => replaced.push(v),
    },
    history: {
      replaceState(_s, _t, next) {
        historyReplaced.push(next);
      },
    },
  };
  vm.runInNewContext(appUpdateSource, {
    window: win,
    document: doc,
    localStorage: local,
    sessionStorage: session,
    navigator: {
      serviceWorker: {
        getRegistrations: async () => registrations,
      },
    },
    caches: cacheApi,
    URL,
    Date: { now: () => 1700000000000 },
    Promise,
    Set,
    setTimeout,
    clearTimeout,
  });
  return {
    api: win.alphajournalUpdate,
    local,
    session,
    deletedCaches,
    replaced,
    historyReplaced,
    cookieWrites,
  };
}

test('pruneStaleBuildStorage clears ephemeral SWR caches on version change while preserving auth & cookie consent', () => {
  const ctx = loadAppUpdate({
    buildId: '1.0.0-beta.4-6-newbuild',
    localInitial: {
      aj_web_build_v1: '1.0.0-beta.4-5-oldbuild',
      'sb-ylxwgkhtwrizdmuhlhxs-auth-token': '{"access_token":"keep"}',
      'flutter.alphajournal_consent_v1': '{"version":1,"analytics":true}',
      ax_theme_mode: 'dark',
      'flutter.aj_swr_v1:community:u1': '{"v":1,"data":[]}',
      'flutter.aj_throttle_v1:feed:u1': '2026-12-06T00:00:00Z',
      'flutter.aj_recent_ids_v1:views:u1': '{"p1":1}',
      'flutter.auth_session_profile': '{"id":"u1"}',
    },
  });

  assert.equal(ctx.api.pruneStaleBuildStorage(), true);
  const remaining = ctx.local.dump();
  assert.equal(remaining.aj_web_build_v1, '1.0.0-beta.4-6-newbuild');
  assert.equal(
    remaining['sb-ylxwgkhtwrizdmuhlhxs-auth-token'],
    '{"access_token":"keep"}',
  );
  assert.equal(
    remaining['flutter.alphajournal_consent_v1'],
    '{"version":1,"analytics":true}',
  );
  assert.equal(remaining.ax_theme_mode, 'dark');
  assert.equal(remaining['flutter.aj_swr_v1:community:u1'], undefined);
  assert.equal(remaining['flutter.aj_throttle_v1:feed:u1'], undefined);
  assert.equal(remaining['flutter.aj_recent_ids_v1:views:u1'], undefined);
  assert.equal(remaining['flutter.auth_session_profile'], undefined);

  // Subsequent boot on the same build is a no-op.
  assert.equal(ctx.api.pruneStaleBuildStorage(), false);
});

test('reloadOnceForChunk triggers once per buildId and skips active OAuth callbacks', async () => {
  const ctx = loadAppUpdate({ buildId: 'v5' });
  assert.equal(await ctx.api.reloadOnceForChunk(), true);
  assert.equal(ctx.replaced.length, 1);
  assert.equal(ctx.session.getItem('aj_chunk_reload_v1:v5'), '1');

  // Fresh runtime with existing session flag must NOT reload again.
  const second = loadAppUpdate({
    buildId: 'v5',
    sessionInitial: { 'aj_chunk_reload_v1:v5': '1' },
  });
  assert.equal(await second.api.reloadOnceForChunk(), false);
  assert.equal(second.replaced.length, 0);

  // OAuth callback URL must never be auto-reloaded.
  const oauth = loadAppUpdate({
    href: 'https://app.alphajournal.in/auth/callback?code=pkce_123',
    buildId: 'v5',
  });
  assert.equal(await oauth.api.reloadOnceForChunk(), false);
  assert.equal(oauth.replaced.length, 0);
});

test('resetCachedDataAndReload supports both session-preserving reset and full reset while preserving push-sw.js', async () => {
  const unregistered = [];
  const regs = [
    {
      active: { scriptURL: 'https://app.alphajournal.in/flutter_service_worker.js' },
      unregister: async () => unregistered.push('flutter'),
    },
    {
      active: { scriptURL: 'https://app.alphajournal.in/push-sw.js' },
      unregister: async () => unregistered.push('push'),
    },
  ];
  const soft = loadAppUpdate({
    localInitial: {
      'sb-ref-auth-token': 'keep-session',
      'flutter.alphajournal_consent_v1': 'keep-consent',
      'flutter.aj_swr_v1:journal:u1': 'drop-cache',
    },
    sessionInitial: { 'aj_startup_reload_v2:1.0.0-beta.4-5-abc12345': '1' },
    registrations: regs,
  });
  await soft.api.resetCachedDataAndReload({ includeSession: false });
  assert.deepEqual(unregistered, ['flutter']);
  assert.deepEqual(soft.deletedCaches, ['flutter-app-manifest']);
  assert.equal(soft.local.getItem('sb-ref-auth-token'), 'keep-session');
  assert.equal(
    soft.local.getItem('flutter.alphajournal_consent_v1'),
    'keep-consent',
  );
  assert.equal(soft.local.getItem('flutter.aj_swr_v1:journal:u1'), null);
  assert.equal(soft.replaced.length, 1);

  const full = loadAppUpdate({
    localInitial: { 'sb-ref-auth-token': 'drop-session' },
    cookie: 'ax_sb_auth.n=1; alphajournal_consent_v1=abc',
    registrations: [],
  });
  await full.api.resetCachedDataAndReload({ includeSession: true });
  assert.deepEqual(full.local.dump(), {});
  assert.ok(
    full.cookieWrites.some((c) => c.startsWith('ax_sb_auth.n=; Domain=.alphajournal.in;')),
  );
  assert.ok(
    full.cookieWrites.some((c) => c.startsWith('alphajournal_consent_v1=; Path=/; Max-Age=0;')),
  );
});

test('clearRefreshQueryParam strips app_version_refresh without losing other params or hash', () => {
  const ctx = loadAppUpdate({
    href: 'https://app.alphajournal.in/workspace?tab=risk&app_version_refresh=12345#top',
  });
  ctx.api.clearRefreshQueryParam();
  assert.deepEqual(ctx.historyReplaced, ['/workspace?tab=risk#top']);
});

test('flutter_bootstrap.js times out stalled SW cleanup, handles blocked sessionStorage, and reports engine errors', async () => {
  let loadCalls = 0;
  const reported = [];
  const win = {
    location: {
      href: 'https://app.alphajournal.in/workspace',
      hostname: 'app.alphajournal.in',
      replace() {},
    },
    alphajournalStartupError: (code) => reported.push(code),
    alphajournalUpdate: {
      pruneStaleBuildStorage: () => false,
      isOAuthCallbackUrl: () => false,
    },
  };
  const blockedSession = createMemoryStorage({}, { throwOnRead: true });
  vm.runInNewContext(bootstrapSource, {
    window: win,
    sessionStorage: blockedSession,
    navigator: {
      serviceWorker: {
        controller: {
          scriptURL: 'https://app.alphajournal.in/flutter_service_worker.js',
        },
        // Never resolves — simulates hung SW storage.
        getRegistrations: () => new Promise(() => {}),
      },
    },
    _flutter: {
      loader: {
        load: ({ onEntrypointLoaded }) => {
          loadCalls++;
          return onEntrypointLoaded({
            initializeEngine: async () => {
              throw new Error('WASM mismatch');
            },
          });
        },
      },
    },
    URL,
    Date,
    Promise,
    console,
    // Fast-forward the 3000ms cleanup guard to 5ms for deterministic testing.
    setTimeout: (fn) => global.setTimeout(fn, 5),
    clearTimeout: (id) => global.clearTimeout(id),
  });

  await new Promise((r) => global.setTimeout(r, 40));
  assert.equal(loadCalls, 1);
  assert.deepEqual(reported, ['ERR_ENGINE']);
});

test('index.html splash script performs one-shot cache-busted reload on WASM rejection, renders recovery buttons on repeat, and skips OAuth auto-reload', () => {
  const matches = [...indexHtml.matchAll(/<script>([\s\S]*?)<\/script>/g)];
  const splashScript = matches.find((m) =>
    m[1].includes('window.alphajournalReady = hideSplash'),
  )?.[1];
  assert.ok(splashScript, 'Expected inline splash recovery script in web/index.html');

  function makeNode(tag) {
    const node = {
      tagName: tag.toUpperCase(),
      id: '',
      className: '',
      textContent: '',
      href: '',
      type: '',
      style: {},
      attrs: {},
      children: [],
      listeners: {},
      setAttribute(k, v) {
        this.attrs[k] = String(v);
      },
      append(...items) {
        this.children.push(...items);
      },
      appendChild(item) {
        this.children.push(item);
        return item;
      },
      replaceChildren(...items) {
        this.children = [...items];
      },
      addEventListener(name, fn) {
        this.listeners[name] = fn;
      },
      remove() {
        node.removed = true;
      },
    };
    return node;
  }

  function runSplash({ href = 'https://app.alphajournal.in/workspace', sessionInitial = {} } = {}) {
    const splashEl = makeNode('div');
    splashEl.id = 'splash-loader';
    const wordEl = makeNode('h1');
    const soonEl = makeNode('p');
    const session = createMemoryStorage(sessionInitial);
    const windowListeners = {};
    const reloadCalls = [];
    const resetCalls = [];
    const parsed = new URL(href);
    const win = {
      name: '',
      location: {
        href: parsed.href,
        hostname: parsed.hostname,
        origin: parsed.origin,
        replace: (v) => reloadCalls.push(v),
        reload: () => reloadCalls.push('plain'),
      },
      matchMedia: () => ({ matches: true }),
      addEventListener(name, fn) {
        windowListeners[name] = fn;
      },
      alphajournalUpdate: {
        getBuildId: () => 'b4-5',
        isOAuthCallbackUrl: (u) => /[?&#](code|id_token)=/.test(u),
        reload: () => {
          reloadCalls.push('cache-busted');
          return Promise.resolve(true);
        },
        resetCachedDataAndReload: (opts) => {
          resetCalls.push(opts);
          return Promise.resolve(true);
        },
        clearRefreshQueryParam() {},
      },
    };
    const doc = {
      getElementById(id) {
        if (id === 'splash-loader') return splashEl;
        if (id === 'word') return wordEl;
        if (id === 'soon') return soonEl;
        return null;
      },
      createElement: makeNode,
      createDocumentFragment: () => makeNode('fragment'),
    };
    vm.runInNewContext(splashScript, {
      window: win,
      document: doc,
      sessionStorage: session,
      URL,
      Date,
      setTimeout: () => 1,
      clearTimeout() {},
      requestAnimationFrame: (fn) => fn(),
    });
    return { win, splashEl, session, windowListeners, reloadCalls, resetCalls };
  }

  // 1. Generic cross-origin "Script error." must NOT trigger reload.
  const cross = runSplash();
  cross.windowListeners.error({
    target: cross.win,
    filename: '',
    message: 'Script error.',
    error: null,
  });
  assert.equal(cross.reloadCalls.length, 0);

  // 2. First WASM unhandledrejection triggers one-shot cache-busted reload.
  const first = runSplash();
  first.windowListeners.unhandledrejection({
    reason: new Error('WebAssembly.compileStreaming failed for canvaskit.wasm'),
  });
  assert.deepEqual(first.reloadCalls, ['cache-busted']);
  assert.equal(first.session.getItem('aj_startup_reload_v2:b4-5'), '1');

  // 3. Repeat failure renders recovery card with Reload + soft Reset + full Reset + code.
  const second = runSplash({
    sessionInitial: { 'aj_startup_reload_v2:b4-5': '1' },
  });
  second.windowListeners.unhandledrejection({
    reason: new Error('Failed to load canvaskit.wasm'),
  });
  assert.equal(second.reloadCalls.length, 0);
  const flatText = JSON.stringify(second.splashEl.children);
  assert.match(flatText, /Update could not finish loading/);
  assert.match(flatText, /Reload app/);
  assert.match(flatText, /Reset cached data/);
  assert.match(flatText, /Full reset & sign in again/);
  assert.match(flatText, /Code: ERR_WASM/);

  // 4. Active OAuth callback skips auto-reload and renders recovery directly.
  const oauth = runSplash({
    href: 'https://app.alphajournal.in/auth/callback?code=single_use_pkce',
  });
  oauth.win.alphajournalStartupError('ERR_DART_BOOT');
  assert.equal(oauth.reloadCalls.length, 0);
  assert.match(JSON.stringify(oauth.splashEl.children), /Code: ERR_DART_BOOT/);

  // 5. After alphajournalReady(), late startup errors are ignored.
  const ready = runSplash();
  ready.win.alphajournalReady();
  ready.win.alphajournalStartupError('ERR_DART_RENDER');
  assert.equal(ready.reloadCalls.length, 0);
  assert.equal(ready.win.__ajStartupReady, true);
});

test('flutter_bootstrap.js recovers from startup and repeated runtime webglcontextlost without reload loops or OAuth interruption', async () => {
  function bootWithDoc({
    href = 'https://app.alphajournal.in/workspace',
    sessionInitial = {},
    startupReady = false,
  } = {}) {
    const docListeners = {};
    const reloads = [];
    const startupErrors = [];
    let overlayShown = 0;
    const session = createMemoryStorage(sessionInitial);
    const parsed = new URL(href);
    const win = {
      __ajStartupReady: startupReady,
      location: {
        href: parsed.href,
        hostname: parsed.hostname,
        replace: (u) => reloads.push(u),
        reload: () => reloads.push('plain'),
      },
      alphajournalStartupError: (code) => startupErrors.push(code),
      alphajournalWebGlRecovery: () => {
        overlayShown++;
      },
      alphajournalUpdate: {
        pruneStaleBuildStorage: () => false,
        isOAuthCallbackUrl: (u) => /[?&#](code|id_token)=/.test(u),
        reload: () => {
          reloads.push('cache-busted');
          return Promise.resolve(true);
        },
      },
    };
    const doc = {
      addEventListener(name, fn) {
        docListeners[name] = fn;
      },
    };
    const timers = [];
    vm.runInNewContext(bootstrapSource, {
      window: win,
      document: doc,
      sessionStorage: session,
      navigator: {},
      _flutter: {
        loader: {
          load: ({ onEntrypointLoaded }) =>
            onEntrypointLoaded({
              initializeEngine: async () => ({
                runApp: async () => {},
              }),
            }),
        },
      },
      URL,
      Date,
      Promise,
      console,
      setTimeout: (fn, ms) => {
        const entry = { fn, ms, cleared: false };
        timers.push(entry);
        return entry;
      },
      clearTimeout: (entry) => {
        if (entry) entry.cleared = true;
      },
    });
    return { win, docListeners, reloads, startupErrors, session, timers, get overlayShown() { return overlayShown; } };
  }

  // 1. Startup context loss cancelled by webglcontextrestored does not error.
  const restored = bootWithDoc({ startupReady: false });
  restored.docListeners.webglcontextlost({});
  restored.docListeners.webglcontextrestored({});
  for (const t of restored.timers) {
    if (!t.cleared && t.ms === 1500) t.fn();
  }
  assert.deepEqual(restored.startupErrors, []);

  // 2. Unrestored startup context loss reports ERR_WEBGL after grace period.
  const startupLost = bootWithDoc({ startupReady: false });
  startupLost.docListeners.webglcontextlost({});
  for (const t of startupLost.timers) {
    if (!t.cleared && t.ms === 1500) t.fn();
  }
  assert.deepEqual(startupLost.startupErrors, ['ERR_WEBGL']);

  // 3. Single transient post-startup loss lets Flutter CanvasProvider recover cleanly.
  const runtime = bootWithDoc({ startupReady: true });
  runtime.docListeners.webglcontextlost({});
  assert.equal(runtime.reloads.length, 0);
  assert.equal(runtime.overlayShown, 0);

  // 4. Second loss inside window triggers one-shot guarded reload.
  runtime.docListeners.webglcontextlost({});
  assert.deepEqual(runtime.reloads, ['cache-busted']);
  assert.equal(runtime.session.getItem('aj_webgl_recovery_v1'), '1');

  // 5. Repeat loss after session reload flag shows overlay instead of looping.
  const repeat = bootWithDoc({
    startupReady: true,
    sessionInitial: { aj_webgl_recovery_v1: '1' },
  });
  repeat.docListeners.webglcontextlost({});
  repeat.docListeners.webglcontextlost({});
  assert.equal(repeat.reloads.length, 0);
  assert.equal(repeat.overlayShown, 1);

  // 6. Active OAuth callback never auto-reloads on context loss.
  const oauth = bootWithDoc({
    href: 'https://app.alphajournal.in/auth/callback?code=pkce_once',
    startupReady: true,
  });
  oauth.docListeners.webglcontextlost({});
  oauth.docListeners.webglcontextlost({});
  assert.equal(oauth.reloads.length, 0);
  assert.equal(oauth.overlayShown, 1);

  // 7. index.html exposes showWebGlRecovery UI with ERR_WEBGL.
  assert.match(indexHtml, /window\.alphajournalWebGlRecovery\s*=\s*showWebGlRecovery/);
  assert.match(indexHtml, /Code: ERR_WEBGL/);
});
