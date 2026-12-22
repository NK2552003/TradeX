import 'package:flutter/foundation.dart';

/// Result of validating an email or login identifier against AlphaJournal's
/// strict `@gmail.com`-only account policy.
@immutable
class AuthEmailValidationResult {
  const AuthEmailValidationResult({
    required this.isValid,
    this.normalizedValue = '',
    this.canonicalGmail,
    this.isHandle = false,
    this.errorMessage,
    this.errorCode,
  });

  final bool isValid;
  final String normalizedValue;

  /// Dot-stripped canonical `@gmail.com` address (e.g. `j.doe@gmail.com` ->
  /// `jdoe@gmail.com`) for duplicate prevention.
  final String? canonicalGmail;
  final bool isHandle;
  final String? errorMessage;
  final String? errorCode;
}

/// Canonical client + server-aligned email restriction policy for AlphaJournal.
///
/// Rules enforced across Sign-Up, Sign-In, Password Reset, OTP, and Google OAuth:
/// 1. Only real, valid `@gmail.com` addresses are accepted (all other domains,
///    disposable domains, and `+` sub-addressing aliases are blocked before any
///    network call or database entry is made).
/// 2. Login additionally allows an existing Handler ID (`@handle` or `handle`)
///    whose underlying account is verified server-side.
/// 3. Non-existent or ineligible accounts are rejected before dispatching OTPs
///    or inserting rows into `auth.users` / `public.profiles`.
class AuthEmailPolicy {
  AuthEmailPolicy._();

  static const String allowedDomain = 'gmail.com';
  static const String gmailOnlyErrorCode = 'gmail_only_required';
  static const String accountNotFoundErrorCode = 'account_not_found';
  static const String emailAlreadyExistsErrorCode = 'email_already_exists';

  static const String gmailOnlyMessage =
      'Only valid @gmail.com email addresses are allowed.';
  static const String nonExistentAccountMessage =
      'No registered @gmail.com account exists for this address. Nothing was sent.';
  static const String alreadyRegisteredMessage =
      'An account with this @gmail.com address already exists. Please sign in instead.';

  static final RegExp _gmailLocalPartStrict = RegExp(
    r'^[a-z0-9](?:[a-z0-9.]*[a-z0-9])?$',
  );
  static final RegExp _handlePattern = RegExp(r'^[a-zA-Z0-9_.-]{2,39}$');

  /// Validates a strict `@gmail.com` address per Google's Gmail local-part
  /// rules (6–30 characters, letters/digits/dots, no leading/trailing or
  /// consecutive dots, no `+` aliases, exact `@gmail.com` domain).
  static AuthEmailValidationResult validateGmail(String raw) {
    final String normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty) {
      return const AuthEmailValidationResult(
        isValid: false,
        errorMessage: 'Please enter your @gmail.com email address.',
        errorCode: gmailOnlyErrorCode,
      );
    }

    final int atIndex = normalized.indexOf('@');
    if (atIndex <= 0 || atIndex != normalized.lastIndexOf('@')) {
      return const AuthEmailValidationResult(
        isValid: false,
        errorMessage: gmailOnlyMessage,
        errorCode: gmailOnlyErrorCode,
      );
    }

    final String local = normalized.substring(0, atIndex);
    final String domain = normalized.substring(atIndex + 1);

    if (domain != allowedDomain) {
      return const AuthEmailValidationResult(
        isValid: false,
        errorMessage:
            'Only @gmail.com accounts are supported. Other email providers are disabled.',
        errorCode: gmailOnlyErrorCode,
      );
    }

    if (local.contains('+')) {
      return const AuthEmailValidationResult(
        isValid: false,
        errorMessage:
            'Gmail "+" aliases are not allowed. Enter your primary @gmail.com address.',
        errorCode: gmailOnlyErrorCode,
      );
    }

    if (local.length < 6 ||
        local.length > 30 ||
        local.contains('..') ||
        !_gmailLocalPartStrict.hasMatch(local)) {
      return const AuthEmailValidationResult(
        isValid: false,
        errorMessage:
            'Enter a valid existing @gmail.com address (6–30 letters, numbers, or single dots).',
        errorCode: gmailOnlyErrorCode,
      );
    }

    final String canonicalLocal = local.replaceAll('.', '');
    return AuthEmailValidationResult(
      isValid: true,
      normalizedValue: normalized,
      canonicalGmail: '$canonicalLocal@$allowedDomain',
    );
  }

  /// Validates a Sign-In identifier: either a valid `@handle`/`handle` OR a
  /// strict `@gmail.com` address. Any non-Gmail email (`foo@yahoo.com`, etc.)
  /// is rejected immediately so the Sign-In button stays disabled and zero
  /// requests are sent.
  static AuthEmailValidationResult validateLoginIdentifier(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const AuthEmailValidationResult(
        isValid: false,
        errorMessage: 'Enter your @gmail.com address or Handler ID (@handle).',
      );
    }

    // Leading '@' or no '@' anywhere => Handler ID sign-in.
    if (trimmed.startsWith('@') || !trimmed.contains('@')) {
      final String bare = trimmed.replaceFirst(RegExp(r'^@+'), '').trim();
      if (!_handlePattern.hasMatch(bare)) {
        return const AuthEmailValidationResult(
          isValid: false,
          errorMessage: 'Enter a valid @gmail.com email or @handle.',
        );
      }
      return AuthEmailValidationResult(
        isValid: true,
        normalizedValue: '@$bare',
        isHandle: true,
      );
    }

    // Contains '@' after the first character => must be a strict @gmail.com.
    return validateGmail(trimmed);
  }

  /// Returns true when [email] is a valid strict `@gmail.com` address.
  static bool isAllowedGmail(String? email) =>
      email != null && validateGmail(email).isValid;

  /// Returns true when [raw] looks like an email with a disallowed domain
  /// (useful for live inline warnings before the user submits).
  static bool hasDisallowedDomain(String raw) {
    final String trimmed = raw.trim().toLowerCase();
    final int atIndex = trimmed.indexOf('@');
    if (atIndex <= 0) return false;
    final String domain = trimmed.substring(atIndex + 1);
    if (domain.isEmpty) return false;
    return domain != allowedDomain && !allowedDomain.startsWith(domain);
  }

  /// Recognizes Postgres / Supabase Auth trigger rejections for non-Gmail
  /// addresses so callers always display the clean canonical message.
  static bool isGmailPolicyTriggerError(String? raw, {String? errorCode}) {
    final String code = (errorCode ?? '').trim().toLowerCase();
    if (code == gmailOnlyErrorCode) return true;
    if (raw == null || raw.isEmpty) return false;
    final String lower = raw.toLowerCase();
    return lower.contains(gmailOnlyErrorCode) ||
        lower.contains('only @gmail.com') ||
        lower.contains('only gmail');
  }
}
