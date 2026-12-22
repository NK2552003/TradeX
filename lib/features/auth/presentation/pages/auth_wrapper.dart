import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/auth/app_session_cleaner.dart';
import 'package:alphajournal/core/billing/revenuecat_billing.dart';
import 'package:alphajournal/core/config/cross_subdomain_storage.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/config/startup_ready.dart';
import 'package:alphajournal/core/data/session_trader.dart';
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/core/security/private_message_service.dart';
import 'package:alphajournal/core/widgets/app_scaffold.dart';
import 'package:alphajournal/features/affiliate_program/presentation/pages/affiliate_application_page.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/repositories/supabase_auth_otp_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/auth_session_storage.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_service.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/affiliate_profile_model.dart';
import 'package:alphajournal/features/auth/models/auth_state.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/otp_purpose.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';
import 'package:alphajournal/features/auth/presentation/pages/forgot_password_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/get_started_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/login_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/oauth_legal_onboarding_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/otp_verification_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/signup_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/splash_screen.dart';
import 'package:alphajournal/features/auth/presentation/pages/subscription_pricing_page.dart';

/// Central Auth Wrapper controlling the dynamic navigation flow across:
/// Splash -> Onboarding (Get Started) -> Login / Signup / Forgot Password -> Subscription -> Authenticated AppScaffold Shell.
///
/// Features persistent session restoration, route guarding with loading states
/// (eliminating login page flashing), and stateful page recovery upon reload.
class AuthWrapper extends StatefulWidget {
  const AuthWrapper({
    super.key,
    this.initialStage = AuthStage.splash,
    this.authRepository,
    this.initialDestination,
    this.openRequest,
    this.profileHandle,
    this.onDestinationChanged,
    this.onOpenRecord,
    this.onStageChanged,
    this.onRoleChanged,
    this.loginNotice,
  });

  final AuthStage initialStage;
  final String? initialDestination;
  final AppLinkOpenRequest? openRequest;
  final String? profileHandle;
  final ValueChanged<String>? onDestinationChanged;
  final ValueChanged<AppLinkRef>? onOpenRecord;
  final ValueChanged<AuthStage>? onStageChanged;
  final ValueChanged<UserRole>? onRoleChanged;

  /// Context message shown on the login screen (e.g. deep-link sign-in prompt).
  final String? loginNotice;

  static String? _pendingOAuthLinkError;

  /// Returns and clears any OAuth callback error recorded while a session was
  /// already active (for example during connected-account linking).
  static String? consumePendingOAuthError() {
    final error = _pendingOAuthLinkError;
    _pendingOAuthLinkError = null;
    return error;
  }

  final AuthRepository? authRepository;

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  static const Duration _sessionRestoreTimeout = Duration(seconds: 15);

  late AuthSessionState _sessionState;
  late final AuthRepository _authRepository;
  bool _isAuthLoading = true;
  bool _splashCompleted = false;
  AuthStage? _pendingResolvedStage;
  UserProfileModel? _authenticatedProfile;
  AffiliateProfileModel? _authenticatedAffProfile;
  UserRole? _authenticatedRole;
  bool _requiresOAuthLegalOnboarding = false;
  bool _oauthTermsPreAccepted = false;
  bool _oauthPrivacyPreAccepted = false;
  String _initialAppDestination = 'community';
  String? _oauthErrorNotice;
  int _restoreGeneration = 0;
  bool _restoreInFlight = false;
  String? _restoringUserId;
  StreamSubscription<AuthState>? _authSubscription;
  Timer? _restoreTimeoutTimer;

  @override
  void initState() {
    super.initState();
    _authRepository =
        widget.authRepository ?? SupabaseAuthBackendService.instance;

    final String? preview = CustomerDataPolicy.developmentPreview(
      Uri.base,
      debug: kDebugMode,
    );

    final AuthStage resolvedStage = switch (preview) {
      'application' => AuthStage.affiliateApplication,
      'pricing' || 'subscription' => AuthStage.subscription,
      'customer' || 'affiliate' || 'admin' => AuthStage.authenticated,
      _ => widget.initialStage,
    };
    final AuthStage initialStage = (kIsWeb && resolvedStage == AuthStage.splash)
        ? AuthStage.login
        : resolvedStage;

    final String currentHost = Uri.base.host.toLowerCase();
    final UserRole? subdomainRole = CustomerRoute.requiredRoleForSubdomain(
      currentHost,
    );
    final bool isAdminDestination =
        widget.initialDestination == 'admin_console' ||
        (widget.initialDestination?.startsWith('admin_') ?? false);

    final UserRole initialRole = switch (preview) {
      'affiliate' => UserRole.affiliate,
      'admin' => UserRole.userAdmin,
      'application' => UserRole.affiliate,
      _ =>
        isAdminDestination
            ? UserRole.userAdmin
            : (subdomainRole ?? UserRole.customer),
    };

    _sessionState = AuthSessionState(
      stage: initialStage,
      role: initialRole,
      email: preview == null ? '' : 'design.preview@alphajournal.local',
      userId: preview == null ? '' : 'usr_design_preview',
      displayName: preview == null ? '' : 'Design Preview',
    );

    if (preview != null || kIsWeb) {
      _isAuthLoading = preview == null;
      _splashCompleted = true;
      if (preview == null) {
        _setupAuthStateListener();
        _restoreActiveSession();
      }
    } else {
      _isAuthLoading = true;
      _setupAuthStateListener();
      _restoreActiveSession();
    }
  }

