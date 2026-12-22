import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/app_constants.dart';
import 'package:alphajournal/core/config/env_config.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_email_policy.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_browser.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';

/// Outcome returned when inspecting a web callback URI for a direct Google OIDC
/// handshake response.
class GoogleDirectOAuthCallbackResult {
  const GoogleDirectOAuthCallbackResult._({
    required this.handled,
    required this.authenticated,
    this.errorMessage,
  });

  const GoogleDirectOAuthCallbackResult.notHandled()
    : this._(handled: false, authenticated: false);

  const GoogleDirectOAuthCallbackResult.success()
    : this._(handled: true, authenticated: true);

  const GoogleDirectOAuthCallbackResult.failure(String message)
    : this._(handled: true, authenticated: false, errorMessage: message);

  /// Whether the callback belonged to the direct Google OIDC flow.
  final bool handled;

  /// Whether a Supabase session was established from the verified ID token.
  final bool authenticated;

  /// Sanitized user-facing error message when [handled] is true and
  /// [authenticated] is false.
  final String? errorMessage;
}

/// First-party Google OIDC sign-in orchestrator for AlphaJournal.
///
/// When `GOOGLE_WEB_CLIENT_ID` is configured on an approved AlphaJournal web
/// origin (`alphajournal.in`, `app.`, `community.`, `affiliate.`, `admin.`, or
/// `localhost`), this initiates an OpenID Connect sign-in directly against
/// `accounts.google.com` with `redirect_uri = <origin>/auth/callback`, a
/// 256-bit CSRF `state`, and a SHA-256 `nonce`, then exchanges the returned
/// `id_token` via `supabase.auth.signInWithIdToken`.
///
/// Benefits:
/// - Google's consent screen displays **AlphaJournal** (once brand-verified)
///   and `alphajournal.in` instead of `<project-ref>.supabase.co`, without
///   requiring the paid Supabase Custom Domain add-on.
/// - Preserves cryptographic replay protection via SHA-256 nonce verification
///   in Supabase Auth (no need to enable "Skip nonce check").
/// - Falls back seamlessly to `supabase.auth.signInWithOAuth` on native
///   platforms, preview hosts, or when `GOOGLE_WEB_CLIENT_ID` is not set.
class GoogleDirectOAuthService {
  GoogleDirectOAuthService({
    GoogleDirectOAuthBrowserAdapter? browserAdapter,
    DateTime Function()? nowProvider,
    Random? secureRandom,
  }) : _browser = browserAdapter ?? createGoogleDirectOAuthBrowserAdapter(),
       _now = nowProvider ?? DateTime.now,
       _random = secureRandom ?? Random.secure();

  static final GoogleDirectOAuthService instance = GoogleDirectOAuthService();

  static const String storageKey = 'aj_google_oidc_v1';
  static const String callbackPath = '/auth/callback';
  static const Duration handshakeTtl = Duration(minutes: 10);

  static const Set<String> _allowedProdHosts = <String>{
    'alphajournal.in',
    'www.alphajournal.in',
    'app.alphajournal.in',
    'community.alphajournal.in',
    'affiliate.alphajournal.in',
    'admin.alphajournal.in',
  };

  final GoogleDirectOAuthBrowserAdapter _browser;
  final DateTime Function() _now;
  final Random _random;
  String? _pendingErrorMessage;

  /// Returns and clears any direct Google OIDC callback error recorded during
  /// early startup (before `AuthWrapper` mounted).
  String? consumePendingError() {
    final err = _pendingErrorMessage;
    _pendingErrorMessage = null;
    return err;
  }

  /// Resolves the appropriate OAuth redirect URI for the active platform.
  ///
  /// Web falls back to the current origin; native platforms use the verified
  /// HTTPS App/Universal Link callback with `app_return=1` so browsers on
  /// macOS, Windows, Linux, or unverified mobile installs automatically hand
  /// the PKCE authorization code back to the installed AlphaJournal app.
  static String resolveOAuthRedirectUrl({
    required bool isWeb,
    required Uri baseUri,
  }) {
    if (isWeb) return baseUri.origin;
    return AppConstants.nativeAuthReturnCallbackUrl;
  }

