import 'dart:math';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/features/affiliate_program/data/affiliate_application_repository.dart';
import 'package:alphajournal/features/affiliate_program/models/affiliate_application_model.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_email_policy.dart';
import 'package:alphajournal/features/auth/data/services/auth_session_storage.dart';
import 'package:alphajournal/features/auth/models/affiliate_profile_model.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';

/// Complete backend authentication service implementing AuthRepository.
class AuthBackendService implements AuthRepository {
  AuthBackendService._internal();
  static final AuthBackendService instance = AuthBackendService._internal();
  factory AuthBackendService() => instance;

  // In-memory mock database store simulating PostgreSQL database tables
  final Map<String, UserProfileModel> _profilesById = {};
  final Map<String, UserProfileModel> _profilesByEmail = {};
  final Map<String, UserProfileModel> _profilesByHandle = {};
  final Map<String, AffiliateProfileModel> _affiliatesById = {};
  final Map<String, String> _passwordsByEmail = {};

  UserProfileModel? _currentUserProfile;
  AffiliateProfileModel? _currentAffiliateProfile;

  UserProfileModel? get currentUserProfile => _currentUserProfile;
  AffiliateProfileModel? get currentAffiliateProfile =>
      _currentAffiliateProfile;

  void setCurrentProfile(
    UserProfileModel? profile, {
    AffiliateProfileModel? affiliateProfile,
  }) {
    _currentUserProfile = profile;
    _currentAffiliateProfile = affiliateProfile;
    if (profile != null) {
      _profilesById[profile.id] = profile;
      _profilesByEmail[profile.email.toLowerCase()] = profile;
      _profilesByHandle[profile.handle.toLowerCase()] = profile;
    }
  }

  @override
  Future<int> getRegisteredUserCount() async {
    return _profilesById.values
        .where((p) => p.role != UserRole.userAdmin)
        .length;
  }

  @override
  Future<SignupCapacityStatus> getSignupCapacityStatus({
    bool forceRefresh = false,
  }) async {
    final count = await getRegisteredUserCount();
    return SignupCapacityStatus(
      isOpen: count < AuthRepository.maxRegisteredUsersCap,
      cap: AuthRepository.maxRegisteredUsersCap,
    );
  }

