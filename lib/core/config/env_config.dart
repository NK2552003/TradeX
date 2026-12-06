import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

class EnvConfig {
  EnvConfig._();

  static bool _isLoaded = false;
  static bool get isLoaded => _isLoaded;

  static const _compileTimeEnv = <String, String>{
    'SUPABASE_URL': String.fromEnvironment('SUPABASE_URL'),
    'SUPABASE_ANON_KEY': String.fromEnvironment('SUPABASE_ANON_KEY'),
    'OPENROUTER_API_KEY': String.fromEnvironment('OPENROUTER_API_KEY'),
    'GEMINI_API_KEY': String.fromEnvironment('GEMINI_API_KEY'),
    'OPEN_AI_KEY': String.fromEnvironment('OPEN_AI_KEY'),
    'OPENAI_API_KEY': String.fromEnvironment('OPENAI_API_KEY'),
    'TRACKING_ID': String.fromEnvironment('TRACKING_ID'),
    'CLAUDE_API_KEY': String.fromEnvironment('CLAUDE_API_KEY'),
    'ANTHROPIC_API_KEY': String.fromEnvironment('ANTHROPIC_API_KEY'),
    'REVENUECAT_TEST_API_KEY': String.fromEnvironment(
      'REVENUECAT_TEST_API_KEY',
    ),
    'REVENUECAT_ANDROID_API_KEY': String.fromEnvironment(
      'REVENUECAT_ANDROID_API_KEY',
    ),
    'REVENUECAT_IOS_API_KEY': String.fromEnvironment('REVENUECAT_IOS_API_KEY'),
    'RAZORPAY_KEY_ID': String.fromEnvironment('RAZORPAY_KEY_ID'),
    'RAZORPAY_TEST_KEY_ID': String.fromEnvironment('RAZORPAY_TEST_KEY_ID'),
    'COPILOT_API_URL': String.fromEnvironment('COPILOT_API_URL'),
    'ENVIRONMENT': String.fromEnvironment('ENVIRONMENT'),
    'NEXT_PUBLIC_SUPABASE_URL': String.fromEnvironment(
      'NEXT_PUBLIC_SUPABASE_URL',
    ),
    'NEXT_PUBLIC_SUPABASE_ANON_KEY': String.fromEnvironment(
      'NEXT_PUBLIC_SUPABASE_ANON_KEY',
    ),
    'NEXT_PUBLIC_COPILOT_API_URL': String.fromEnvironment(
      'NEXT_PUBLIC_COPILOT_API_URL',
    ),
    'APP_UPDATE_MANIFEST_URL': String.fromEnvironment(
      'APP_UPDATE_MANIFEST_URL',
    ),
    'APP_UPDATE_FALLBACK_MANIFEST_URL': String.fromEnvironment(
      'APP_UPDATE_FALLBACK_MANIFEST_URL',
    ),
    'APP_UPDATE_CHECKS_ENABLED': String.fromEnvironment(
      'APP_UPDATE_CHECKS_ENABLED',
    ),
    'APP_SEMVER_VERSION': String.fromEnvironment('APP_SEMVER_VERSION'),
    'APP_BUILD_NUMBER': String.fromEnvironment('APP_BUILD_NUMBER'),
    'GOOGLE_WEB_CLIENT_ID': String.fromEnvironment('GOOGLE_WEB_CLIENT_ID'),
    'GOOGLE_DIRECT_OAUTH_ENABLED': String.fromEnvironment(
      'GOOGLE_DIRECT_OAUTH_ENABLED',
    ),
    'WEB_PUSH_PUBLIC_KEY': String.fromEnvironment('WEB_PUSH_PUBLIC_KEY'),
    'FIREBASE_API_KEY': String.fromEnvironment('FIREBASE_API_KEY'),
    'FIREBASE_APP_ID': String.fromEnvironment('FIREBASE_APP_ID'),
    'FIREBASE_IOS_APP_ID': String.fromEnvironment('FIREBASE_IOS_APP_ID'),
    'FIREBASE_MESSAGING_SENDER_ID': String.fromEnvironment(
      'FIREBASE_MESSAGING_SENDER_ID',
    ),
    'FIREBASE_PROJECT_ID': String.fromEnvironment('FIREBASE_PROJECT_ID'),
    'FIREBASE_IOS_BUNDLE_ID': String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID'),
  };