  /// Resolves the browser launch mode for Supabase-brokered OAuth sign-in.
  ///
  /// Desktop and Android launch the external system browser so OS link/scheme
  /// handoff returns directly to AlphaJournal after sign-in; iOS uses the
  /// in-app authentication browser sheet.
  static LaunchMode resolveOAuthLaunchMode({
    required bool isWeb,
    TargetPlatform? platformOverride,
  }) {
    if (isWeb) return LaunchMode.platformDefault;
    final platform = platformOverride ?? defaultTargetPlatform;
    if (platform == TargetPlatform.iOS) {
      return LaunchMode.inAppBrowserView;
    }
    return LaunchMode.externalApplication;
  }

  /// Returns true when [originUri] is an approved AlphaJournal HTTPS host or a
  /// loopback development host registered for first-party `/auth/callback`.
  static bool isAllowedDirectOrigin(Uri originUri) {
    final host = originUri.host.trim().toLowerCase();
    if (host.isEmpty) return false;
    if (originUri.scheme == 'https' && _allowedProdHosts.contains(host)) {
      return true;
    }
    if ((originUri.scheme == 'http' || originUri.scheme == 'https') &&
        (host == 'localhost' || host == '127.0.0.1')) {
      return true;
    }
    return false;
  }

  /// Generates a 256-bit cryptographically random URL-safe token.
  String generateSecureToken() {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Computes the lowercase SHA-256 hex digest of [rawNonce], matching
  /// Supabase Auth's `signInWithIdToken` nonce verification format.
  static String hashNonceForGoogle(String rawNonce) {
    return sha256.convert(utf8.encode(rawNonce)).toString();
  }

  /// Constant-time string comparison for CSRF `state` verification.
  static bool constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }

  /// Builds the direct Google OpenID Connect authorization URL using
  /// `response_type=id_token` in URL fragment mode with a SHA-256 hashed nonce
  /// and CSRF state.
  static Uri buildAuthorizationUri({
    required String clientId,
    required Uri originUri,
    required String state,
    required String hashedNonce,
    String prompt = 'select_account',
  }) {
    final redirectUri = '${originUri.origin}$callbackPath';
    return Uri.https('accounts.google.com', '/o/oauth2/v2/auth', <String, String>{
      'client_id': clientId.trim(),
      'redirect_uri': redirectUri,
      'response_type': 'id_token',
      'response_mode': 'fragment',
      'scope': 'openid email profile',
      'nonce': hashedNonce,
      'state': state,
      'prompt': prompt,
    });
  }

