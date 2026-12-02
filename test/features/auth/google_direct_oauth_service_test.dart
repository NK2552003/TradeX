import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/app_constants.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_browser.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_service.dart';

class _FakeBrowserAdapter implements GoogleDirectOAuthBrowserAdapter {
  final Map<String, String> storage = <String, String>{};
  String? lastNavigatedUrl;
  String? initialCallbackHref;
  final List<String> scrubbedPaths = <String>[];

  @override
  void writeSessionValue(String key, String value) {
    storage[key] = value;
  }

  @override
  String? readSessionValue(String key) => storage[key];

  @override
  void removeSessionValue(String key) {
    storage.remove(key);
  }

  @override
  void navigateTo(String url) {
    lastNavigatedUrl = url;
  }

  @override
  void scrubUrlFragment(String replacementPath) {
    scrubbedPaths.add(replacementPath);
  }

  @override
  String? takeInitialCallbackHref() {
    final href = initialCallbackHref;
    initialCallbackHref = null;
    return href;
  }
}

void main() {
  group('GoogleDirectOAuthService', () {
    test('allows only approved AlphaJournal HTTPS origins and local dev', () {
      for (final allowed in [
        'https://alphajournal.in',
        'https://www.alphajournal.in',
        'https://app.alphajournal.in',
        'https://community.alphajournal.in',
        'https://affiliate.alphajournal.in',
        'https://admin.alphajournal.in',
        'http://localhost:8080',
        'http://127.0.0.1:5000',
      ]) {
        expect(
          GoogleDirectOAuthService.isAllowedDirectOrigin(Uri.parse(allowed)),
          isTrue,
          reason: 'Expected $allowed to be allowed',
        );
      }

      for (final blocked in [
        'http://alphajournal.in',
        'https://evil-alphajournal.in',
        'https://preview.alphajournal.pages.dev',
        'https://ylxwgkhtwrizdmuhlhxs.supabase.co',
        'javascript:alert(1)',
      ]) {
        expect(
          GoogleDirectOAuthService.isAllowedDirectOrigin(Uri.parse(blocked)),
          isFalse,
          reason: 'Expected $blocked to be rejected',
        );
      }
    });

    test(
      'initiates first-party Google OIDC with SHA-256 nonce and alphajournal.in callback',
      () async {
        final browser = _FakeBrowserAdapter();
        final fixedNow = DateTime.utc(2026, 12, 2, 12, 0, 0);
        final service = GoogleDirectOAuthService(
          browserAdapter: browser,
          nowProvider: () => fixedNow,
          secureRandom: Random(42),
        );

        final dummyClient = SupabaseClient(
          'https://example.supabase.co',
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.dummy',
        );
        addTearDown(dummyClient.dispose);

        await service.signInWithGoogle(
          client: dummyClient,
          isWebOverride: true,
          baseUriOverride: Uri.parse('https://app.alphajournal.in/auth/login'),
          webClientIdOverride: '12345.apps.googleusercontent.com',
          directEnabledOverride: true,
        );

        expect(browser.lastNavigatedUrl, isNotNull);
        final authUri = Uri.parse(browser.lastNavigatedUrl!);
        expect(authUri.scheme, 'https');
        expect(authUri.host, 'accounts.google.com');
        expect(authUri.path, '/o/oauth2/v2/auth');
        expect(
          authUri.queryParameters['client_id'],
          '12345.apps.googleusercontent.com',
        );
        expect(
          authUri.queryParameters['redirect_uri'],
          'https://app.alphajournal.in/auth/callback',
        );
        expect(authUri.queryParameters['redirect_uri'], isNot(contains('supabase.co')));
        expect(authUri.queryParameters['response_type'], 'id_token');
        expect(authUri.queryParameters['response_mode'], 'fragment');
        expect(authUri.queryParameters['scope'], 'openid email profile');
        expect(authUri.queryParameters['prompt'], 'select_account');

        final rawHandshake = browser.storage[GoogleDirectOAuthService.storageKey];
        expect(rawHandshake, isNotNull);
        final handshake = jsonDecode(rawHandshake!) as Map<String, dynamic>;
        expect(handshake['state'], authUri.queryParameters['state']);
        expect(handshake['origin'], 'https://app.alphajournal.in');
        expect(handshake['createdAtMs'], fixedNow.millisecondsSinceEpoch);

        final rawNonce = handshake['nonce'] as String;
        expect(rawNonce.length, greaterThanOrEqualTo(32));
        expect(
          authUri.queryParameters['nonce'],
          GoogleDirectOAuthService.hashNonceForGoogle(rawNonce),
        );
        expect(authUri.queryParameters['nonce'], isNot(equals(rawNonce)));
      },
    );

    test(
      'verifies state, scrubs URL fragment immediately, and exchanges raw nonce + id_token',
      () async {
        final browser = _FakeBrowserAdapter();
        var currentNow = DateTime.utc(2026, 12, 2, 12, 0, 0);
        final service = GoogleDirectOAuthService(
          browserAdapter: browser,
          nowProvider: () => currentNow,
          secureRandom: Random(99),
        );

        final dummyClient = SupabaseClient(
          'https://example.supabase.co',
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.dummy',
        );
        addTearDown(dummyClient.dispose);

        await service.signInWithGoogle(
          client: dummyClient,
          isWebOverride: true,
          baseUriOverride: Uri.parse('https://community.alphajournal.in/auth/signup'),
          webClientIdOverride: '12345.apps.googleusercontent.com',
          directEnabledOverride: true,
        );

        final stored = jsonDecode(
          browser.storage[GoogleDirectOAuthService.storageKey]!,
        ) as Map<String, dynamic>;
        final expectedState = stored['state'] as String;
        final expectedRawNonce = stored['nonce'] as String;

        String? capturedToken;
        String? capturedNonce;
        final callbackUri = Uri.parse(
          'https://community.alphajournal.in/auth/callback'
          '#id_token=fake.google.jwt&state=$expectedState&token_type=Bearer',
        );

        currentNow = currentNow.add(const Duration(seconds: 30));
        final result = await service.consumeWebCallbackIfPresent(
          uri: callbackUri,
          client: null,
          exchangeIdToken: ({required idToken, required nonce}) async {
            // Fragment & storage must already be scrubbed before the network call.
            expect(browser.scrubbedPaths, ['/auth/callback']);
            expect(browser.storage, isEmpty);
            capturedToken = idToken;
            capturedNonce = nonce;
          },
        );

        expect(result.handled, isTrue);
        expect(result.authenticated, isTrue);
        expect(result.errorMessage, isNull);
        expect(capturedToken, 'fake.google.jwt');
        expect(capturedNonce, expectedRawNonce);

        // Replay of the exact same callback URI must fail closed.
        final replayResult = await service.consumeWebCallbackIfPresent(
          uri: callbackUri,
          client: null,
          exchangeIdToken: ({required idToken, required nonce}) async {
            fail('Replay must never invoke token exchange');
          },
        );
        expect(replayResult.handled, isTrue);
        expect(replayResult.authenticated, isFalse);
        expect(replayResult.errorMessage, contains('expired'));
      },
    );

    test('rejects CSRF state mismatch, expired handshakes, and cross-origin callbacks', () async {
      final browser = _FakeBrowserAdapter();
      final now = DateTime.utc(2026, 12, 2, 12, 0, 0);
      final service = GoogleDirectOAuthService(
        browserAdapter: browser,
        nowProvider: () => now,
      );

      // 1. CSRF state mismatch
      browser.writeSessionValue(
        GoogleDirectOAuthService.storageKey,
        jsonEncode({
          'state': 'expected-state',
          'nonce': 'raw-nonce-1',
          'origin': 'https://app.alphajournal.in',
          'createdAtMs': now.millisecondsSinceEpoch,
        }),
      );
      final csrfResult = await service.consumeWebCallbackIfPresent(
        uri: Uri.parse(
          'https://app.alphajournal.in/auth/callback#id_token=jwt&state=forged-state',
        ),
        client: null,
        exchangeIdToken: ({required idToken, required nonce}) async {
          fail('CSRF mismatch must not exchange token');
        },
      );
      expect(csrfResult.handled, isTrue);
      expect(csrfResult.authenticated, isFalse);
      expect(browser.scrubbedPaths, contains('/auth/callback'));
      expect(browser.storage, isEmpty);

      // 2. Expired handshake (>10 minutes old)
      browser.writeSessionValue(
        GoogleDirectOAuthService.storageKey,
        jsonEncode({
          'state': 'valid-state',
          'nonce': 'raw-nonce-2',
          'origin': 'https://app.alphajournal.in',
          'createdAtMs': now
              .subtract(const Duration(minutes: 11))
              .millisecondsSinceEpoch,
        }),
      );
      final expiredResult = await service.consumeWebCallbackIfPresent(
        uri: Uri.parse(
          'https://app.alphajournal.in/auth/callback#id_token=jwt&state=valid-state',
        ),
        client: null,
        exchangeIdToken: ({required idToken, required nonce}) async {
          fail('Expired handshake must not exchange token');
        },
      );
      expect(expiredResult.handled, isTrue);
      expect(expiredResult.authenticated, isFalse);

      // 3. Cross-origin replay
      browser.writeSessionValue(
        GoogleDirectOAuthService.storageKey,
        jsonEncode({
          'state': 'valid-state',
          'nonce': 'raw-nonce-3',
          'origin': 'https://app.alphajournal.in',
          'createdAtMs': now.millisecondsSinceEpoch,
        }),
      );
      final crossOriginResult = await service.consumeWebCallbackIfPresent(
        uri: Uri.parse(
          'https://community.alphajournal.in/auth/callback#id_token=jwt&state=valid-state',
        ),
        client: null,
        exchangeIdToken: ({required idToken, required nonce}) async {
          fail('Cross-origin replay must not exchange token');
        },
      );
      expect(crossOriginResult.handled, isTrue);
      expect(crossOriginResult.authenticated, isFalse);

      // 4. User cancelled on Google consent screen
      browser.writeSessionValue(
        GoogleDirectOAuthService.storageKey,
        jsonEncode({
          'state': 'valid-state',
          'nonce': 'raw-nonce-4',
          'origin': 'https://app.alphajournal.in',
          'createdAtMs': now.millisecondsSinceEpoch,
        }),
      );
      final cancelResult = await service.consumeWebCallbackIfPresent(
        uri: Uri.parse(
          'https://app.alphajournal.in/auth/callback#error=access_denied&state=valid-state',
        ),
        client: null,
      );
      expect(cancelResult.handled, isTrue);
      expect(cancelResult.authenticated, isFalse);
      expect(cancelResult.errorMessage, contains('cancelled'));

      // 5. Standard Supabase PKCE callback is left untouched
      final pkceResult = await service.consumeWebCallbackIfPresent(
        uri: Uri.parse('https://app.alphajournal.in/?code=pkce_code_123'),
        client: null,
      );
      expect(pkceResult.handled, isFalse);
      expect(pkceResult.authenticated, isFalse);
    });

    test(
      'recovers #id_token from captured initial href when router already stripped fragment',
      () async {
        final browser = _FakeBrowserAdapter();
        final now = DateTime.utc(2026, 12, 2, 12, 0, 0);
        final service = GoogleDirectOAuthService(
          browserAdapter: browser,
          nowProvider: () => now,
          secureRandom: Random(7),
        );

        final dummyClient = SupabaseClient(
          'https://example.supabase.co',
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.dummy',
        );
        addTearDown(dummyClient.dispose);

        await service.signInWithGoogle(
          client: dummyClient,
          isWebOverride: true,
          baseUriOverride: Uri.parse('https://app.alphajournal.in/auth/login'),
          webClientIdOverride: '12345.apps.googleusercontent.com',
          directEnabledOverride: true,
        );

        final stored =
            jsonDecode(browser.storage[GoogleDirectOAuthService.storageKey]!)
                as Map<String, dynamic>;
        final expectedState = stored['state'] as String;
        final expectedRawNonce = stored['nonce'] as String;

        // Simulate web/index.html having captured the untouched #id_token href
        // while GoRouter/PathUrlStrategy already replaced window.location to
        // `/auth/callback` without a fragment.
        browser.initialCallbackHref =
            'https://app.alphajournal.in/auth/callback'
            '#state=$expectedState&id_token=recovered.google.jwt&token_type=Bearer';

        String? capturedToken;
        String? capturedNonce;
        final result = await service.consumeWebCallbackIfPresent(
          uri: Uri.parse('https://app.alphajournal.in/auth/callback'),
          client: null,
          exchangeIdToken: ({required idToken, required nonce}) async {
            capturedToken = idToken;
            capturedNonce = nonce;
          },
        );

        expect(result.handled, isTrue);
        expect(result.authenticated, isTrue);
        expect(capturedToken, 'recovered.google.jwt');
        expect(capturedNonce, expectedRawNonce);
        expect(browser.initialCallbackHref, isNull);
        expect(service.consumePendingError(), isNull);
      },
    );

    test(
      'retains startup error once via consumePendingError and configures native app_return callback',
      () async {
        final browser = _FakeBrowserAdapter();
        final now = DateTime.utc(2026, 12, 2, 12, 0, 0);
        final service = GoogleDirectOAuthService(
          browserAdapter: browser,
          nowProvider: () => now,
        );

        browser.writeSessionValue(
          GoogleDirectOAuthService.storageKey,
          jsonEncode({
            'state': 'expected-state',
            'nonce': 'raw-nonce',
            'origin': 'https://app.alphajournal.in',
            'createdAtMs': now.millisecondsSinceEpoch,
          }),
        );

        final failed = await service.consumeWebCallbackIfPresent(
          uri: Uri.parse(
            'https://app.alphajournal.in/auth/callback#error=access_denied&state=expected-state',
          ),
          client: null,
        );
        expect(failed.handled, isTrue);
        expect(failed.authenticated, isFalse);
        expect(service.consumePendingError(), contains('cancelled'));
        expect(service.consumePendingError(), isNull);

        expect(
          GoogleDirectOAuthService.resolveOAuthRedirectUrl(
            isWeb: false,
            baseUri: Uri.parse('https://app.alphajournal.in/auth/login'),
          ),
          AppConstants.nativeAuthReturnCallbackUrl,
        );
        expect(
          GoogleDirectOAuthService.resolveOAuthLaunchMode(
            isWeb: false,
            platformOverride: TargetPlatform.macOS,
          ),
          LaunchMode.externalApplication,
        );
        expect(
          GoogleDirectOAuthService.resolveOAuthLaunchMode(
            isWeb: false,
            platformOverride: TargetPlatform.android,
          ),
          LaunchMode.externalApplication,
        );
        expect(
          GoogleDirectOAuthService.resolveOAuthLaunchMode(
            isWeb: false,
            platformOverride: TargetPlatform.iOS,
          ),
          LaunchMode.inAppBrowserView,
        );
      },
    );
  });
}
