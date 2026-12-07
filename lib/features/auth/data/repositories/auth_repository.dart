import 'package:flutter/foundation.dart';

import 'package:alphajournal/features/auth/models/affiliate_profile_model.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';

/// Public registration capacity snapshot returned by
/// `public.get_signup_capacity_status()` (never exposes raw profile rows or
/// exact user counts).
@immutable
class SignupCapacityStatus {
  const SignupCapacityStatus({
    required this.isOpen,
    required this.cap,
  });

  final bool isOpen;
  final int cap;

  factory SignupCapacityStatus.open({
    int cap = AuthRepository.maxRegisteredUsersCap,
  }) => SignupCapacityStatus(isOpen: true, cap: cap);

  factory SignupCapacityStatus.closed({
    int cap = AuthRepository.maxRegisteredUsersCap,
  }) => SignupCapacityStatus(isOpen: false, cap: cap);

  static SignupCapacityStatus? tryParse(
    Object? raw, {
    int fallbackCap = AuthRepository.maxRegisteredUsersCap,
  }) {
    Map<dynamic, dynamic>? map;
    if (raw is Map) {
      map = raw;
    } else if (raw is List && raw.isNotEmpty && raw.first is Map) {
      map = raw.first as Map;
    }
    if (map == null) return null;
    final Object? rawOpen = map['is_open'];
    if (rawOpen is! bool) return null;
    final Object? rawCap = map['cap'];
    final int parsedCap = rawCap is num
        ? rawCap.toInt()
        : (int.tryParse(rawCap?.toString() ?? '') ?? fallbackCap);
    return SignupCapacityStatus(
      isOpen: rawOpen,
      cap: parsedCap > 0 ? parsedCap : fallbackCap,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SignupCapacityStatus &&
      other.isOpen == isOpen &&
      other.cap == cap;

  @override
  int get hashCode => Object.hash(isOpen, cap);
}

/// Authentication result object containing status, message, and profile payload.
class AuthResult {
  const AuthResult({
    required this.isSuccess,
    required this.message,
    this.profile,
    this.affiliateProfile,
    this.workspaceRole,
    this.errorCode,
    this.requiresEmailVerification = false,
  });

  final bool isSuccess;
  final String message;
  final UserProfileModel? profile;
  final AffiliateProfileModel? affiliateProfile;
  final UserRole? workspaceRole;
  final String? errorCode;
  final bool requiresEmailVerification;

  factory AuthResult.success({
    required String message,
    required UserProfileModel profile,
    AffiliateProfileModel? affiliateProfile,
    UserRole? workspaceRole,
    bool requiresEmailVerification = false,
  }) {
    return AuthResult(
      isSuccess: true,
      message: message,
      profile: profile,
      affiliateProfile: affiliateProfile,
      workspaceRole: workspaceRole,
      requiresEmailVerification: requiresEmailVerification,
    );
  }

  factory AuthResult.failure(String message, {String? errorCode}) {
    return AuthResult(isSuccess: false, message: message, errorCode: errorCode);
  }
}

/// Abstract AuthRepository defining backend interaction contract for authentication.
abstract class AuthRepository {
  /// Maximum number of non-admin user accounts permitted before new signups are
  /// automatically disabled to protect platform capacity.
  static const int maxRegisteredUsersCap = 1000;

  /// Canonical error code emitted when a signup or OAuth account-creation call
  /// is blocked by the platform registration cap.
  static const String signupCapacityErrorCode = 'signup_capacity_reached';

  /// Formats an integer cap with thousands separators (e.g. `1000` -> `1,000`).
  static String formatCapacityCount(int cap) {
    final String digits = cap.abs().toString();
    if (digits.length <= 3) return cap < 0 ? '-$digits' : digits;
    final StringBuffer buf = StringBuffer();
    if (cap < 0) buf.write('-');
    final int firstGroup = digits.length % 3;
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (i - firstGroup) % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return buf.toString();
  }

  /// Canonical user-facing notice displayed when new account registration is
  /// paused at the platform cap.
  static String capacityReachedMessage([int cap = maxRegisteredUsersCap]) =>
      'Platform capacity reached (${formatCapacityCount(cap)} users). '
      'New user registration is currently disabled. '
      'Existing users can still sign in.';

  /// Button label shown on the Signup screen while registration is closed.
  static String closedRegistrationButtonLabel([
    int cap = maxRegisteredUsersCap,
  ]) {
    final String formatted = formatCapacityCount(cap);
    return 'Registration Closed ($formatted/$formatted Full)';
  }

  /// Returns true when [raw] directly references the registration capacity cap
  /// raised by `public.enforce_user_registration_cap()` or client validation.
  static bool isExplicitCapacityErrorMessage(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    final String normalized = raw.toLowerCase();
    return normalized.contains('platform capacity reached') ||
        normalized.contains(signupCapacityErrorCode) ||
        normalized.contains('registration is currently disabled') ||
        normalized.contains('registration is currently closed') ||
        (normalized.contains('maximum capacity of') &&
            normalized.contains('users reached'));
  }

  /// Returns true when [raw] matches the generic Supabase Auth error emitted
  /// when a `BEFORE INSERT` trigger on `public.profiles` rejects a new user.
  static bool isGenericNewUserDatabaseError(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    final String normalized = raw.toLowerCase();
    return normalized.contains('database error saving new user') ||
        normalized.contains('error saving new user') ||
        normalized.contains('database error granting user');
  }

  /// Extracts a positive user cap number from a trigger exception string if
  /// present (e.g. `Platform capacity reached (1000 users)` -> `1000`).
  static int? _extractCapFromMessage(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final Match? match = RegExp(
      r'\(([0-9,]+)\s+users?\)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match == null) return null;
    final int? parsed = int.tryParse(match.group(1)!.replaceAll(',', ''));
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  /// Maps raw Supabase Auth / OAuth / Postgres trigger errors to the canonical
  /// registration-capacity message when applicable, or `null` otherwise.
  static String? mapCapacityErrorMessage({
    required String? rawMessage,
    String? errorCode,
    SignupCapacityStatus? status,
  }) {
    final String cleanCode = (errorCode ?? '').trim().toLowerCase();
    final int effectiveCap =
        status?.cap ??
        _extractCapFromMessage(rawMessage) ??
        maxRegisteredUsersCap;
    if (cleanCode == signupCapacityErrorCode ||
        isExplicitCapacityErrorMessage(rawMessage)) {
      return capacityReachedMessage(effectiveCap);
    }
    final bool genericDbFailure =
        isGenericNewUserDatabaseError(rawMessage) ||
        cleanCode == 'unexpected_failure' &&
            (rawMessage?.toLowerCase().contains('new user') ?? false);
    if (genericDbFailure && status != null && !status.isOpen) {
      return capacityReachedMessage(status.cap);
    }
    return null;
  }

  /// Returns the lightweight signup capacity status (`{ is_open, cap }`) via
  /// the server RPC when configured, without exposing raw profile rows.
  Future<SignupCapacityStatus> getSignupCapacityStatus({
    bool forceRefresh = false,
  }) async => SignupCapacityStatus(
    isOpen: await isSignupOpen(),
    cap: maxRegisteredUsersCap,
  );

  /// Returns true when total registered non-admin users is below
  /// [maxRegisteredUsersCap] and new user signups are open.
  Future<bool> isSignupOpen() async => true;

  /// Returns the current count of registered non-admin users (local/offline
  /// store only; remote Supabase queries must use [getSignupCapacityStatus]).
  Future<int> getRegisteredUserCount() async => 0;

  /// Register a new user with role, handler ID, email, password, explicit DPDP Act legal consents, and optional partner code or admin key.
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
  });

  /// Authenticate an existing user by email OR handle, password, and optional admin key.
  Future<AuthResult> signIn({
    required UserRole role,
    required String emailOrHandle,
    required String password,
    String? adminKey,
  });

  /// Sign out the current user session.
  Future<void> signOut();

  /// Trigger a password reset email for the given address.
  Future<AuthResult> resetPassword(String email);

  /// Fetch user profile details by ID.
  Future<UserProfileModel?> getProfile(String userId);

  /// Fetch affiliate metrics by profile ID.
  Future<AffiliateProfileModel?> getAffiliateProfile(String affiliateId);
}