  @override
  Future<bool> isSignupOpen() async {
    final status = await getSignupCapacityStatus();
    return status.isOpen;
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
    final capacity = await getSignupCapacityStatus(forceRefresh: true);
    if (!capacity.isOpen) {
      return AuthResult.failure(
        AuthRepository.capacityReachedMessage(capacity.cap),
        errorCode: AuthRepository.signupCapacityErrorCode,
      );
    }
    // 1. Sanitize & Normalize Inputs
    final cleanHandle = handle.trim().startsWith('@')
        ? handle.trim()
        : '@${handle.trim()}';
    final cleanEmail = email.trim().toLowerCase();
    final rawHandle = cleanHandle.replaceAll('@', '').toLowerCase();

    // Admin identities are provisioned by the backend. Public registration is
    // intentionally unavailable even when a key is supplied.
    if (role == UserRole.userAdmin) {
      return AuthResult.failure(
        'Administrator accounts are provisioned privately. Use Admin sign in.',
        errorCode: 'admin_signup_disabled',
      );
    }

    // 2. Input Validation Rules — strict @gmail.com-only policy in production
    if (rawHandle.isEmpty || rawHandle.length < 3) {
      return AuthResult.failure(
        'Handler ID must be at least 3 characters long.',
      );
    }

    final AuthEmailValidationResult emailCheck = AuthEmailPolicy.validateGmail(
      cleanEmail,
    );
    if (!emailCheck.isValid) {
      final bool validDemoEmail =
          CustomerDataPolicy.allowDemo &&
          RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(cleanEmail);
      if (!validDemoEmail) {
        return AuthResult.failure(
          emailCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage,
          errorCode: emailCheck.errorCode ?? AuthEmailPolicy.gmailOnlyErrorCode,
        );
      }
    }
    if (password.length < 8) {
      return AuthResult.failure('Password must be at least 8 characters long.');
    }

    // 3. Uniqueness Check (exact + canonical dot-insensitive Gmail match)
    final String canonicalGmail = emailCheck.canonicalGmail ?? cleanEmail;
    final bool duplicateEmail =
        _profilesByEmail.containsKey(cleanEmail) ||
        _profilesByEmail.keys.any(
          (String existing) =>
              (AuthEmailPolicy.validateGmail(existing).canonicalGmail ??
                  existing) ==
              canonicalGmail,
        );
    if (duplicateEmail) {
      return AuthResult.failure(
        AuthEmailPolicy.alreadyRegisteredMessage,
        errorCode: AuthEmailPolicy.emailAlreadyExistsErrorCode,
      );
    }
    if (_profilesByHandle.containsKey(cleanHandle.toLowerCase())) {
      return AuthResult.failure(
        'This Handler ID is already taken by another trader.',
      );
    }

    if (!acceptedTerms || !acceptedPrivacyPolicy) {
      return AuthResult.failure(
        'You must accept both the Terms of Service and Privacy Policy (DPDP Act, 2023 Notice) before creating an account.',
        errorCode: 'legal_consent_required',
      );
    }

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

    // 5. Generate System Metadata & Referral Code
    final userId = 'usr_${Random().nextInt(899999) + 100000}';
    final generatedReferralCode =
        'REF-ALPHAJOURNAL-${Random().nextInt(8999) + 1000}';
    final displayName = _deriveDisplayName(cleanEmail, cleanHandle);

    // 6. Build User Profile
    final profile = UserProfileModel(
      id: userId,
      handle: cleanHandle,
      email: cleanEmail,
      displayName: displayName,
      // Affiliate applicants always retain a customer/trader base account.
      role: role == UserRole.affiliate ? UserRole.customer : role,
      status: ProfileStatus.active,
      adminKey: role == UserRole.userAdmin ? adminKey?.trim() : null,
      referralCode: generatedReferralCode,
      referredByCode: referralCode?.trim(),
      subscriptionTier: role == UserRole.userAdmin ? 'enterprise' : 'free',
      termsAcceptedAt: consentTimestamp,
      termsVersion: resolvedTermsVersion,
      privacyPolicyAcceptedAt: consentTimestamp,
      privacyPolicyVersion: resolvedPrivacyVersion,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    AffiliateProfileModel? affiliateProfile;

    // Affiliate metrics are created only after an administrator approves the
    // application. A signup request must never bootstrap active commissions.

    // 8. Persist to Mock Database Store
    _profilesById[userId] = profile;
    _profilesByEmail[cleanEmail] = profile;
    _profilesByHandle[cleanHandle.toLowerCase()] = profile;
    _passwordsByEmail[cleanEmail] = password;

    _currentUserProfile = profile;
    _currentAffiliateProfile = affiliateProfile;

    await LegalConsentRepositoryImpl.instance.recordConsent(
      userId: userId,
      termsVersion: resolvedTermsVersion,
      privacyVersion: resolvedPrivacyVersion,
      source: 'signup',
      acceptedAt: consentTimestamp,
      dateOfBirth: dateOfBirth,
    );

    await AuthSessionStorage.saveSession(
      profile: profile,
      affiliateProfile: affiliateProfile,
    );

    // Simulate network database latency
    await Future.delayed(const Duration(milliseconds: 650));

    return AuthResult.success(
      message: role == UserRole.affiliate
          ? 'Trader account created. Complete the affiliate application for review.'
          : 'Account successfully registered as ${role.label}',
      profile: profile,
      affiliateProfile: affiliateProfile,
    );
  }

  @override
  Future<AuthResult> signIn({
    required UserRole role,
    required String emailOrHandle,
    required String password,
    String? adminKey,
  }) async {
    final query = emailOrHandle.trim().toLowerCase();

    final AuthEmailValidationResult idCheck =
        AuthEmailPolicy.validateLoginIdentifier(emailOrHandle);
    if (!idCheck.isValid &&
        role == UserRole.customer &&
        !CustomerDataPolicy.allowDemo) {
      return AuthResult.failure(
        idCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage,
        errorCode: idCheck.errorCode,
      );
    }
    if (query.isEmpty) {
      return AuthResult.failure(
        'Enter your @gmail.com address or Handler ID (@handle).',
      );
    }
    if (password.isEmpty) {
      return AuthResult.failure('Please enter your password.');
    }

    // 1. Dual Lookup by Email or Handle
    UserProfileModel? profile;
    if (query.contains('@') && !query.startsWith('@')) {
      profile = _profilesByEmail[query];
    } else {
      final handleQuery = query.startsWith('@') ? query : '@$query';
      profile = _profilesByHandle[handleQuery];
    }

    // Fallback search across database mock if not found in cache map.
    // Never synthesize a fake Admin account with the caller's arbitrary key.
    profile ??= _profilesById.values.where(
      (p) =>
          p.email.toLowerCase() == query ||
          p.handle.toLowerCase() == query ||
          p.handle.toLowerCase() == '@$query',
    ).firstOrNull;
    if (profile == null) {
      if (role == UserRole.userAdmin) {
        return AuthResult.failure(
          'Access Denied: No authorized administrator account found for this identifier.',
          errorCode: 'invalid_admin_key',
        );
      }
      profile = UserProfileModel(
        id: 'usr_demo_active',
        handle: query.startsWith('@') ? query : '@$query',
        email: idCheck.isHandle ? '${query.replaceFirst('@', '')}@gmail.com' : query,
        displayName: _deriveDisplayName(query, query),
        role: role,
        subscriptionTier: 'free',
      );
    }

    // 2. Validate User Admin Security Clearance Key
    if (role == UserRole.userAdmin) {
      if (profile.role != UserRole.userAdmin) {
        return AuthResult.failure(
          'Access Denied: Account lacks User Admin security clearance.',
          errorCode: 'invalid_admin_key',
        );
      }
      final key = adminKey?.trim() ?? '';
      if (key.isEmpty) {
        return AuthResult.failure(
          'Admin Security Clearance Key is required to login as Admin.',
          errorCode: 'invalid_admin_key',
        );
      }
      final expectedKey = profile.adminKey?.trim() ?? '';
      if (expectedKey.isEmpty || key != expectedKey) {
        return AuthResult.failure(
          'Invalid Admin Security Clearance Key for this administrator account.',
          errorCode: 'invalid_admin_key',
        );
      }
    }

    // 3. Affiliate access is additive and approval-gated. Legacy affiliate
    // profiles remain valid, while customer accounts need an approved app.
    AffiliateProfileModel? affiliateProfile;
    if (role == UserRole.affiliate) {
      final AffiliateApplicationModel? application =
          await AffiliateApplicationRepositoryImpl.instance.getForUser(
            profile.id,
          );
      final bool approved =
          profile.role == UserRole.affiliate ||
          application?.status == AffiliateApplicationStatus.approved;
      if (!approved) {
        return AuthResult.failure(
          application?.status == AffiliateApplicationStatus.pending
              ? 'Your affiliate application is still awaiting administrator approval.'
              : 'Affiliate access requires an approved application. Sign in as Customer to apply.',
          errorCode: 'affiliate_not_approved',
        );
      }
      affiliateProfile =
          _affiliatesById[profile.id] ??
          AffiliateProfileModel(
            id: profile.id,
            affiliateCode: profile.referralCode ?? 'REF-ALPHAJOURNAL-PARTNER',
            tier: 'silver',
            commissionRate: 0.18,
            totalReferrals: 14,
            activeReferrals: 12,
            totalEarnings: 700.00,
            unpaidBalance: 150.00,
            paidEarnings: 550.00,
            payoutMethod: 'bank_transfer',
            status: 'active',
          );
    }

    // role is the active workspace for this session; the stored base account
    // remains a customer/trader for approved affiliates.
    _currentUserProfile = profile.copyWith(role: role);
    _currentAffiliateProfile = affiliateProfile;

    await AuthSessionStorage.saveSession(
      profile: _currentUserProfile!,
      affiliateProfile: affiliateProfile,
    );

    await Future.delayed(const Duration(milliseconds: 550));

    return AuthResult.success(
      message: 'Authentication successful as ${role.label}',
      profile: _currentUserProfile!,
      affiliateProfile: affiliateProfile,
    );
  }

  @override
  Future<void> signOut() async {
    _currentUserProfile = null;
    _currentAffiliateProfile = null;
    await AuthSessionStorage.clearSession();
    await Future.delayed(const Duration(milliseconds: 200));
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
    final UserProfileModel? existing =
        _profilesByEmail[cleanEmail] ??
        _profilesById.values
            .where((p) => p.email.toLowerCase() == cleanEmail)
            .firstOrNull;
    if (existing == null) {
      return AuthResult.failure(
        AuthEmailPolicy.nonExistentAccountMessage,
        errorCode: AuthEmailPolicy.accountNotFoundErrorCode,
      );
    }
    await Future.delayed(const Duration(milliseconds: 400));
    return AuthResult.success(
      message: 'Password reset link sent to $cleanEmail',
      profile: existing,
    );
  }

  @override
  Future<UserProfileModel?> getProfile(String userId) async {
    return _profilesById[userId] ?? _currentUserProfile;
  }

  @override
  Future<AffiliateProfileModel?> getAffiliateProfile(String affiliateId) async {
    return _affiliatesById[affiliateId] ?? _currentAffiliateProfile;
  }

  String _deriveDisplayName(String email, String handle) {
    if (handle.isNotEmpty) {
      final clean = handle.replaceAll('@', '');
      return clean[0].toUpperCase() + clean.substring(1);
    }
    final prefix = email.split('@').first;
    return prefix[0].toUpperCase() + prefix.substring(1);
  }
}