  /// Starts Google Sign-In using first-party web OIDC when configured on an
  /// approved AlphaJournal origin, or falls back to Supabase's standard
  /// `signInWithOAuth` flow otherwise.
  Future<void> signInWithGoogle({
    required SupabaseClient client,
    bool? isWebOverride,
    Uri? baseUriOverride,
    String? webClientIdOverride,
    bool? directEnabledOverride,
  }) async {
    _pendingErrorMessage = null;
    final isWeb = isWebOverride ?? kIsWeb;
    final baseUri = baseUriOverride ?? Uri.base;
    final webClientId = (webClientIdOverride ?? EnvConfig.googleWebClientId)
        .trim();
    final directEnabled =
        directEnabledOverride ?? EnvConfig.googleDirectOAuthEnabled;

    if (isWeb &&
        directEnabled &&
        webClientId.isNotEmpty &&
        isAllowedDirectOrigin(baseUri)) {
      final state = generateSecureToken();
      final rawNonce = generateSecureToken();
      final hashedNonce = hashNonceForGoogle(rawNonce);

      final handshake = jsonEncode(<String, Object>{
        'state': state,
        'nonce': rawNonce,
        'origin': baseUri.origin,
        'createdAtMs': _now().millisecondsSinceEpoch,
      });
      _browser.writeSessionValue(storageKey, handshake);

      final authUri = buildAuthorizationUri(
        clientId: webClientId,
        originUri: baseUri,
        state: state,
        hashedNonce: hashedNonce,
      );
      _browser.navigateTo(authUri.toString());
      return;
    }

    final launched = await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: resolveOAuthRedirectUrl(isWeb: isWeb, baseUri: baseUri),
      authScreenLaunchMode: resolveOAuthLaunchMode(isWeb: isWeb),
      queryParams: const <String, String>{'prompt': 'select_account'},
    );
    if (!launched) {
      throw StateError('Could not open Google sign-in. Please retry.');
    }
  }

  GoogleDirectOAuthCallbackResult _recordFailure(String message) {
    _pendingErrorMessage = message;
    return GoogleDirectOAuthCallbackResult.failure(message);
  }

  /// Inspects [uri] (or the untouched initial browser callback captured before
  /// Flutter routing mutated `window.history`) for a direct Google OIDC
  /// `#id_token=...` or `#error=...` callback, immediately scrubs the URL
  /// fragment, validates CSRF `state` and TTL against storage, and exchanges
  /// the ID token with Supabase.
  Future<GoogleDirectOAuthCallbackResult> consumeWebCallbackIfPresent({
    required Uri uri,
    required SupabaseClient? client,
    Future<void> Function({required String idToken, required String nonce})?
    exchangeIdToken,
  }) async {
    final capturedHref = _browser.takeInitialCallbackHref();
    final effectiveUri =
        (uri.fragment.isEmpty &&
            capturedHref != null &&
            capturedHref.isNotEmpty)
        ? (Uri.tryParse(capturedHref) ?? uri)
        : uri;

    final fragmentParams = _parseFragmentParams(effectiveUri.fragment);
    final idToken = fragmentParams['id_token']?.trim() ?? '';
    final returnedError =
        fragmentParams['error']?.trim() ??
        effectiveUri.queryParameters['error']?.trim() ??
        '';
    final returnedState =
        fragmentParams['state']?.trim() ??
        effectiveUri.queryParameters['state']?.trim() ??
        '';

    final rawPending = _browser.readSessionValue(storageKey);
    final hasDirectPayload =
        idToken.isNotEmpty ||
        (returnedError.isNotEmpty &&
            rawPending != null &&
            rawPending.isNotEmpty);

    if (!hasDirectPayload) {
      return const GoogleDirectOAuthCallbackResult.notHandled();
    }

    // Scrub the token fragment and single-use handshake immediately before any
    // network exchange so credentials never linger in browser history or logs.
    _browser.scrubUrlFragment(callbackPath);
    _browser.removeSessionValue(storageKey);

    if (returnedError.isNotEmpty) {
      if (returnedError == 'access_denied') {
        return _recordFailure(
          'Google sign-in was cancelled. You can try again anytime.',
        );
      }
      return _recordFailure(
        'Google sign-in could not be completed. Please try again.',
      );
    }

    if (rawPending == null || rawPending.isEmpty) {
      debugPrint('[GoogleDirectOAuth] Missing pending handshake state.');
      return _recordFailure(
        'Your Google sign-in session expired. Please try signing in again.',
      );
    }

    Map<String, dynamic> pending;
    try {
      final decoded = jsonDecode(rawPending);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid handshake payload');
      }
      pending = decoded;
    } catch (_) {
      debugPrint('[GoogleDirectOAuth] Malformed pending handshake payload.');
      return _recordFailure(
        'Your Google sign-in session could not be verified. Please try again.',
      );
    }

    final expectedState = (pending['state'] as String?)?.trim() ?? '';
    final rawNonce = (pending['nonce'] as String?)?.trim() ?? '';
    final expectedOrigin = (pending['origin'] as String?)?.trim() ?? '';
    final createdAtMs = pending['createdAtMs'];

    if (expectedState.isEmpty ||
        rawNonce.isEmpty ||
        createdAtMs is! int ||
        _now().millisecondsSinceEpoch - createdAtMs >
            handshakeTtl.inMilliseconds ||
        _now().millisecondsSinceEpoch < createdAtMs - 60000) {
      debugPrint('[GoogleDirectOAuth] Expired or incomplete handshake state.');
      return _recordFailure(
        'Your Google sign-in session expired. Please try signing in again.',
      );
    }

    if (expectedOrigin.isNotEmpty &&
        effectiveUri.hasAuthority &&
        effectiveUri.origin != expectedOrigin) {
      debugPrint('[GoogleDirectOAuth] Origin mismatch on callback.');
      return _recordFailure(
        'Google sign-in origin could not be verified. Please try again.',
      );
    }

    if (returnedState.isEmpty ||
        !constantTimeEquals(returnedState, expectedState)) {
      debugPrint('[GoogleDirectOAuth] CSRF state verification failed.');
      return _recordFailure(
        'Google sign-in verification failed. Please retry from AlphaJournal.',
      );
    }

    // Enforce strict verified @gmail.com-only policy before exchanging the ID
    // token so non-Gmail Google Workspace / hosted-domain accounts never create
    // a row in auth.users or public.profiles.
    final Map<String, dynamic>? jwtClaims = _tryDecodeJwtPayload(idToken);
    if (jwtClaims != null) {
      final String claimEmail = (jwtClaims['email'] as String?)?.trim() ?? '';
      final Object? verifiedRaw = jwtClaims['email_verified'];
      final bool emailVerified =
          verifiedRaw == null || verifiedRaw == true || verifiedRaw == 'true';
      if (claimEmail.isNotEmpty) {
        final AuthEmailValidationResult emailCheck =
            AuthEmailPolicy.validateGmail(claimEmail);
        if (!emailCheck.isValid || !emailVerified) {
          debugPrint('[GoogleDirectOAuth] Rejected non-Gmail or unverified account.');
          return _recordFailure(
            emailVerified
                ? AuthEmailPolicy.gmailOnlyMessage
                : 'Your @gmail.com address must be verified with Google before signing in.',
          );
        }
      }
    }

    if (exchangeIdToken == null && client == null) {
      return _recordFailure(
        'Authentication service is unavailable. Please retry in a moment.',
      );
    }

    try {
      if (exchangeIdToken != null) {
        await exchangeIdToken(idToken: idToken, nonce: rawNonce);
      } else {
        await client!.auth.signInWithIdToken(
          provider: OAuthProvider.google,
          idToken: idToken,
          nonce: rawNonce,
        );
      }
      _pendingErrorMessage = null;
      return const GoogleDirectOAuthCallbackResult.success();
    } on AuthException catch (e) {
      debugPrint('[GoogleDirectOAuth] Supabase token exchange rejected.');
      if (AuthEmailPolicy.isGmailPolicyTriggerError(
        e.message,
        errorCode: e.code,
      )) {
        return _recordFailure(AuthEmailPolicy.gmailOnlyMessage);
      }
      final String? directCapacity = AuthRepository.mapCapacityErrorMessage(
        rawMessage: e.message,
        errorCode: e.code,
      );
      if (directCapacity != null) {
        return _recordFailure(directCapacity);
      }
      if (client != null &&
          AuthRepository.isGenericNewUserDatabaseError(e.message)) {
        final resolved = await SupabaseAuthBackendService.instance
            .resolveSignupOrOAuthError(
              e.message,
              errorCode: e.code,
              fallbackMessage:
                  'Unable to complete Google sign-in. Please try again.',
            );
        return _recordFailure(resolved.message);
      }
      return _recordFailure(
        e.message.trim().isNotEmpty
            ? e.message
            : 'Unable to complete Google sign-in. Please try again.',
      );
    } catch (_) {
      debugPrint('[GoogleDirectOAuth] Unexpected token exchange failure.');
      return _recordFailure(
        'Unable to complete Google sign-in right now. Please try again.',
      );
    }
  }

  static Map<String, String> _parseFragmentParams(String fragment) {
    if (fragment.isEmpty || !fragment.contains('=')) {
      return const <String, String>{};
    }
    try {
      return Uri.splitQueryString(fragment);
    } catch (_) {
      return const <String, String>{};
    }
  }

  static Map<String, dynamic>? _tryDecodeJwtPayload(String jwt) {
    final List<String> parts = jwt.split('.');
    if (parts.length < 2) return null;
    try {
      final String normalized = base64Url.normalize(parts[1]);
      final String decoded = utf8.decode(base64Url.decode(normalized));
      final Object? jsonObj = jsonDecode(decoded);
      if (jsonObj is Map<String, dynamic>) return jsonObj;
    } catch (_) {}
    return null;
  }
}
