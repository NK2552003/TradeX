import 'package:alphajournal/core/auth/app_session_cleaner.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/data/app_session.dart';
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/features/affiliate_program/data/affiliate_attribution.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/app_constants.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/network/request_throttler.dart';
import 'package:alphajournal/core/security/private_message_service.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/auth_email_policy.dart';
import 'package:alphajournal/features/auth/data/services/auth_session_storage.dart';
import 'package:alphajournal/features/auth/models/affiliate_profile_model.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';

class SupabaseAuthBackendService implements AuthRepository {
  SupabaseAuthBackendService._internal();
  static final SupabaseAuthBackendService instance =
      SupabaseAuthBackendService._internal();
  factory SupabaseAuthBackendService() => instance;

  static const String _publicProfileColumns =
      'id, handle, display_name, role, status, '
      'referral_code, bio, avatar_url, experience_level, '
      'trading_style, location, website, avg_hold_duration, primary_market, '
      'top_strategy, risk_mantra, public_stats, public_journals, '
      'subscription_tier, followers_count, '
      'following_count, posts_count, win_rate, verified, created_at, updated_at';

  static const String _profileColumns =
      '$_publicProfileColumns, notification_settings';

  static const String _affiliateProfileColumns =
      'id, affiliate_code, tier, commission_rate, total_referrals, '
      'active_referrals, total_earnings, unpaid_balance, paid_earnings, '
      'payout_method, payout_details, status, created_at, updated_at';

  static const Duration _capacityCacheTtl = Duration(seconds: 30);

  UserProfileModel? _currentUserProfile;
  AffiliateProfileModel? _currentAffiliateProfile;
  String? _pendingSignupEmail;
  String? _pendingSignupPassword;
  bool _passwordSignInPending = false;
  SignupCapacityStatus? _cachedCapacityStatus;
  DateTime? _capacityFetchedAt;
  Future<SignupCapacityStatus>? _inFlightCapacityCheck;

  bool get passwordSignInPending => _passwordSignInPending;

  /// Clears any ephemeral signup password cached in memory while awaiting OTP
  /// confirmation.
  void clearPendingSignupEncryption() {
    _pendingSignupEmail = null;
    _pendingSignupPassword = null;
  }

  /// Completes automatic E2EE identity setup immediately after signup OTP
  /// confirmation using the password the user just registered with.
  Future<void> completePendingSignupEncryption([String? email]) async {
    final pendingPassword = _pendingSignupPassword;
    final pendingEmail = _pendingSignupEmail;
    _pendingSignupEmail = null;
    _pendingSignupPassword = null;
    if (pendingPassword == null || pendingPassword.isEmpty) return;
    if (email != null &&
        pendingEmail != null &&
        email.trim().toLowerCase() != pendingEmail.trim().toLowerCase()) {
      return;
    }
    await PrivateMessageService.instance.trySilentUnlockWithPassword(
      pendingPassword,
    );
  }

  UserProfileModel? get currentUserProfile =>
      _currentUserProfile ??
      (_useDemoProfile ? AuthBackendService.instance.currentUserProfile : null);

  AffiliateProfileModel? get currentAffiliateProfile =>
      _currentAffiliateProfile ??
      (_useDemoProfile
          ? AuthBackendService.instance.currentAffiliateProfile
          : null);

  bool get _useDemoProfile =>
      CustomerDataPolicy.allowDemo && !SupabaseConfig.isConfigured;

  void setCurrentProfile(
    UserProfileModel? profile, {
    AffiliateProfileModel? affiliateProfile,
  }) {
    _currentUserProfile = profile;
    _currentAffiliateProfile = affiliateProfile;
  }

  /// Clears the in-memory cached response from `get_signup_capacity_status()`.
  @visibleForTesting
  void resetSignupCapacityCache() {
    _cachedCapacityStatus = null;
    _capacityFetchedAt = null;
    _inFlightCapacityCheck = null;
  }

  @override
  Future<int> getRegisteredUserCount() async {
    if (!SupabaseConfig.isConfigured) {
      return AuthBackendService.instance.getRegisteredUserCount();
    }
    // Never query `public.profiles` directly as `anon`; use
    // `getSignupCapacityStatus()` backed by `get_signup_capacity_status()`.
    return 0;
  }