  @override
  void dispose() {
    _restoreTimeoutTimer?.cancel();
    _authSubscription?.cancel();
    super.dispose();
  }

  void _setupAuthStateListener() {
    if (!SupabaseConfig.isConfigured) return;
    try {
      final client = SupabaseConfig.client;
      if (client != null) {
        if (SupabaseConfig.consumePendingPasswordRecovery() && mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _restoreGeneration++;
            _restoreTimeoutTimer?.cancel();
            setState(() {
              _isAuthLoading = false;
              _sessionState = _sessionState.copyWith(
                stage: AuthStage.forgotPassword,
              );
            });
          });
        }
        _authSubscription = client.auth.onAuthStateChange.listen((data) {
          final event = data.event;
          if (event == AuthChangeEvent.signedIn &&
              (SupabaseAuthBackendService.instance.passwordSignInPending ||
                  _sessionState.stage == AuthStage.forgotPassword)) {
            return;
          }
          if (event == AuthChangeEvent.passwordRecovery) {
            SupabaseConfig.consumePendingPasswordRecovery();
            if (mounted) {
              _restoreGeneration++;
              _restoreTimeoutTimer?.cancel();
              _splashCompleted = true;
              _resolveTo(AuthStage.forgotPassword);
              widget.onStageChanged?.call(AuthStage.forgotPassword);
            }
            return;
          }
          final changedAccount =
              event == AuthChangeEvent.signedIn &&
              data.session?.user.id != _sessionState.userId;
          if (changedAccount &&
              _sessionState.stage == AuthStage.authenticated) {
            if (mounted) setState(() => _isAuthLoading = true);
          }
          final String? eventUserId = data.session?.user.id;
          final bool duplicateInFlightSignIn =
              event == AuthChangeEvent.signedIn &&
              _restoreInFlight &&
              eventUserId != null &&
              eventUserId.isNotEmpty &&
              eventUserId == _restoringUserId;
          if (!duplicateInFlightSignIn &&
              ((event == AuthChangeEvent.signedIn &&
                      (_sessionState.stage != AuthStage.authenticated ||
                          changedAccount)) ||
                  (event == AuthChangeEvent.userUpdated &&
                      _sessionState.stage == AuthStage.authenticated))) {
            unawaited(_restoreActiveSession());
          }
          if (event == AuthChangeEvent.signedOut &&
              _sessionState.stage != AuthStage.forgotPassword) {
            _resetToLoggedOutState();
          }
        }, onError: (Object error) {
          debugPrint('[AuthWrapper] Auth stream error: $error');
          unawaited(_handleAuthStreamError(error));
        });
      }
    } catch (e) {
      debugPrint('[AuthWrapper] Auth listener error: $e');
    }
  }

  Future<void> _handleAuthStreamError(Object error) async {
    final String rawMessage = error is AuthException
        ? error.message
        : error.toString();
    final String? errorCode = error is AuthException ? error.code : null;
    final resolved = await SupabaseAuthBackendService.instance
        .resolveSignupOrOAuthError(
          rawMessage,
          errorCode: errorCode,
          fallbackMessage:
              'Unable to complete authentication. Please try again.',
          statusLoader: () =>
              _authRepository.getSignupCapacityStatus(forceRefresh: true),
        );
    if (!mounted) return;
    final hasActiveSession =
        SupabaseConfig.client?.auth.currentSession != null;
    if (hasActiveSession) {
      AuthWrapper._pendingOAuthLinkError = resolved.message;
      return;
    }
    setState(() {
      _isAuthLoading = false;
      _oauthErrorNotice = resolved.message;
    });
    if (_sessionState.stage != AuthStage.login) {
      _resolveTo(AuthStage.login);
    }
  }

  void _resolveTo(AuthStage stage) {
    _pendingResolvedStage = stage;
    if (_splashCompleted || widget.initialStage != AuthStage.splash || kIsWeb) {
      _applyPendingStage();
    }
  }

  void _onSplashFinish() {
    _splashCompleted = true;
    if (_pendingResolvedStage != null) {
      _applyPendingStage();
    }
  }

  void _applyPendingStage() {
    if (!mounted) return;
    final stage = _pendingResolvedStage ?? AuthStage.login;
    setState(() {
      _isAuthLoading = false;
      if (stage == AuthStage.authenticated && _authenticatedProfile != null) {
        _sessionState = AuthSessionState(
          stage: AuthStage.authenticated,
          userId: _authenticatedProfile!.id,
          email: _authenticatedProfile!.email,
          displayName: _authenticatedProfile!.displayName,
          role: _authenticatedRole ?? _sessionState.role,
          hasCompletedOnboarding: _sessionState.hasCompletedOnboarding,
          profile: _authenticatedProfile,
          affiliateProfile: _authenticatedAffProfile,
        );
      } else {
        _sessionState = _sessionState.copyWith(stage: stage);
      }
    });
    if (stage == AuthStage.authenticated) {
      widget.onRoleChanged?.call(_sessionState.role);
      if (!_requiresOAuthLegalOnboarding) {
        widget.onStageChanged?.call(AuthStage.authenticated);
      }
    }
  }

  String _sanitizeOAuthHandle(User user, {bool withSuffix = false}) {
    final userMeta = user.userMetadata ?? <String, dynamic>{};
    final email = user.email ?? '';
    final rawCandidate =
        (userMeta['user_name'] as String?) ??
        (userMeta['preferred_username'] as String?) ??
        (email.isNotEmpty ? email.split('@').first : null) ??
        (userMeta['full_name'] as String?) ??
        (userMeta['name'] as String?) ??
        '';
    var normalized = rawCandidate
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^@+'), '')
        .replaceAll(RegExp(r'[^a-z0-9_]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final suffix = user.id.replaceAll('-', '').substring(0, 6).toLowerCase();
    if (normalized.length < 3) {
      normalized = 'trader_$suffix';
    } else if (withSuffix) {
      final prefix = normalized.length > 20
          ? normalized.substring(0, 20)
          : normalized;
      normalized = '${prefix}_$suffix';
    }
    return '@$normalized';
  }

  Future<UserProfileModel> _ensureOAuthUserProfile(
    SupabaseClient client,
    User user,
  ) async {
    try {
      await client.rpc('ensure_own_profile');
    } catch (e) {
      debugPrint('[AuthWrapper] ensure_own_profile rpc skipped: $e');
    }

    final existing = await _authRepository.getProfile(user.id);
    if (existing != null) return existing;

    final userMeta = user.userMetadata ?? <String, dynamic>{};
    final email = user.email ?? '';
    final fullName =
        (userMeta['full_name'] as String?) ??
        (userMeta['name'] as String?) ??
        (email.isNotEmpty ? email.split('@').first : 'Trader');
    final avatar =
        (userMeta['avatar_url'] as String?) ?? (userMeta['picture'] as String?);
    final referralSuffix = user.id
        .replaceAll('-', '')
        .substring(0, 6)
        .toUpperCase();
    var handle = _sanitizeOAuthHandle(user);

    for (final useUniqueSuffix in const <bool>[false, true]) {
      handle = _sanitizeOAuthHandle(user, withSuffix: useUniqueSuffix);
      try {
        await client.from('profiles').upsert({
          'id': user.id,
          'email': email,
          'display_name': fullName,
          'handle': handle,
          'role': 'customer',
          'status': 'active',
          'referral_code': 'REF-ALPHAJOURNAL-$referralSuffix',
          'avatar_url': avatar,
          'updated_at': DateTime.now().toIso8601String(),
        });
        break;
      } catch (e) {
        debugPrint(
          '[AuthWrapper] Auto-upsert profile warning (suffix=$useUniqueSuffix): $e',
        );
      }
    }

    final verified = await _authRepository.getProfile(user.id);
    if (verified != null) return verified;

    return UserProfileModel(
      id: user.id,
      email: email,
      displayName: fullName,
      handle: handle,
      role: UserRole.customer,
      status: ProfileStatus.active,
      referralCode: 'REF-ALPHAJOURNAL-$referralSuffix',
      avatarUrl: avatar,
      createdAt: DateTime.now(),
    );
  }

  Future<void> _restoreActiveSession() async {
    final int gen = ++_restoreGeneration;
    _restoreInFlight = true;
    _restoringUserId = SupabaseConfig.isConfigured
        ? SupabaseConfig.client?.auth.currentUser?.id ??
              SupabaseConfig.client?.auth.currentSession?.user.id
        : null;
    final restoreTimeout = Timer(_sessionRestoreTimeout, () {
      if (!mounted || gen != _restoreGeneration) return;
      debugPrint(
        '[AuthWrapper] Session restoration exceeded '
        '${_sessionRestoreTimeout.inSeconds}s; returning to sign in.',
      );
      _restoreGeneration++;
      _restoreInFlight = false;
      _restoringUserId = null;
      _resolveTo(AuthStage.login);
    });
    _restoreTimeoutTimer?.cancel();
    _restoreTimeoutTimer = restoreTimeout;
    try {
      await AuthSessionStorage.removeLegacyToken();
      if (!mounted || gen != _restoreGeneration) return;

      // 0. On Web, handle first-party Google OIDC (#id_token=) or Supabase OAuth
      // (?code= / #access_token=) callbacks before checking the active session.
      if (kIsWeb && SupabaseConfig.isConfigured) {
        final uri = Uri.base;
        final directOAuthResult = await GoogleDirectOAuthService.instance
            .consumeWebCallbackIfPresent(
              uri: uri,
              client: SupabaseConfig.client,
            );
        if (!mounted || gen != _restoreGeneration) return;
        if (directOAuthResult.handled) {
          if (directOAuthResult.authenticated) {
            await SupabaseConfig.persistActiveSession();
            if (!mounted || gen != _restoreGeneration) return;
          } else if (directOAuthResult.errorMessage != null &&
              directOAuthResult.errorMessage!.isNotEmpty) {
            final resolved = await SupabaseAuthBackendService.instance
                .resolveSignupOrOAuthError(
                  directOAuthResult.errorMessage,
                  statusLoader: () => _authRepository.getSignupCapacityStatus(
                    forceRefresh: true,
                  ),
                );
            if (!mounted || gen != _restoreGeneration) return;
            _oauthErrorNotice = resolved.message;
          }
        } else {
          final pendingDirectError = GoogleDirectOAuthService.instance
              .consumePendingError();
          if (pendingDirectError != null &&
              pendingDirectError.isNotEmpty &&
              SupabaseConfig.client?.auth.currentSession == null) {
            final resolved = await SupabaseAuthBackendService.instance
                .resolveSignupOrOAuthError(
                  pendingDirectError,
                  statusLoader: () => _authRepository.getSignupCapacityStatus(
                    forceRefresh: true,
                  ),
                );
            if (!mounted || gen != _restoreGeneration) return;
            _oauthErrorNotice = resolved.message;
          }
          final fragmentParams = uri.fragment.contains('=')
              ? Uri.splitQueryString(uri.fragment)
              : const <String, String>{};
          final oauthError =
              uri.queryParameters['error_description'] ??
              uri.queryParameters['error'] ??
              fragmentParams['error_description'] ??
              fragmentParams['error'];
          final hasActiveSession =
              SupabaseConfig.client?.auth.currentSession != null;
          if (oauthError != null && oauthError.isNotEmpty) {
            final oauthCode =
                uri.queryParameters['error_code'] ??
                fragmentParams['error_code'];
            final resolved = await SupabaseAuthBackendService.instance
                .resolveSignupOrOAuthError(
                  oauthError,
                  errorCode: oauthCode,
                  statusLoader: () => _authRepository.getSignupCapacityStatus(
                    forceRefresh: true,
                  ),
                );
            if (!mounted || gen != _restoreGeneration) return;
            if (hasActiveSession) {
              AuthWrapper._pendingOAuthLinkError = resolved.message;
            } else {
              _oauthErrorNotice = resolved.message;
            }
          }
          final hasOAuthPayload =
              uri.queryParameters.containsKey('code') ||
              (uri.fragment.isNotEmpty &&
                  uri.fragment.contains('access_token='));
          final bool isSecurityAccountLinking = uri.path.toLowerCase().contains(
            'settings_security',
          );
          // Supabase.initialize() already exchanges PKCE `?code=` callbacks on
          // web when `detectSessionInUri` is enabled. Only invoke
          // getSessionFromUrl() when no session was established yet (or during
          // explicit connected-account linking on /settings_security) so we
          // never re-consume a used PKCE verifier and poison auth state.
          if (hasOAuthPayload &&
              (!hasActiveSession || isSecurityAccountLinking)) {
            try {
              await SupabaseConfig.client?.auth.getSessionFromUrl(uri);
              await SupabaseConfig.persistActiveSession();
            } catch (e) {
              debugPrint('[AuthWrapper] getSessionFromUrl error: $e');
              final raw = e is AuthException ? e.message : '$e';
              final code = e is AuthException ? e.code : null;
              final resolved = await SupabaseAuthBackendService.instance
                  .resolveSignupOrOAuthError(
                    raw,
                    errorCode: code,
                    statusLoader: () => _authRepository.getSignupCapacityStatus(
                      forceRefresh: true,
                    ),
                  );
              if (!mounted || gen != _restoreGeneration) return;
              if (hasActiveSession &&
                  (AuthWrapper._pendingOAuthLinkError == null ||
                      AuthWrapper._pendingOAuthLinkError!.isEmpty)) {
                AuthWrapper._pendingOAuthLinkError = resolved.message;
              } else if (!hasActiveSession && resolved.isCapacityError) {
                _oauthErrorNotice = resolved.message;
              }
            }
          }
        }
      }
      if (!mounted || gen != _restoreGeneration) return;

      // 1. Live Supabase Session Check
      if (SupabaseConfig.isConfigured) {
        final client = SupabaseConfig.client;
        if (client != null) {
          final session = client.auth.currentSession;
          final user = client.auth.currentUser ?? session?.user;

          if (session != null && user != null) {
            // Check if current session token has expired
            if (session.isExpired) {
              try {
                final refreshRes = await client.auth.refreshSession();
                if (!mounted || gen != _restoreGeneration) return;
                if (refreshRes.session == null) {
                  // Expired token could not be refreshed -> redirect to login
                  await AuthSessionStorage.clearSession();
                  _resolveTo(AuthStage.login);
                  return;
                }
              } on AuthException catch (e) {
                final code = int.tryParse(e.statusCode ?? '');
                final msg = e.message.toLowerCase();
                final bool terminalAuthError =
                    code == 400 ||
                    code == 401 ||
                    code == 403 ||
                    msg.contains('invalid_grant') ||
                    msg.contains('refresh_token_not_found') ||
                    msg.contains('invalid refresh token');
                debugPrint('[AuthWrapper] Token refresh auth error: $code');
                if (!mounted || gen != _restoreGeneration) return;
                if (terminalAuthError) {
                  await AuthSessionStorage.clearSession();
                  _resolveTo(AuthStage.login);
                  return;
                }
              } catch (_) {
                // Transient offline / timeout error: preserve the local session
                // so mobile users are not logged out while offline.
                debugPrint('[AuthWrapper] Offline during token refresh; retaining cached session.');
                if (!mounted || gen != _restoreGeneration) return;
              }
            }

            final signedInId = user.id;
            _oauthErrorNotice = null;
            unawaited(RevenueCatBilling.identify(signedInId));
            await LegalConsentRepositoryImpl.instance
                .flushPendingOAuthConsentIfAny(userId: signedInId);
            if (!mounted || gen != _restoreGeneration) return;
            unawaited(
              PrivateMessageService.instance
                  .checkStatus()
                  .catchError((Object _) => (unlocked: false, hasIdentity: false)),
            );

            // Prefer the profile already paired with this exact Supabase user.
            // A deployment should not block a returning user on a fresh profile
            // request when the access gate will immediately revalidate status.
            final storedProfile = await AuthSessionStorage.getStoredProfile();
            if (!mounted || gen != _restoreGeneration) return;
            UserProfileModel? profile = storedProfile?.id == user.id
                ? storedProfile
                : null;
            if (profile == null) {
              profile = await _authRepository.getProfile(user.id);
              if (!mounted || gen != _restoreGeneration) return;
            }

            // Provision DB profile cleanly for brand-new Google OAuth users
            // (handling handle collisions so FK/RLS checks never block them).
            profile ??= await _ensureOAuthUserProfile(client, user);
            if (!mounted || gen != _restoreGeneration) return;

            final storedAffiliateProfile =
                await AuthSessionStorage.getStoredAffiliateProfile();
            if (!mounted || gen != _restoreGeneration) return;
            final affProfile = storedAffiliateProfile?.id == user.id
                ? storedAffiliateProfile
                : profile.role == UserRole.affiliate
                ? await _authRepository.getAffiliateProfile(user.id)
                : null;
            if (!mounted || gen != _restoreGeneration) return;

            // Synchronize process-wide services
            SupabaseAuthBackendService.instance.setCurrentProfile(
              profile,
              affiliateProfile: affProfile,
            );
            AuthBackendService.instance.setCurrentProfile(
              profile,
              affiliateProfile: affProfile,
            );

            // Update persistent session storage
            await AuthSessionStorage.saveSession(
              profile: profile,
              affiliateProfile: affProfile,
            );
            if (!mounted || gen != _restoreGeneration) return;

            final bool isAdminAccount = profile.role == UserRole.userAdmin;
            final String authProvider =
                (user.appMetadata['provider'] as String? ?? '').toLowerCase();
            final bool isGoogleOAuthUser = authProvider == 'google';
            if (!isAdminAccount && isGoogleOAuthUser) {
              final consentSummary = await LegalConsentRepositoryImpl.instance
                  .getConsentSummary(userId: signedInId);
              if (!mounted || gen != _restoreGeneration) return;
              _oauthTermsPreAccepted = consentSummary.hasActiveTerms;
              _oauthPrivacyPreAccepted = consentSummary.hasActivePrivacy;
              _requiresOAuthLegalOnboarding =
                  !consentSummary.hasVerifiedAdultDob ||
                  !consentSummary.hasActiveTerms ||
                  !consentSummary.hasActivePrivacy;
            } else {
              _oauthTermsPreAccepted = false;
              _oauthPrivacyPreAccepted = false;
              _requiresOAuthLegalOnboarding = false;
            }
            var workspaceRole = await AuthSessionStorage.workspaceRoleFor(
              profile,
              hasAffiliateAccess:
                  affProfile != null ||
                  profile.role == UserRole.affiliate ||
                  isAdminAccount,
            );
            final currentSubdomain = kIsWeb
                ? CustomerRoute.subdomainFromHost(Uri.base.host)
                : CustomerSubdomain.root;
            final String currentPath = kIsWeb
                ? Uri.base.path.toLowerCase()
                : '';
            final bool isExplicitTraderSubdomainEntry =
                currentSubdomain == CustomerSubdomain.app &&
                currentPath.isNotEmpty &&
                currentPath != '/' &&
                !currentPath.startsWith('/auth/') &&
                !currentPath.startsWith('/admin_') &&
                !currentPath.startsWith('/org_');
            if (isExplicitTraderSubdomainEntry ||
                (currentSubdomain == CustomerSubdomain.app &&
                    workspaceRole != UserRole.userAdmin)) {
              workspaceRole = UserRole.customer;
              unawaited(
                AuthSessionStorage.saveWorkspaceRole(
                  profile.id,
                  UserRole.customer,
                ),
              );
            } else if (currentSubdomain == CustomerSubdomain.affiliate &&
                (profile.role == UserRole.affiliate ||
                    isAdminAccount ||
                    affProfile != null) &&
                !currentPath.startsWith('/affiliate_application')) {
              workspaceRole = UserRole.affiliate;
            } else if (currentSubdomain == CustomerSubdomain.admin &&
                isAdminAccount) {
              workspaceRole = UserRole.userAdmin;
            }
            final lastDest = await AuthSessionStorage.getLastDestination();
            final bool onCommunityHost =
                currentSubdomain == CustomerSubdomain.community;
            if (onCommunityHost) {
              _initialAppDestination =
                  (lastDest != null && lastDest.startsWith('community'))
                  ? lastDest
                  : 'community_feed';
            } else if (lastDest != null && lastDest.isNotEmpty) {
              _initialAppDestination = lastDest;
            }
            if (!mounted || gen != _restoreGeneration) return;

            _authenticatedProfile = profile;
            _authenticatedAffProfile = affProfile;
            _authenticatedRole = workspaceRole;

            _resolveTo(AuthStage.authenticated);
            return;
          }
        }
      }

      // Demo sessions are local. Production restores via the auth SDK above.
      if (CustomerDataPolicy.allowDemo && !SupabaseConfig.isConfigured) {
        final storedProfile = await AuthSessionStorage.getStoredProfile();
        if (!mounted || gen != _restoreGeneration) return;
        if (storedProfile != null) {
          final affProfile =
              await AuthSessionStorage.getStoredAffiliateProfile();
          if (!mounted || gen != _restoreGeneration) return;

          SupabaseAuthBackendService.instance.setCurrentProfile(
            storedProfile,
            affiliateProfile: affProfile,
          );
          AuthBackendService.instance.setCurrentProfile(
            storedProfile,
            affiliateProfile: affProfile,
          );

          final workspaceRole = await AuthSessionStorage.workspaceRoleFor(
            storedProfile,
          );
          if (!mounted || gen != _restoreGeneration) return;
          final lastDest = await AuthSessionStorage.getLastDestination();
          if (!mounted || gen != _restoreGeneration) return;
          final bool onCommunityHost = Uri.base.host
              .trim()
              .toLowerCase()
              .startsWith('community.');
          if (onCommunityHost) {
            _initialAppDestination =
                (lastDest != null && lastDest.startsWith('community'))
                ? lastDest
                : 'community_feed';
          } else if (lastDest != null && lastDest.isNotEmpty) {
            _initialAppDestination = lastDest;
          }

          _authenticatedProfile = storedProfile;
          _authenticatedAffProfile = affProfile;
          _authenticatedRole = workspaceRole;

          _resolveTo(AuthStage.authenticated);
          return;
        }
      }

      // 3. No active or valid session found -> redirect to login (or onboarding on fresh install)
      final hasSeenOnboarding =
          await AuthSessionStorage.hasCompletedOnboarding();
      if (!mounted || gen != _restoreGeneration) return;
      final targetStage =
          widget.initialStage != AuthStage.splash &&
              widget.initialStage != AuthStage.authenticated
          ? widget.initialStage
          : hasSeenOnboarding
          ? AuthStage.login
          : AuthStage.onboarding;

      _resolveTo(targetStage);
    } catch (e) {
      debugPrint('[AuthWrapper] _restoreActiveSession caught error: $e');
      if (!mounted || gen != _restoreGeneration) return;
      _resolveTo(AuthStage.login);
    } finally {
      restoreTimeout.cancel();
      if (identical(_restoreTimeoutTimer, restoreTimeout)) {
        _restoreTimeoutTimer = null;
      }
      if (gen == _restoreGeneration) {
        _restoreInFlight = false;
        _restoringUserId = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant AuthWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialStage != widget.initialStage &&
        widget.initialStage != AuthStage.splash &&
        widget.initialStage != AuthStage.authenticated &&
        _sessionState.stage != AuthStage.authenticated &&
        !_isAuthLoading) {
      _sessionState = _sessionState.copyWith(stage: widget.initialStage);
    }
  }

  void _navigateToStage(AuthStage stage, {UserRole? role, String? email}) {
    final activeService = SupabaseAuthBackendService.instance;
    final profile = activeService.currentUserProfile;
    final bool hasLiveAuth =
        !SupabaseConfig.isConfigured ||
        SupabaseConfig.client?.auth.currentUser != null;
    final AuthStage safeStage =
        (stage == AuthStage.authenticated && !hasLiveAuth)
        ? AuthStage.login
        : stage;
    if (safeStage == AuthStage.authenticated && role != null) {
      final userId = profile?.id ?? _sessionState.userId;
      AuthSessionStorage.saveWorkspaceRole(userId, role);
      if (userId.isNotEmpty) unawaited(RevenueCatBilling.identify(userId));
    }
    setState(() {
      _sessionState = _sessionState.copyWith(
        stage: safeStage,
        role: role ?? _sessionState.role,
        email: email ?? _sessionState.email,
        userId: profile?.id,
        displayName: profile?.displayName,
        profile: profile,
        affiliateProfile: activeService.currentAffiliateProfile,
      );
    });
    widget.onRoleChanged?.call(_sessionState.role);
    widget.onStageChanged?.call(safeStage);
  }

  void _resetToLoggedOutState({UserRole? preservedRole}) {
    _restoreGeneration++;
    _restoreInFlight = false;
    _restoringUserId = null;
    _authenticatedProfile = null;
    _authenticatedAffProfile = null;
    _authenticatedRole = null;
    _requiresOAuthLegalOnboarding = false;
    _oauthTermsPreAccepted = false;
    _oauthPrivacyPreAccepted = false;
    _pendingResolvedStage = AuthStage.login;
    _initialAppDestination = 'community';
    SupabaseAuthBackendService.instance.setCurrentProfile(
      null,
      affiliateProfile: null,
    );
    AuthBackendService.instance.setCurrentProfile(null, affiliateProfile: null);
    final String? previousUserId = _sessionState.userId.isNotEmpty
        ? _sessionState.userId
        : null;
    AppSessionCleaner.clearSyncState();
    unawaited(
      AppSessionCleaner.clearAll(previousUserId: previousUserId),
    );
    CrossSubdomainState.removeFlag('ax_silent_nav');
    final nextRole =
        preservedRole ??
        (_sessionState.role == UserRole.userAdmin
            ? UserRole.userAdmin
            : UserRole.customer);
    if (!mounted) return;
    setState(() {
      _isAuthLoading = false;
      _splashCompleted = true;
      _sessionState = AuthSessionState(stage: AuthStage.login, role: nextRole);
    });
    widget.onRoleChanged?.call(nextRole);
    widget.onStageChanged?.call(AuthStage.login);
  }

  Future<void> _handleLogout() async {
    _restoreGeneration++;
    final String? previousUserId = _sessionState.userId.isNotEmpty
        ? _sessionState.userId
        : (SupabaseConfig.isConfigured
              ? SupabaseConfig.client?.auth.currentUser?.id
              : null);
    SupabaseAuthBackendService.instance.clearPendingSignupEncryption();
    await PrivateMessageService.clearLocalUnlockCache(userId: previousUserId);
    try {
      await _authRepository.signOut();
    } catch (e) {
      debugPrint('[AuthWrapper] signOut error: $e');
    }
    try {
      await RevenueCatBilling.clearIdentity();
    } catch (e) {
      debugPrint('[AuthWrapper] RevenueCat logout unavailable: $e');
    }
    await AuthSessionStorage.clearSession();
    _resetToLoggedOutState();
  }

  void _handleSwitchRole(UserRole newRole) {
    final profile = SupabaseAuthBackendService.instance.currentUserProfile;
    final id = profile?.id ?? _sessionState.userId;
    AuthSessionStorage.saveWorkspaceRole(id, newRole);
    setState(() {
      _sessionState = _sessionState.copyWith(role: newRole);
    });
    widget.onRoleChanged?.call(newRole);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.uiColors;

    // Keep the same brand splash visible until session restoration resolves.
    // Completing its animation never bypasses the pending authentication check.
    if (_isAuthLoading || _sessionState.stage == AuthStage.splash) {
      return ColoredBox(
        color: colors.background,
        child: SplashScreen(onFinish: _onSplashFinish),
      );
    }

    if (_sessionState.stage != AuthStage.authenticated ||
        !SupabaseConfig.isConfigured) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) finishWebStartup();
      });
    }

    if (_sessionState.stage == AuthStage.authenticated &&
        !SupabaseConfig.isConfigured &&
        !CustomerDataPolicy.allowDemo) {
      return const UiEmptyState(
        title: 'Customer service unavailable',
        message:
            'The server connection is not configured. Please try again after configuration is restored.',
      );
    }
    final activeProfile =
        _sessionState.profile ??
        SupabaseAuthBackendService.instance.currentUserProfile;

    final Widget stageWidget = KeyedSubtree(
      key: ValueKey<AuthStage>(_sessionState.stage),
      child: Builder(
        builder: (context) {
          switch (_sessionState.stage) {
            case AuthStage.splash:
              return const SizedBox.shrink();

            case AuthStage.onboarding:
              return AppBlurFade(
                child: GetStartedPage(
                  onGetStarted: (role) async {
                    AuthSessionStorage.markOnboardingCompleted();
                    final capacity = await _authRepository
                        .getSignupCapacityStatus();
                    if (!context.mounted) return;
                    if (!capacity.isOpen) {
                      UiToast.warning(
                        context,
                        title: 'Registration Capacity Reached',
                        message:
                            'Maximum capacity of ${AuthRepository.formatCapacityCount(capacity.cap)} users reached. Please sign in with an existing account.',
                      );
                      _navigateToStage(AuthStage.login, role: role);
                      return;
                    }
                    _navigateToStage(AuthStage.signup, role: role);
                  },
                  onSignIn: () {
                    AuthSessionStorage.markOnboardingCompleted();
                    _navigateToStage(AuthStage.login);
                  },
                  onViewFullPricing: () =>
                      _navigateToStage(AuthStage.subscription),
                ),
              );

            case AuthStage.login:
              return LoginPage(
                notice: widget.loginNotice,
                errorNotice: _oauthErrorNotice,
                initialRole: _sessionState.role,
                authRepository: _authRepository,
                onLoginSuccess: (role, email) async {
                  await AuthSessionStorage.markOnboardingCompleted();
                  final effectiveRole = (role == UserRole.userAdmin)
                      ? (AuthBackendService.instance.currentUserProfile?.role ==
                                    UserRole.userAdmin ||
                                SupabaseAuthBackendService
                                        .instance
                                        .currentUserProfile
                                        ?.role ==
                                    UserRole.userAdmin
                            ? UserRole.userAdmin
                            : UserRole.customer)
                      : role;
                  _navigateToStage(
                    AuthStage.authenticated,
                    role: effectiveRole,
                    email: email,
                  );
                },
                onRequiresVerification: (role, email) {
                  _navigateToStage(
                    AuthStage.signupVerification,
                    role: role,
                    email: email,
                  );
                },
                onNavigateToSignup: (role) {
                  _navigateToStage(AuthStage.signup, role: role);
                },
                onNavigateToForgotPassword: () {
                  _navigateToStage(AuthStage.forgotPassword);
                },
                onNavigateBack: () => _navigateToStage(AuthStage.onboarding),
              );

            case AuthStage.signup:
              return SignupPage(
                initialRole: _sessionState.role,
                authRepository: _authRepository,
                onSignupSuccess:
                    (role, email, {bool requiresVerification = false}) {
                      if (requiresVerification) {
                        _navigateToStage(
                          AuthStage.signupVerification,
                          role: role,
                          email: email,
                        );
                      } else {
                        _navigateToStage(
                          role == UserRole.affiliate
                              ? AuthStage.affiliateApplication
                              : AuthStage.subscription,
                          role: role,
                          email: email,
                        );
                      }
                    },
                onNavigateToLogin: (role) {
                  _navigateToStage(AuthStage.login, role: role);
                },
                onNavigateBack: () => _navigateToStage(AuthStage.onboarding),
              );

            case AuthStage.signupVerification:
              return OtpVerificationPage(
                identifier: _sessionState.email,
                purpose: OtpPurpose.signupVerification,
                repository: SupabaseAuthOtpRepository(),
                onVerified: (token) async {
                  await SupabaseAuthBackendService.instance
                      .completePendingSignupEncryption(_sessionState.email);
                  if (!mounted) return;
                  _navigateToStage(
                    _sessionState.role == UserRole.affiliate
                        ? AuthStage.affiliateApplication
                        : AuthStage.subscription,
                    role: _sessionState.role,
                    email: _sessionState.email,
                  );
                },
                onBack: () => _navigateToStage(
                  AuthStage.signup,
                  role: _sessionState.role,
                ),
              );

            case AuthStage.affiliateApplication:
              return AffiliateApplicationPage(
                userId: activeProfile?.id ?? _sessionState.userId,
                email: activeProfile?.email ?? _sessionState.email,
                displayName:
                    activeProfile?.displayName ?? _sessionState.displayName,
                onCancel: () => _navigateToStage(
                  AuthStage.subscription,
                  role: UserRole.customer,
                ),
                onDone: () => _navigateToStage(
                  AuthStage.subscription,
                  role: UserRole.customer,
                ),
              );

            case AuthStage.subscription:
              final bool hasAuthenticatedSession =
                  (!SupabaseConfig.isConfigured &&
                      (activeProfile != null ||
                          _sessionState.userId.isNotEmpty)) ||
                  SupabaseConfig.client?.auth.currentUser != null;
              return SubscriptionPricingPage(
                isPostSignup: hasAuthenticatedSession,
                onBack: () => _navigateToStage(AuthStage.onboarding),
                onRequireAuth: (plan, isAnnual) {
                  AuthSessionStorage.markOnboardingCompleted();
                  _navigateToStage(AuthStage.signup, role: UserRole.customer);
                },
                onContinue: () {
                  if (!hasAuthenticatedSession) {
                    AuthSessionStorage.markOnboardingCompleted();
                    _navigateToStage(AuthStage.signup, role: UserRole.customer);
                    return;
                  }
                  _navigateToStage(
                    AuthStage.authenticated,
                    role: _sessionState.role,
                    email: _sessionState.email,
                  );
                },
              );

            case AuthStage.forgotPassword:
              return ForgotPasswordPage(
                authRepository: _authRepository,
                onBackToLogin: () => _navigateToStage(AuthStage.login),
              );

            case AuthStage.authenticated:
              final String host = Uri.base.host.toLowerCase();
              final bool isAdminUser =
                  _sessionState.role == UserRole.userAdmin ||
                  activeProfile?.role == UserRole.userAdmin;
              final bool isAffiliateUser =
                  isAdminUser ||
                  _sessionState.role == UserRole.affiliate ||
                  activeProfile?.role == UserRole.affiliate ||
                  (_sessionState.affiliateProfile != null);
              final String requestedDest =
                  widget.initialDestination ?? _initialAppDestination;

              if ((host.startsWith('admin.') ||
                      requestedDest == 'admin_console' ||
                      requestedDest.startsWith('admin_')) &&
                  !isAdminUser) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) finishWebStartup();
                });
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: UiEmptyState(
                      icon: Icons.admin_panel_settings_outlined,
                      title: 'Administrator Access Required',
                      message:
                          'The Admin Console (admin.alphajournal.in) is restricted to verified institutional administrators. Please sign in with an authorized Admin account and Admin Key.',
                      action: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          UiButton(
                            label: 'Sign In as Admin',
                            variant: UiVariant.solid,
                            intent: UiIntent.primary,
                            onPressed: () {
                              _handleLogout();
                              setState(() {
                                _sessionState = _sessionState.copyWith(
                                  stage: AuthStage.login,
                                  role: UserRole.userAdmin,
                                );
                              });
                            },
                          ),
                          const SizedBox(width: 12),
                          UiButton(
                            label: 'Open Trader Workspace',
                            variant: UiVariant.outline,
                            onPressed: () {
                              widget.onDestinationChanged?.call('workspace');
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              final String safeInitialDestination =
                  (requestedDest.startsWith('affiliate_') &&
                      requestedDest != 'affiliate_application' &&
                      !isAffiliateUser)
                  ? 'affiliate_application'
                  : (host.startsWith('affiliate.') &&
                        requestedDest == 'affiliate_application' &&
                        isAffiliateUser &&
                        Uri.base.path == '/')
                  ? 'overview'
                  : requestedDest;

              if (_requiresOAuthLegalOnboarding &&
                  activeProfile != null &&
                  activeProfile.role != UserRole.userAdmin) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) finishWebStartup();
                });
                return OAuthLegalOnboardingPage(
                  userId: activeProfile.id,
                  email: activeProfile.email,
                  displayName: activeProfile.displayName,
                  initialTermsAccepted: _oauthTermsPreAccepted,
                  initialPrivacyAccepted: _oauthPrivacyPreAccepted,
                  onCompleted: () {
                    if (!mounted) return;
                    setState(() => _requiresOAuthLegalOnboarding = false);
                    widget.onRoleChanged?.call(_sessionState.role);
                    widget.onStageChanged?.call(AuthStage.authenticated);
                  },
                  onSignOut: _handleLogout,
                );
              }

              return AppScaffold(
                key: ValueKey(activeProfile?.id ?? _sessionState.userId),
                userRole: _sessionState.role,
                userId: activeProfile?.id ?? _sessionState.userId,
                userDisplayName:
                    activeProfile?.displayName ?? _sessionState.displayName,
                subscriptionTier: appTierFromId(
                  activeProfile?.subscriptionTier ?? '',
                ),
                userEmail: activeProfile?.email ?? _sessionState.email,
                initialDestination: safeInitialDestination,
                initialOpenRequest: widget.openRequest,
                profileHandle: widget.profileHandle,
                onDestinationChanged: widget.onDestinationChanged,
                onOpenRecord: widget.onOpenRecord,
                onLogout: _handleLogout,
                onRoleChanged: _handleSwitchRole,
                onReturnToAuth: () => _navigateToStage(AuthStage.login),
              );
          }
        },
      ),
    );

    final bool returnToLoginOnBack = switch (_sessionState.stage) {
      AuthStage.signup ||
      AuthStage.signupVerification ||
      AuthStage.forgotPassword ||
      AuthStage.subscription => true,
      _ => false,
    };

    return PopScope(
      canPop: !returnToLoginOnBack,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop && returnToLoginOnBack && mounted) {
          _navigateToStage(AuthStage.login);
        }
      },
      child: ColoredBox(
        color: colors.background,
        child: UiStaggeredPageTransition(child: stageWidget),
      ),
    );
  }
}
