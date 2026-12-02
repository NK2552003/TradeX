import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('__ajConsumeOAuthCallbackHref')
external JSString? _jsConsumeOAuthCallbackHref();

/// Web browser adapter for direct first-party Google OIDC sign-in.
///
/// Uses same-origin `sessionStorage` with a short-lived same-origin
/// `localStorage` fallback (both cleared immediately on consume) for single-use
/// CSRF state & cryptographic nonce storage, captures the untouched initial
/// OAuth callback href before Flutter routing runs, and scrubs `#id_token=...`
/// fragments via `history.replaceState` immediately before any network call so
/// tokens never linger in history.
abstract class GoogleDirectOAuthBrowserAdapter {
  void writeSessionValue(String key, String value);
  String? readSessionValue(String key);
  void removeSessionValue(String key);
  void navigateTo(String url);
  void scrubUrlFragment(String replacementPath);
  String? takeInitialCallbackHref();
}

class _WebGoogleDirectOAuthBrowserAdapter
    implements GoogleDirectOAuthBrowserAdapter {
  const _WebGoogleDirectOAuthBrowserAdapter();

  @override
  void writeSessionValue(String key, String value) {
    try {
      web.window.sessionStorage.setItem(key, value);
    } catch (_) {}
    // Mirror in same-origin localStorage so COOP browsing-context switches or
    // PWA standalone <-> browser handoffs on the same origin do not lose the
    // single-use 10-minute handshake state.
    try {
      web.window.localStorage.setItem(key, value);
    } catch (_) {}
  }

  @override
  String? readSessionValue(String key) {
    try {
      final sessionVal = web.window.sessionStorage.getItem(key);
      if (sessionVal != null && sessionVal.isNotEmpty) {
        return sessionVal;
      }
    } catch (_) {}
    try {
      final localVal = web.window.localStorage.getItem(key);
      if (localVal != null && localVal.isNotEmpty) {
        return localVal;
      }
    } catch (_) {}
    return null;
  }

  @override
  void removeSessionValue(String key) {
    try {
      web.window.sessionStorage.removeItem(key);
    } catch (_) {}
    try {
      web.window.localStorage.removeItem(key);
    } catch (_) {}
  }

  @override
  void navigateTo(String url) {
    web.window.location.assign(url);
  }

  @override
  void scrubUrlFragment(String replacementPath) {
    try {
      web.window.history.replaceState(null, '', replacementPath);
    } catch (_) {}
  }

  @override
  String? takeInitialCallbackHref() {
    try {
      final raw = _jsConsumeOAuthCallbackHref()?.toDart.trim();
      return (raw != null && raw.isNotEmpty) ? raw : null;
    } catch (_) {
      return null;
    }
  }
}

GoogleDirectOAuthBrowserAdapter createGoogleDirectOAuthBrowserAdapter() =>
    const _WebGoogleDirectOAuthBrowserAdapter();