  /// Only allowlisted public settings are bundled. Provider secrets belong in
  /// Supabase Edge Function secrets, never in an application asset.
  static Future<void> init() async {
    try {
      await dotenv.load(fileName: 'assets/config/client.env');
      _isLoaded = true;
      if (kDebugMode) {
        debugPrint('[EnvConfig] Public application configuration loaded.');
      }
    } catch (e) {
      _isLoaded = false;
      if (kDebugMode) {
        debugPrint(
          '[EnvConfig] Could not load public configuration: $e. Using compile-time settings.',
        );
      }
    }
  }

  /// Helper getter to retrieve key with priority:
  /// 1. Direct match in dotenv (.env)
  /// 2. NEXT_PUBLIC_ / VITE_ / REACT_APP_ prefixed key in dotenv
  /// 3. --dart-define (String.fromEnvironment)
  /// 4. Fallback default value
  static String _get(String key, {String defaultValue = ''}) {
    if (_isLoaded) {
      // 1. Exact key match
      if (dotenv.env.containsKey(key)) {
        final val = dotenv.env[key]?.trim() ?? '';
        if (val.isNotEmpty) return val;
      }
      // 2. NEXT_PUBLIC_ prefix match
      final nextPublicKey = 'NEXT_PUBLIC_$key';
      if (dotenv.env.containsKey(nextPublicKey)) {
        final val = dotenv.env[nextPublicKey]?.trim() ?? '';
        if (val.isNotEmpty) return val;
      }
      // 3. VITE_ prefix match
      final viteKey = 'VITE_$key';
      if (dotenv.env.containsKey(viteKey)) {
        final val = dotenv.env[viteKey]?.trim() ?? '';
        if (val.isNotEmpty) return val;
      }
      // 4. REACT_APP_ prefix match
      final reactKey = 'REACT_APP_$key';
      if (dotenv.env.containsKey(reactKey)) {
        final val = dotenv.env[reactKey]?.trim() ?? '';
        if (val.isNotEmpty) return val;
      }
    }

    // 5. Dart environment compile-time variables. Keep all accesses inside a
    // const map; String.fromEnvironment cannot be invoked at runtime.
    final envVal = _compileTimeEnv[key] ?? '';
    if (envVal.isNotEmpty) return envVal;

    final nextPublicEnv = _compileTimeEnv['NEXT_PUBLIC_$key'] ?? '';
    if (nextPublicEnv.isNotEmpty) return nextPublicEnv;

    return defaultValue;
  }

  // --- Supabase Config ---
  static String get supabaseUrl =>
      _get('SUPABASE_URL', defaultValue: 'https://placeholder.supabase.co');

  static String get supabaseAnonKey => _get(
    'SUPABASE_ANON_KEY',
    defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.placeholder',
  );

  // --- AI API Keys ---
  static String get openrouterApiKey => _get('OPENROUTER_API_KEY');
  static String get geminiApiKey => _get('GEMINI_API_KEY');
  static String get openaiApiKey {
    final key = _get('OPEN_AI_KEY');
    if (key.isNotEmpty) return key;
    return _get('OPENAI_API_KEY');
  }

  static String get trackingId => _get('TRACKING_ID');
  static String get claudeApiKey {
    final claude = _get('CLAUDE_API_KEY');
    if (claude.isNotEmpty) return claude;
    return _get('ANTHROPIC_API_KEY');
  }

  static bool get hasAiKey =>
      openrouterApiKey.isNotEmpty ||
      geminiApiKey.isNotEmpty ||
      openaiApiKey.isNotEmpty ||
      claudeApiKey.isNotEmpty;

