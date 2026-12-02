import 'package:web/web.dart' as web;

/// Web browser adapter for direct first-party Google OIDC sign-in.
///
/// Uses same-origin `sessionStorage` for single-use CSRF state & cryptographic
/// nonce storage, and scrubs `#id_token=...` fragments via `history.replaceState`
/// immediately before any network call so tokens never linger in history.
abstract class GoogleDirectOAuthBrowserAdapter {
  void writeSessionValue(String key, String value);
  String? readSessionValue(String key);
  void removeSessionValue(String key);
  void navigateTo(String url);
  void scrubUrlFragment(String replacementPath);
}

class _WebGoogleDirectOAuthBrowserAdapter
    implements GoogleDirectOAuthBrowserAdapter {
  const _WebGoogleDirectOAuthBrowserAdapter();

  @override
  void writeSessionValue(String key, String value) {
    try {
      web.window.sessionStorage.setItem(key, value);
    } catch (_) {}
  }

  @override
  String? readSessionValue(String key) {
    try {
      return web.window.sessionStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  @override
  void removeSessionValue(String key) {
    try {
      web.window.sessionStorage.removeItem(key);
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
}

GoogleDirectOAuthBrowserAdapter createGoogleDirectOAuthBrowserAdapter() =>
    const _WebGoogleDirectOAuthBrowserAdapter();
