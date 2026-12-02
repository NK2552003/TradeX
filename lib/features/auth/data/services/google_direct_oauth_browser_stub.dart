/// Non-web stub for direct Google OIDC browser storage and navigation.
abstract class GoogleDirectOAuthBrowserAdapter {
  void writeSessionValue(String key, String value);
  String? readSessionValue(String key);
  void removeSessionValue(String key);
  void navigateTo(String url);
  void scrubUrlFragment(String replacementPath);
}

class _StubGoogleDirectOAuthBrowserAdapter
    implements GoogleDirectOAuthBrowserAdapter {
  const _StubGoogleDirectOAuthBrowserAdapter();

  @override
  void writeSessionValue(String key, String value) {}

  @override
  String? readSessionValue(String key) => null;

  @override
  void removeSessionValue(String key) {}

  @override
  void navigateTo(String url) {}

  @override
  void scrubUrlFragment(String replacementPath) {}
}

GoogleDirectOAuthBrowserAdapter createGoogleDirectOAuthBrowserAdapter() =>
    const _StubGoogleDirectOAuthBrowserAdapter();