  // Publishable client identifiers only. Never put a Razorpay secret or a
  // RevenueCat secret API key in an application asset or dart-define.
  static String get revenueCatTestApiKey =>
      kReleaseMode ? '' : _get('REVENUECAT_TEST_API_KEY');
  static String get revenueCatAndroidApiKey =>
      _get('REVENUECAT_ANDROID_API_KEY');
  static String get revenueCatIosApiKey => _get('REVENUECAT_IOS_API_KEY');
  static String get razorpayTestKeyId =>
      kReleaseMode ? '' : _get('RAZORPAY_TEST_KEY_ID');
  static String get razorpayKeyId {
    final liveOrConfigured = _get('RAZORPAY_KEY_ID');
    if (liveOrConfigured.isNotEmpty) {
      if (kReleaseMode && liveOrConfigured.startsWith('rzp_test_')) {
        return '';
      }
      return liveOrConfigured;
    }
    return razorpayTestKeyId;
  }

  static String get copilotApiUrl => _get('COPILOT_API_URL');

  /// Public Google OAuth 2.0 Web Client ID used for first-party web OIDC
  /// sign-in (`signInWithIdToken`) so Google's consent screen displays
  /// AlphaJournal / alphajournal.in instead of the raw Supabase project host.
  /// Never store a Google client secret in client configuration.
  static String get googleWebClientId => _get('GOOGLE_WEB_CLIENT_ID');

  /// Enables first-party Google OIDC on supported web origins when
  /// [googleWebClientId] is configured (unless explicitly disabled).
  static bool get googleDirectOAuthEnabled {
    final flag = _get('GOOGLE_DIRECT_OAUTH_ENABLED').toLowerCase();
    if (flag == 'false' || flag == '0') return false;
    return googleWebClientId.isNotEmpty;
  }

  /// Public VAPID key for Web Push subscriptions (never put the private VAPID
  /// key, Firebase service account JSON, or dispatch secret in client config).
  static String get webPushPublicKey => _get('WEB_PUSH_PUBLIC_KEY');

  /// Public Firebase client identifiers for native FCM registration.
  static String get firebaseApiKey => _get('FIREBASE_API_KEY');
  static String get firebaseAppId => _get('FIREBASE_APP_ID');
  static String get firebaseIosAppId => _get('FIREBASE_IOS_APP_ID');
  static String get firebaseMessagingSenderId =>
      _get('FIREBASE_MESSAGING_SENDER_ID');
  static String get firebaseProjectId => _get('FIREBASE_PROJECT_ID');
  static String get firebaseIosBundleId => _get('FIREBASE_IOS_BUNDLE_ID');

  static String get appUpdateManifestUrl => _get(
    'APP_UPDATE_MANIFEST_URL',
    defaultValue: 'https://alphajournal.in/app-update.json',
  );

  static String get appUpdateFallbackManifestUrl => _get(
    'APP_UPDATE_FALLBACK_MANIFEST_URL',
    defaultValue:
        'https://raw.githubusercontent.com/NK2552003/TradeX/main/web/app-update.json',
  );

  /// Optional full SemVer embedded at build time (e.g. `1.0.0-beta`) so
  /// Apple platforms whose `CFBundleShortVersionString` strips prerelease
  /// suffixes still report the exact release channel and compare properly.
  static String get appSemverVersion => _compileTimeEnv['APP_SEMVER_VERSION'] ?? '';
  static String get appBuildNumber => _compileTimeEnv['APP_BUILD_NUMBER'] ?? '';

  static bool get appUpdateChecksEnabled {
    final configured = _get('APP_UPDATE_CHECKS_ENABLED').toLowerCase();
    if (configured == 'true' || configured == '1') return true;
    if (configured == 'false' || configured == '0') return false;
    return isProduction || kReleaseMode;
  }

  /// Dynamic runtime setting lookup for optional integrations like AdSense.
  static String adSetting(String key) => _get(key);

  // --- App Environment ---
  static String get environment =>
      _get('ENVIRONMENT', defaultValue: 'development');
  static bool get isProduction => environment.toLowerCase() == 'production';
  static bool get isDevelopment => !isProduction;
}
