{{flutter_js}}
{{flutter_build_config}}

(() => {
  'use strict';

  const legacyWorkerPath = '/flutter_service_worker.js';
  const cleanupReloadKey = 'aj_flutter_worker_cleanup_v1';
  const webglReloadKey = 'aj_webgl_recovery_v1';
  const cleanupTimeoutMs = 3000;
  const startupWebGlGraceMs = 1500;
  const webglLossWindowMs = 15000;
  const webglHealthyClearMs = 60000;
  const webglLossThreshold = 2;

  const workerScriptUrl = registration =>
    registration.active?.scriptURL ||
    registration.waiting?.scriptURL ||
    registration.installing?.scriptURL ||
    '';

  const isLegacyFlutterWorker = scriptUrl => {
    if (!scriptUrl) return false;
    try {
      return new URL(scriptUrl, window.location.href).pathname.endsWith(
        legacyWorkerPath,
      );
    } catch (_) {
      return false;
    }
  };

  const readSessionFlag = key => {
    try {
      return typeof sessionStorage !== 'undefined' && sessionStorage.getItem(key) === '1';
    } catch (_) {
      return false;
    }
  };

  const writeSessionFlag = key => {
    try {
      if (typeof sessionStorage !== 'undefined') {
        sessionStorage.setItem(key, '1');
        return true;
      }
    } catch (_) {}
    return false;
  };

  const removeLegacyFlutterCache = async () => {
    if (!('caches' in window)) return;
    const cacheNames = await caches.keys();
    await Promise.all(
      cacheNames
        .filter(name => name.startsWith('flutter-'))
        .map(name => caches.delete(name)),
    );
  };

  const withTimeout = (promise, ms) => {
    if (typeof setTimeout !== 'function') return promise;
    let timer;
    const guard = new Promise(resolve => {
      timer = setTimeout(() => resolve(false), ms);
    });
    return Promise.race([promise, guard]).finally(() => {
      if (typeof clearTimeout === 'function' && timer !== undefined) {
        clearTimeout(timer);
      }
    });
  };

  const isOAuthCallback = () => {
    try {
      if (window.alphajournalUpdate?.isOAuthCallbackUrl) {
        return window.alphajournalUpdate.isOAuthCallbackUrl(window.location.href);
      }
    } catch (_) {}
    return false;
  };

  const cleanupLegacyFlutterWorker = async () => {
    try {
      window.alphajournalUpdate?.pruneStaleBuildStorage?.();
    } catch (_) {}

    if (!('serviceWorker' in navigator)) {
      await removeLegacyFlutterCache().catch(() => {});
      return false;
    }

    const wasControlled = isLegacyFlutterWorker(
      navigator.serviceWorker.controller?.scriptURL,
    );
    const registrations = await navigator.serviceWorker.getRegistrations();
    const legacyRegistrations = registrations.filter(registration =>
      isLegacyFlutterWorker(workerScriptUrl(registration)),
    );

    await Promise.all(
      legacyRegistrations.map(registration => registration.unregister()),
    );
    await removeLegacyFlutterCache();

    if (
      wasControlled &&
      !isOAuthCallback() &&
      !readSessionFlag(cleanupReloadKey) &&
      writeSessionFlag(cleanupReloadKey)
    ) {
      if (typeof window.alphajournalUpdate?.reload === 'function') {
        void window.alphajournalUpdate.reload();
      } else {
        const nextUrl = new URL(window.location.href);
        nextUrl.searchParams.set('app_version_refresh', Date.now().toString());
        window.location.replace(nextUrl.toString());
      }
      return true;
    }
    return false;
  };

  const clearSessionFlag = key => {
    try {
      if (typeof sessionStorage !== 'undefined') {
        sessionStorage.removeItem(key);
      }
    } catch (_) {}
  };

  const triggerReload = () => {
    if (typeof window.alphajournalUpdate?.reload === 'function') {
      void window.alphajournalUpdate.reload();
      return;
    }
    try {
      const nextUrl = new URL(window.location.href);
      nextUrl.searchParams.set('app_version_refresh', Date.now().toString());
      window.location.replace(nextUrl.toString());
    } catch (_) {
      window.location.reload?.();
    }
  };

  const reportStartupError = code => {
    try {
      if (typeof window.alphajournalStartupError === 'function') {
        window.alphajournalStartupError(code);
      }
    } catch (_) {}
  };

  // Recover cleanly when the browser drops the WebGL2 context permanently
  // (which otherwise causes CanvasKit/Skia to spam `#version 300 es`
  // `Shader compilation error: (unknown error)` against a dead context).
  // Never call stopPropagation/preventDefault so Flutter's own CanvasProvider
  // can recreate a single transiently lost canvas uninterrupted.
  const installWebGlContextLossGuard = () => {
    if (
      typeof document === 'undefined' ||
      typeof document.addEventListener !== 'function'
    ) {
      return { markAppRunning: () => {} };
    }
    let lossTimestamps = [];
    let startupLossTimer;
    let healthyClearTimer;
    let recoveryTriggered = false;

    const clearTimer = id => {
      if (typeof clearTimeout === 'function' && id !== undefined) {
        clearTimeout(id);
      }
    };

    document.addEventListener(
      'webglcontextrestored',
      () => {
        clearTimer(startupLossTimer);
        startupLossTimer = undefined;
      },
      true,
    );

    document.addEventListener(
      'webglcontextlost',
      () => {
        clearTimer(healthyClearTimer);
        healthyClearTimer = undefined;

        if (window.__ajStartupReady !== true) {
          if (startupLossTimer === undefined && typeof setTimeout === 'function') {
            startupLossTimer = setTimeout(() => {
              startupLossTimer = undefined;
              if (window.__ajStartupReady !== true) {
                reportStartupError('ERR_WEBGL');
              }
            }, startupWebGlGraceMs);
          }
          return;
        }

        if (recoveryTriggered) return;
        const now = Date.now();
        lossTimestamps = lossTimestamps.filter(
          ts => now - ts <= webglLossWindowMs,
        );
        lossTimestamps.push(now);
        if (lossTimestamps.length < webglLossThreshold) {
          return;
        }

        lossTimestamps = [];
        recoveryTriggered = true;
        if (
          !isOAuthCallback() &&
          !readSessionFlag(webglReloadKey) &&
          writeSessionFlag(webglReloadKey)
        ) {
          triggerReload();
          return;
        }
        try {
          if (typeof window.alphajournalWebGlRecovery === 'function') {
            window.alphajournalWebGlRecovery();
          }
        } catch (_) {}
      },
      true,
    );

    return {
      markAppRunning: () => {
        if (
          readSessionFlag(webglReloadKey) &&
          typeof setTimeout === 'function' &&
          healthyClearTimer === undefined
        ) {
          healthyClearTimer = setTimeout(() => {
            healthyClearTimer = undefined;
            if (!recoveryTriggered) {
              clearSessionFlag(webglReloadKey);
            }
          }, webglHealthyClearMs);
        }
      },
    };
  };

  const webglGuard = installWebGlContextLossGuard();

  const bootFlutter = () => {
    try {
      const pending = _flutter.loader.load({
        onEntrypointLoaded: async engineInitializer => {
          let appRunner;
          try {
            appRunner = await engineInitializer.initializeEngine();
          } catch (_) {
            reportStartupError('ERR_ENGINE');
            return;
          }
          try {
            await appRunner.runApp();
            webglGuard.markAppRunning();
          } catch (_) {
            reportStartupError('ERR_RUNAPP');
          }
        },
      });
      if (pending && typeof pending.catch === 'function') {
        pending.catch(() => reportStartupError('ERR_LOADER'));
      }
    } catch (_) {
      reportStartupError('ERR_LOADER');
    }
  };

  if (window.__ajNativeAuthHandoff === true) {
    return;
  }

  withTimeout(cleanupLegacyFlutterWorker(), cleanupTimeoutMs)
    .then(reloaded => {
      if (!reloaded) bootFlutter();
    })
    .catch(error => {
      if (
        window.location.hostname === 'localhost' ||
        window.location.hostname === '127.0.0.1'
      ) {
        console.warn('Legacy Flutter worker cleanup failed:', error);
      }
      bootFlutter();
    });
})();