  @override
  Future<SignupCapacityStatus> getSignupCapacityStatus({
    bool forceRefresh = false,
  }) async {
    if (!SupabaseConfig.isConfigured) {
      return AuthBackendService.instance.getSignupCapacityStatus(
        forceRefresh: forceRefresh,
      );
    }
    final client = SupabaseConfig.client;
    if (client == null) {
      return SignupCapacityStatus.open();
    }
    final cached = _cachedCapacityStatus;
    final fetchedAt = _capacityFetchedAt;
    if (!forceRefresh &&
        cached != null &&
        fetchedAt != null &&
        DateTime.now().difference(fetchedAt) < _capacityCacheTtl) {
      return cached;
    }
    final pending = _inFlightCapacityCheck;
    if (!forceRefresh && pending != null) {
      return pending;
    }
    final future = () async {
      try {
        final Object? raw = await client.rpc('get_signup_capacity_status');
        final parsed = SignupCapacityStatus.tryParse(raw);
        if (parsed != null) {
          _cachedCapacityStatus = parsed;
          _capacityFetchedAt = DateTime.now();
          return parsed;
        }
      } catch (e) {
        debugPrint(
          '[SupabaseAuthBackendService] get_signup_capacity_status RPC error: $e',
        );
      }
      return _cachedCapacityStatus ?? SignupCapacityStatus.open();
    }();
    _inFlightCapacityCheck = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCapacityCheck, future)) {
        _inFlightCapacityCheck = null;
      }
    }
  }

  @override
  Future<bool> isSignupOpen() async {
    final status = await getSignupCapacityStatus();
    return status.isOpen;
  }

  /// Resolves a user-friendly capacity error message for email signup or Google
  /// OAuth callbacks when Supabase Auth rejects a new account via the
  /// registration-cap trigger (`Database error saving new user` / `P0001`).
  Future<({String message, bool isCapacityError})> resolveSignupOrOAuthError(
    String? rawMessage, {
    String? errorCode,
    String fallbackMessage = 'Authentication failed. Please try again.',
    Future<SignupCapacityStatus> Function()? statusLoader,
  }) async {
    final String trimmed = (rawMessage ?? '').trim();
    if (AuthEmailPolicy.isGmailPolicyTriggerError(
      trimmed,
      errorCode: errorCode,
    )) {
      return (message: AuthEmailPolicy.gmailOnlyMessage, isCapacityError: false);
    }
    final String? immediate = AuthRepository.mapCapacityErrorMessage(
      rawMessage: trimmed,
      errorCode: errorCode,
    );
    if (immediate != null) {
      return (message: immediate, isCapacityError: true);
    }
    final String cleanCode = (errorCode ?? '').trim().toLowerCase();
    final bool shouldCheckCapacity =
        AuthRepository.isGenericNewUserDatabaseError(trimmed) ||
        (cleanCode == 'unexpected_failure' &&
            trimmed.toLowerCase().contains('new user'));
    if (shouldCheckCapacity) {
      final SignupCapacityStatus status = statusLoader != null
          ? await statusLoader()
          : await getSignupCapacityStatus(forceRefresh: true);
      final String? mapped = AuthRepository.mapCapacityErrorMessage(
        rawMessage: trimmed,
        errorCode: errorCode,
        status: status,
      );
      if (mapped != null) {
        return (message: mapped, isCapacityError: true);
      }
    }
    return (
      message: trimmed.isNotEmpty ? trimmed : fallbackMessage,
      isCapacityError: false,
    );
  }

  @override
  Future<AuthResult> signUp({
    required UserRole role,
    required String handle,
    required String email,
    required String password,
    bool acceptedTerms = false,
    bool acceptedPrivacyPolicy = false,
    String? termsVersion,
    String? privacyPolicyVersion,
    DateTime? dateOfBirth,
    String? referralCode,
    String? adminKey,
  }) async {
    // 1. Sanitize & Normalize Inputs
    final cleanHandle = handle.trim().startsWith('@')
        ? handle.trim()
        : '@${handle.trim()}';
    final cleanEmail = email.trim().toLowerCase();
    final rawHandle = cleanHandle.replaceAll('@', '').toLowerCase();

    // Admin identities are provisioned privately and can only sign in.
    if (role == UserRole.userAdmin) {
      return AuthResult.failure(
        'Administrator accounts are provisioned privately. Use Admin sign in.',
        errorCode: 'admin_signup_disabled',
      );
    }

    // 2. Input Validation Rules — strict @gmail.com-only policy runs BEFORE any
    //    network, OTP, or database write so non-Gmail addresses are blocked with
    //    zero outbound traffic and zero DB rows created.
    if (rawHandle.isEmpty || rawHandle.length < 3) {
      return AuthResult.failure(
        'Handler ID must be at least 3 characters long.',
      );
    }
    final AuthEmailValidationResult emailCheck = AuthEmailPolicy.validateGmail(
      cleanEmail,
    );
    if (!emailCheck.isValid) {
      return AuthResult.failure(
        emailCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage,
        errorCode: emailCheck.errorCode ?? AuthEmailPolicy.gmailOnlyErrorCode,
      );
    }
    if (password.length < 8) {
      return AuthResult.failure('Password must be at least 8 characters long.');
    }

    // DPDP Act, 2023 Section 6: explicit affirmative consent is mandatory.
    if (!acceptedTerms || !acceptedPrivacyPolicy) {
      return AuthResult.failure(
        'You must accept both the Terms of Service and Privacy Policy (DPDP Act, 2023 Notice) before creating an account.',
        errorCode: 'legal_consent_required',
      );
    }

    // DPDP Act, 2023 Section 9 & Indian Contract Act, 1872 Section 11: 18+ only
    if (dateOfBirth != null && !LegalConsentConstants.isAdult(dateOfBirth)) {
      return AuthResult.failure(
        'AlphaJournal is restricted to adults aged 18 or older under the DPDP Act, 2023 and Indian Contract Act, 1872.',
        errorCode: 'age_requirement_not_met',
      );
    }

    final resolvedTermsVersion =
        (termsVersion?.trim().isNotEmpty ?? false)
        ? termsVersion!.trim()
        : LegalConsentConstants.termsVersion;
    final resolvedPrivacyVersion =
        (privacyPolicyVersion?.trim().isNotEmpty ?? false)
        ? privacyPolicyVersion!.trim()
        : LegalConsentConstants.privacyVersion;
    final consentTimestamp = DateTime.now().toUtc();

    // 3. Enforce registration capacity limit via lightweight server RPC
    final capacity = await getSignupCapacityStatus();
    if (!capacity.isOpen) {
      return AuthResult.failure(
        AuthRepository.capacityReachedMessage(capacity.cap),
        errorCode: AuthRepository.signupCapacityErrorCode,
      );
    }

    // 4. Delegate to local mock service if Supabase is unconfigured
    if (!SupabaseConfig.isConfigured) {
      if (!CustomerDataPolicy.allowDemo) {
        return AuthResult.failure(
          'Authentication service is unavailable. Please try again later.',
        );
      }
      debugPrint(
        '[SupabaseAuthBackendService] Explicit preview/test mode: using local auth.',
      );
      return AuthBackendService.instance.signUp(
        role: role,
        handle: cleanHandle,
        email: cleanEmail,
        password: password,
        acceptedTerms: acceptedTerms,
        acceptedPrivacyPolicy: acceptedPrivacyPolicy,
        termsVersion: resolvedTermsVersion,
        privacyPolicyVersion: resolvedPrivacyVersion,
        dateOfBirth: dateOfBirth,
        referralCode: referralCode,
        adminKey: adminKey,
      );
    }

    final attribution = await AffiliateAttribution.load();
    final effectiveReferral = (referralCode?.trim().isNotEmpty ?? false)
        ? referralCode!.trim()
        : attribution?['code'] as String?;
    final client = SupabaseConfig.client!;

    const String throttleKey = 'auth:signup';
    final ThrottleDecision throttleDecision = ActionThrottleGuard.shared.check(
      throttleKey,
      maxRequests: 4,
      window: const Duration(minutes: 2),
      minInterval: const Duration(seconds: 3),
    );
    if (!throttleDecision.allowed) {
      return AuthResult.failure(
        throttleDecision.formatMessage('creating an account'),
        errorCode: 'rate_limited',
      );
    }

    // 4b. Pre-flight server eligibility check (when deployed): rejects
    //     disallowed domains, canonical dot-duplicates, or rate-limited
    //     attempts BEFORE Supabase dispatches any signup email or creates a row.
    final AuthResult? preflightFailure = await _checkGmailSignupEligibility(
      client,
      cleanEmail,
    );
    if (preflightFailure != null) {
      return preflightFailure;
    }

    try {
      // 5. Perform Real Supabase Auth SignUp with User Metadata (including DPDP consent proof)
      final authResponse = await ActionThrottleGuard.shared.run(
        throttleKey,
        () => client.auth.signUp(
          email: cleanEmail,
          password: password,
          emailRedirectTo: kIsWeb
              ? Uri.base.origin
              : AppConstants.nativeAuthCallbackUrl,
          data: {
            'handle': cleanHandle,
            'role': UserRole.customer.id,
            'affiliate_application_requested': role == UserRole.affiliate,
            'display_name': cleanHandle.replaceAll('@', ''),
            'referred_by_code': effectiveReferral,
            'utm_campaign': attribution?['campaign'],
            'terms_accepted_at': consentTimestamp.toIso8601String(),
            'terms_version': resolvedTermsVersion,
            'privacy_policy_accepted_at': consentTimestamp.toIso8601String(),
            'privacy_policy_version': resolvedPrivacyVersion,
            'legal_consent_framework': LegalConsentConstants.legalFramework,
            'legal_consent_source': 'signup',
            if (dateOfBirth != null)
              'date_of_birth': LegalConsentConstants.formatIsoDate(dateOfBirth),
          },
        ),
        maxRequests: 4,
        window: const Duration(minutes: 2),
        minInterval: const Duration(seconds: 3),
        actionLabel: 'creating an account',
        serverRateLimitCooldown: const Duration(seconds: 60),
      );

      final user = authResponse.user;
      if (user == null) {
        return AuthResult.failure(
          'Registration failed. Please check network connection and try again.',
        );
      }

      await AffiliateAttribution.clear();

      // Persist legal consent locally & to backend ledger (when session is active)
      await LegalConsentRepositoryImpl.instance.recordConsent(
        userId: user.id,
        termsVersion: resolvedTermsVersion,
        privacyVersion: resolvedPrivacyVersion,
        source: 'signup',
        acceptedAt: consentTimestamp,
        dateOfBirth: dateOfBirth,
      );

      final bool hasActiveSession = authResponse.session != null;

      // 6. Fetch automatically populated user profile from 'profiles' table.
      // When email verification is pending (session == null), the client is still
      // anon and must never select authenticated-only columns (e.g.
      // notification_settings) or attempt a direct profiles upsert.
      Map<String, dynamic>? profileData;
      try {
        profileData = await client
            .from('profiles')
            .select(hasActiveSession ? _profileColumns : _publicProfileColumns)
            .eq('id', user.id)
            .maybeSingle();
      } catch (e) {
        debugPrint(
          '[SupabaseAuthBackendService] Post-signup profile fetch skipped: $e',
        );
      }

      UserProfileModel userProfile;
      if (profileData != null) {
        userProfile = UserProfileModel.fromJson(profileData).copyWith(
          email: cleanEmail,
          termsAcceptedAt: consentTimestamp,
          termsVersion: resolvedTermsVersion,
          privacyPolicyAcceptedAt: consentTimestamp,
          privacyPolicyVersion: resolvedPrivacyVersion,
        );
      } else {
        userProfile = UserProfileModel(
          id: user.id,
          handle: cleanHandle,
          email: cleanEmail,
          displayName: cleanHandle.replaceAll('@', ''),
          role: role == UserRole.affiliate ? UserRole.customer : role,
          status: ProfileStatus.active,
          adminKey: adminKey?.trim(),
          referralCode:
              'REF-ALPHAJOURNAL-${user.id.substring(0, 4).toUpperCase()}',
          referredByCode: referralCode?.trim(),
          termsAcceptedAt: consentTimestamp,
          termsVersion: resolvedTermsVersion,
          privacyPolicyAcceptedAt: consentTimestamp,
          privacyPolicyVersion: resolvedPrivacyVersion,
          createdAt: DateTime.now(),
        );
        if (hasActiveSession) {
          try {
            await client.from('profiles').upsert(userProfile.toJson());
          } catch (e) {
            debugPrint('[SupabaseAuthBackendService] Profile upsert error: $e');
          }
        }
      }

      setCurrentProfile(userProfile);

      await AuthSessionStorage.saveSession(profile: userProfile);

      // Affiliate profile/commission records are created by the admin approval
      // endpoint, never by the public signup path.

      final bool requiresVerification =
          authResponse.session == null && user.emailConfirmedAt == null;

      if (requiresVerification) {
        _pendingSignupEmail = cleanEmail;
        _pendingSignupPassword = password;
      } else {
        clearPendingSignupEncryption();
        await PrivateMessageService.instance.trySilentUnlockWithPassword(
          password,
        );
      }

      return AuthResult.success(
        profile: userProfile,
        affiliateProfile: _currentAffiliateProfile,
        requiresEmailVerification: requiresVerification,
        message: role == UserRole.affiliate
            ? 'Trader account created. Complete the affiliate application for review.'
            : (requiresVerification
                  ? 'Verification code dispatched to your email.'
                  : 'Successfully registered account with Supabase authentication!'),
      );
    } on ThrottledRequestException catch (e) {
      return AuthResult.failure(e.message, errorCode: 'rate_limited');
    } on AuthException catch (e) {
      final Duration? rateLimit = ActionThrottleGuard.detectRateLimitDuration(
        e.message,
        fallback: const Duration(seconds: 60),
      );
      if (rateLimit != null) {
        ActionThrottleGuard.shared.recordServerRateLimit(
          throttleKey,
          retryAfter: rateLimit,
        );
        return AuthResult.failure(
          'Too many sign-up attempts. Please wait ${rateLimit.inSeconds}s before trying again.',
          errorCode: 'rate_limited',
        );
      }
      final resolved = await resolveSignupOrOAuthError(
        e.message,
        errorCode: e.code,
        fallbackMessage: 'Registration failed. Please try again.',
      );
      if (resolved.isCapacityError) {
        return AuthResult.failure(
          resolved.message,
          errorCode: AuthRepository.signupCapacityErrorCode,
        );
      }
      return AuthResult.failure(resolved.message, errorCode: e.code);
    } catch (e) {
      debugPrint(
        '[SupabaseAuthBackendService] SignUp Exception: $e. Falling back to local store.',
      );
      if (!CustomerDataPolicy.allowDemo) {
        return AuthResult.failure(
          'Authentication service is unavailable. Please try again later.',
        );
      }
      return AuthBackendService.instance.signUp(
        role: role,
        handle: cleanHandle,
        email: cleanEmail,
        password: password,
        acceptedTerms: acceptedTerms,
        acceptedPrivacyPolicy: acceptedPrivacyPolicy,
        termsVersion: resolvedTermsVersion,
        privacyPolicyVersion: resolvedPrivacyVersion,
        dateOfBirth: dateOfBirth,
        referralCode: referralCode,
        adminKey: adminKey,
      );
    }
  }

  @override
  Future<AuthResult> signIn({
    required UserRole role,
    required String emailOrHandle,
    required String password,
    String? adminKey,
  }) async {
    final cleanInput = emailOrHandle.trim();

    final AuthEmailValidationResult identifierCheck =
        AuthEmailPolicy.validateLoginIdentifier(cleanInput);
    if (!identifierCheck.isValid && role == UserRole.customer) {
      return AuthResult.failure(
        identifierCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage,
        errorCode: identifierCheck.errorCode,
      );
    }
    if (cleanInput.isEmpty) {
      return AuthResult.failure(
        'Enter your @gmail.com address or Handler ID (@handle).',
      );
    }
    if (password.isEmpty) {
      return AuthResult.failure('Please enter your password.');
    }

    if (role == UserRole.userAdmin) {
      final key = adminKey?.trim() ?? '';
      if (key.isEmpty) {
        return AuthResult.failure(
          'Master Admin Key is required for User Admin authorization.',
        );
      }
    }

    // Delegate to local mock service if Supabase is unconfigured
    if (!SupabaseConfig.isConfigured) {
      if (!CustomerDataPolicy.allowDemo) {
        return AuthResult.failure(
          'Authentication service is unavailable. Please try again later.',
        );
      }
      debugPrint(
        '[SupabaseAuthBackendService] Explicit preview/test mode: using local auth.',
      );
      return AuthBackendService.instance.signIn(
        role: role,
        emailOrHandle: cleanInput,
        password: password,
        adminKey: adminKey,
      );
    }

    final client = SupabaseConfig.client!;
    if (role == UserRole.userAdmin && (adminKey?.trim().isEmpty ?? true)) {
      return AuthResult.failure(
        'Admin Security Clearance Key is required for User Admin sign in.',
        errorCode: 'invalid_admin_key',
      );
    }
    final String signInThrottleKey =
        'auth:signin:${role.name}:${cleanInput.toLowerCase()}';
    final ThrottleDecision signInDecision = ActionThrottleGuard.shared.check(
      signInThrottleKey,
      maxRequests: 6,
      window: const Duration(minutes: 1),
      minInterval: const Duration(milliseconds: 1200),
    );
    if (!signInDecision.allowed) {
      return AuthResult.failure(
        signInDecision.formatMessage('signing in'),
        errorCode: 'rate_limited',
      );
    }
    if (_passwordSignInPending) {
      return AuthResult.failure('Sign-in is already in progress.');
    }
    _passwordSignInPending = true;
    String? signedInUserId;
    var accepted = false;
    String targetEmail = cleanInput.toLowerCase();

    try {
      AuthResponse authResponse;

      // 1. Handle / username sign-in: authenticate server-side via the
      //    `auth-handle-signin` Edge Function so `profiles.email` is never
      //    exposed to unauthenticated callers.
      if (cleanInput.startsWith('@') || !cleanInput.contains('@')) {
        final rawHandle = cleanInput.replaceFirst(RegExp(r'^@+'), '').trim();
        final validHandle = RegExp(r'^[a-zA-Z0-9_.-]{2,39}$');
        if (!validHandle.hasMatch(rawHandle)) {
          return AuthResult.failure(
            'Enter a valid email address or @handle to sign in.',
          );
        }
        final formattedHandle = '@$rawHandle';
        AuthResponse? edgeAuth;
        var functionMissing = false;

        try {
          final fnRes = await client.functions.invoke(
            'auth-handle-signin',
            body: <String, dynamic>{
              'handle': formattedHandle,
              'password': password,
            },
          );
          final data = fnRes.data;
          if (data is Map) {
            final refreshToken = data['refresh_token']?.toString() ?? '';
            final accessToken = data['access_token']?.toString();
            if (refreshToken.isNotEmpty) {
              edgeAuth = await client.auth.setSession(
                refreshToken,
                accessToken: (accessToken != null && accessToken.isNotEmpty)
                    ? accessToken
                    : null,
              );
            }
          }
          if (edgeAuth == null) {
            return AuthResult.failure('Invalid login credentials.');
          }
        } on FunctionException catch (fe) {
          if (fe.status == 404) {
            functionMissing = true;
          } else {
            final details = fe.details;
            final errCode = details is Map
                ? (details['error_code']?.toString() ?? '')
                : '';
            final errMsg = details is Map
                ? (details['error']?.toString() ?? '')
                : '';
            if (errCode == 'email_not_confirmed') {
              return AuthResult.failure(
                errMsg.isNotEmpty
                    ? errMsg
                    : 'Please verify your email address before signing in.',
                errorCode: 'email_not_confirmed',
              );
            }
            return AuthResult.failure(
              errMsg.isNotEmpty ? errMsg : 'Invalid login credentials.',
            );
          }
        }

        if (edgeAuth != null) {
          authResponse = edgeAuth;
          targetEmail = authResponse.user?.email ?? targetEmail;
        } else if (functionMissing) {
          // Compatibility path ONLY when `auth-handle-signin` has not yet been
          // deployed to the target Supabase project. On hardened databases where
          // `profiles.email` is revoked from anon, Postgres rejects this query
          // and the catch block directs the user to email sign-in.
          try {
            var profileRes = await client
                .from('profiles')
                .select('email')
                .ilike('handle', formattedHandle)
                .maybeSingle();
            profileRes ??= await client
                .from('profiles')
                .select('email')
                .ilike('handle', rawHandle)
                .maybeSingle();
            final resolvedEmail = profileRes?['email']?.toString().trim() ?? '';
            if (resolvedEmail.isEmpty) {
              return AuthResult.failure('Invalid login credentials.');
            }
            targetEmail = resolvedEmail.toLowerCase();
            authResponse = await client.auth.signInWithPassword(
              email: targetEmail,
              password: password,
            );
          } on PostgrestException {
            return AuthResult.failure(
              'Handle sign-in requires the auth-handle-signin service. Please sign in with your email address.',
            );
          }
        } else {
          return AuthResult.failure('Invalid login credentials.');
        }
      } else {
        // 2. Standard Email + Password SignIn — verify existing @gmail.com
        //    account via server RPC (when deployed) before attempting sign-in.
        final AuthResult? existingFailure =
            await _requireRegisteredGmailAccount(client, targetEmail);
        if (existingFailure != null) {
          return existingFailure;
        }
        authResponse = await ActionThrottleGuard.shared.run(
          signInThrottleKey,
          () => client.auth.signInWithPassword(
            email: targetEmail,
            password: password,
          ),
          maxRequests: 6,
          window: const Duration(minutes: 1),
          minInterval: const Duration(milliseconds: 1200),
          actionLabel: 'signing in',
          serverRateLimitCooldown: const Duration(seconds: 30),
        );
      }

      final user = authResponse.user;
      if (user == null) {
        return AuthResult.failure(
          'Authentication failed. Please verify credentials.',
        );
      }
      signedInUserId = user.id;

      // 3. Fetch User Profile from Postgres
      final profileData = await client
          .from('profiles')
          .select(_profileColumns)
          .eq('id', user.id)
          .maybeSingle();

      UserProfileModel userProfile;
      if (profileData != null) {
        userProfile = UserProfileModel.fromJson(<String, dynamic>{
          ...profileData,
          'email': user.email ?? targetEmail,
        });
      } else {
        userProfile = UserProfileModel(
          id: user.id,
          handle: (user.userMetadata?['handle'] as String?) ?? '@trader',
          email: user.email ?? targetEmail,
          displayName:
              (user.userMetadata?['display_name'] as String?) ?? 'Trader',
          role: UserRole.customer,
          status: ProfileStatus.active,
          createdAt: DateTime.now(),
        );
        try {
          await client.from('profiles').upsert(userProfile.toJson());
        } catch (e) {
          debugPrint(
            '[SupabaseAuthBackendService] SignIn profile upsert error: $e',
          );
        }
      }

      // 4. Validate Admin Role Requirement & Server-Side Clearance Key
      if (role == UserRole.userAdmin) {
        if (userProfile.role != UserRole.userAdmin) {
          return AuthResult.failure(
            'Access Denied: Account lacks User Admin security clearance.',
          );
        }
        final suppliedKey = adminKey?.trim() ?? '';
        bool clearanceVerified = false;
        if (suppliedKey.isNotEmpty) {
          try {
            final dynamic rpcResult = await client.rpc(
              'verify_my_admin_clearance',
              params: <String, dynamic>{'p_admin_key': suppliedKey},
            );
            clearanceVerified = rpcResult == true;
          } catch (_) {
            clearanceVerified = false;
          }
        }
        if (!clearanceVerified) {
          return AuthResult.failure(
            'Invalid Admin Security Clearance Key for this administrator account.',
            errorCode: 'invalid_admin_key',
          );
        }
      }

      if (role == UserRole.affiliate) {
        final application = await client
            .from('affiliate_applications')
            .select('status')
            .eq('user_id', user.id)
            .maybeSingle();
        final String status = application?['status'] as String? ?? '';
        final bool approved =
            userProfile.role == UserRole.affiliate ||
            status == 'approved' ||
            status == 'active';
        if (!approved) {
          return AuthResult.failure(
            status == 'pending' || status == 'pending_review'
                ? 'Your affiliate application is still awaiting administrator approval.'
                : 'Affiliate access requires an approved application. Sign in as Customer to apply.',
            errorCode: 'affiliate_not_approved',
          );
        }
      }

      // 5. Fetch Affiliate Profile if role is affiliate
      AffiliateProfileModel? affiliateProfile;
      if (role == UserRole.affiliate) {
        final affData = await client
            .from('affiliate_profiles')
            .select(_affiliateProfileColumns)
            .eq('id', user.id)
            .maybeSingle();

        if (affData != null) {
          affiliateProfile = AffiliateProfileModel.fromJson(affData);
        }
      }

      setCurrentProfile(userProfile, affiliateProfile: affiliateProfile);
      await AuthSessionStorage.saveSession(
        profile: userProfile,
        affiliateProfile: affiliateProfile,
      );

      clearPendingSignupEncryption();
      await PrivateMessageService.instance.trySilentUnlockWithPassword(
        password,
      );

      accepted = true;
      return AuthResult.success(
        profile: userProfile,
        affiliateProfile: affiliateProfile,
        workspaceRole: role,
        message: 'Successfully signed in with Supabase backend!',
      );
    } on ThrottledRequestException catch (e) {
      return AuthResult.failure(e.message, errorCode: 'rate_limited');
    } on AuthException catch (e) {
      final Duration? rateLimit = ActionThrottleGuard.detectRateLimitDuration(
        e.message,
        fallback: const Duration(seconds: 30),
      );
      if (rateLimit != null) {
        ActionThrottleGuard.shared.recordServerRateLimit(
          signInThrottleKey,
          retryAfter: rateLimit,
        );
        return AuthResult.failure(
          'Too many sign-in attempts. Please wait ${rateLimit.inSeconds}s before trying again.',
          errorCode: 'rate_limited',
        );
      }
      final String msg = e.message.toLowerCase();
      final bool isUnconfirmed =
          msg.contains('email not confirmed') ||
          e.code == 'email_not_confirmed';
      if (isUnconfirmed) {
        if (AuthEmailPolicy.isAllowedGmail(targetEmail)) {
          final String resendKey = 'auth:resend:$targetEmail';
          if (ActionThrottleGuard.shared
              .check(
                resendKey,
                maxRequests: 2,
                window: const Duration(minutes: 5),
                minInterval: const Duration(seconds: 45),
              )
              .allowed) {
            try {
              await ActionThrottleGuard.shared.run(
                resendKey,
                () => client.auth.resend(
                  type: OtpType.signup,
                  email: targetEmail,
                ),
                maxRequests: 2,
                window: const Duration(minutes: 5),
                minInterval: const Duration(seconds: 45),
                actionLabel: 'resending verification code',
              );
            } catch (_) {}
          }
        }
        return AuthResult.failure(
          'Email not confirmed. Please verify your @gmail.com address before signing in.',
          errorCode: 'email_not_confirmed',
        );
      }
      return AuthResult.failure(e.message, errorCode: e.code);
    } catch (_) {
      return AuthResult.failure(
        'Authentication service is unavailable. Please try again later.',
      );
    } finally {
      if (!accepted &&
          signedInUserId != null &&
          (client.auth.currentUser?.id == signedInUserId ||
              client.auth.currentSession != null)) {
        setCurrentProfile(null);
        ProfileSettingsRepositoryImpl.instance.clearCachedProfile();
        AppSession.instance.hasAuthoritativeTier = false;
        try {
          await client.auth.signOut();
        } catch (_) {
          // If global signOut fails over the network, guarantee the local
          // session and cross-subdomain cookies are purged immediately so a
          // rejected key can never leave the account signed in.
          try {
            await client.auth.signOut(scope: SignOutScope.local);
          } catch (_) {}
        }
        if (client.auth.currentSession != null) {
          try {
            await client.auth.signOut(scope: SignOutScope.local);
          } catch (_) {}
        }
        await PrivateMessageService.clearLocalUnlockCache(
          userId: signedInUserId,
        );
        await AuthSessionStorage.clearSession();
        await StaleCacheStore.clearAll();
        await AssetMarketRepository.shared.clearPaidCache();
      }
      _passwordSignInPending = false;
    }
  }

  @override
  Future<AuthResult> resetPassword(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    final AuthEmailValidationResult emailCheck = AuthEmailPolicy.validateGmail(
      cleanEmail,
    );
    if (!emailCheck.isValid) {
      return AuthResult.failure(
        emailCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage,
        errorCode: emailCheck.errorCode ?? AuthEmailPolicy.gmailOnlyErrorCode,
      );
    }

    if (!SupabaseConfig.isConfigured) {
      if (!CustomerDataPolicy.allowDemo) {
        return AuthResult.failure(
          'Authentication service is unavailable. Please try again later.',
        );
      }
      return AuthBackendService.instance.resetPassword(cleanEmail);
    }

    final client = SupabaseConfig.client!;
    final String resetKey = 'auth:reset:$cleanEmail';
    final ThrottleDecision decision = ActionThrottleGuard.shared.check(
      resetKey,
      maxRequests: 3,
      window: const Duration(minutes: 5),
      minInterval: const Duration(seconds: 30),
    );
    if (!decision.allowed) {
      return AuthResult.failure(
        decision.formatMessage('requesting a password reset'),
        errorCode: 'rate_limited',
      );
    }

    // Do not send reset emails for non-existent @gmail.com accounts.
    final AuthResult? existingFailure = await _requireRegisteredGmailAccount(
      client,
      cleanEmail,
    );
    if (existingFailure != null) {
      return existingFailure;
    }

    try {
      await ActionThrottleGuard.shared.run(
        resetKey,
        () => client.auth.resetPasswordForEmail(
          cleanEmail,
          redirectTo: kIsWeb
              ? '${Uri.base.origin}/auth/forgot-password'
              : AppConstants.nativePasswordResetCallbackUrl,
        ),
        maxRequests: 3,
        window: const Duration(minutes: 5),
        minInterval: const Duration(seconds: 30),
        actionLabel: 'requesting a password reset',
        serverRateLimitCooldown: const Duration(seconds: 60),
      );
      return AuthResult.success(
        profile:
            _currentUserProfile ??
            UserProfileModel(
              id: 'temp',
              handle: '@trader',
              email: cleanEmail,
              displayName: 'Trader',
              role: UserRole.customer,
              status: ProfileStatus.active,
              createdAt: DateTime.now(),
            ),
        message:
            'Password reset link has been dispatched via Supabase to $cleanEmail.',
      );
    } on ThrottledRequestException catch (e) {
      return AuthResult.failure(e.message, errorCode: 'rate_limited');
    } on AuthException catch (e) {
      final Duration? rateLimit = ActionThrottleGuard.detectRateLimitDuration(
        e.message,
        fallback: const Duration(seconds: 60),
      );
      if (rateLimit != null) {
        ActionThrottleGuard.shared.recordServerRateLimit(
          resetKey,
          retryAfter: rateLimit,
        );
        return AuthResult.failure(
          'Too many reset attempts. Please wait ${rateLimit.inSeconds}s before trying again.',
          errorCode: 'rate_limited',
        );
      }
      return AuthResult.failure(e.message, errorCode: e.code);
    } catch (_) {
      return AuthResult.failure(
        'Could not process password reset right now. Please try again later.',
      );
    }
  }

  Future<AuthResult?> _checkGmailSignupEligibility(
    SupabaseClient client,
    String email,
  ) async {
    try {
      final Object? raw = await client.rpc(
        'check_gmail_signup_eligibility',
        params: <String, dynamic>{'p_email': email},
      );
      if (raw is Map) {
        final bool allowed = raw['allowed'] == true;
        if (!allowed) {
          final String reason = raw['reason']?.toString().trim() ?? '';
          final String message = switch (reason) {
            'gmail_only_required' => AuthEmailPolicy.gmailOnlyMessage,
            'email_already_exists' => AuthEmailPolicy.alreadyRegisteredMessage,
            'signup_capacity_reached' =>
              AuthRepository.capacityReachedMessage(),
            'rate_limited' =>
              'Too many sign-up attempts. Please wait a minute and try again.',
            _ => AuthEmailPolicy.gmailOnlyMessage,
          };
          return AuthResult.failure(
            message,
            errorCode: reason.isNotEmpty
                ? reason
                : AuthEmailPolicy.gmailOnlyErrorCode,
          );
        }
      }
    } on PostgrestException catch (e) {
      // Gracefully fall through only when the migration RPC has not yet been
      // applied to the connected Supabase project; DB triggers still enforce.
      if (e.code != '42883' && e.code != 'PGRST202') {
        debugPrint(
          '[SupabaseAuthBackendService] check_gmail_signup_eligibility error: ${e.code}',
        );
      }
    } catch (_) {}
    return null;
  }

  Future<AuthResult?> _requireRegisteredGmailAccount(
    SupabaseClient client,
    String email,
  ) async {
    try {
      final Object? raw = await client.rpc(
        'check_registered_gmail_account',
        params: <String, dynamic>{'p_email': email},
      );
      if (raw is Map) {
        final String reason = raw['reason']?.toString().trim() ?? '';
        if (reason == 'rate_limited') {
          ActionThrottleGuard.shared.recordServerRateLimit(
            'auth:account_check:$email',
            retryAfter: const Duration(seconds: 30),
          );
          return AuthResult.failure(
            'Too many verification attempts. Please wait 30s and try again.',
            errorCode: 'rate_limited',
          );
        }
        if (reason == 'gmail_only_required') {
          return AuthResult.failure(
            AuthEmailPolicy.gmailOnlyMessage,
            errorCode: AuthEmailPolicy.gmailOnlyErrorCode,
          );
        }
        final bool exists = raw['exists'] == true;
        if (!exists) {
          return AuthResult.failure(
            AuthEmailPolicy.nonExistentAccountMessage,
            errorCode: AuthEmailPolicy.accountNotFoundErrorCode,
          );
        }
      }
    } on PostgrestException catch (e) {
      if (e.code != '42883' && e.code != 'PGRST202') {
        debugPrint(
          '[SupabaseAuthBackendService] check_registered_gmail_account error: ${e.code}',
        );
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<UserProfileModel?> getProfile(String userId) async {
    if (!SupabaseConfig.isConfigured) {
      return CustomerDataPolicy.allowDemo
          ? AuthBackendService.instance.getProfile(userId)
          : null;
    }
    try {
      final client = SupabaseConfig.client!;
      final cols = client.auth.currentSession != null
          ? _profileColumns
          : _publicProfileColumns;
      final res = await client
          .from('profiles')
          .select(cols)
          .eq('id', userId)
          .maybeSingle();
      if (res != null) {
        return UserProfileModel.fromJson(res);
      }
    } catch (_) {}
    return CustomerDataPolicy.allowDemo
        ? AuthBackendService.instance.getProfile(userId)
        : null;
  }

  @override
  Future<AffiliateProfileModel?> getAffiliateProfile(String affiliateId) async {
    if (!SupabaseConfig.isConfigured) {
      return CustomerDataPolicy.allowDemo
          ? AuthBackendService.instance.getAffiliateProfile(affiliateId)
          : null;
    }
    try {
      final res = await SupabaseConfig.client!
          .from('affiliate_profiles')
          .select(_affiliateProfileColumns)
          .eq('id', affiliateId)
          .maybeSingle();
      if (res != null) {
        return AffiliateProfileModel.fromJson(res);
      }
    } catch (_) {}
    return CustomerDataPolicy.allowDemo
        ? AuthBackendService.instance.getAffiliateProfile(affiliateId)
        : null;
  }

  @override
  Future<void> signOut() async {
    final String? previousUserId =
        _currentUserProfile?.id ??
        (SupabaseConfig.isConfigured
            ? SupabaseConfig.client?.auth.currentUser?.id
            : null);
    _currentUserProfile = null;
    _currentAffiliateProfile = null;
    await AppSessionCleaner.clearAll(previousUserId: previousUserId);
    await AuthSessionStorage.clearSession();

    if (SupabaseConfig.isConfigured) {
      try {
        await SupabaseConfig.client!.auth.signOut();
      } catch (_) {
        try {
          await SupabaseConfig.client!.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}
      }
    }

    await AuthBackendService.instance.signOut();
  }
}
