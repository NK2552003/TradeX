import 'package:flutter/foundation.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';

/// Canonical legal document versions and compliance identifiers for AlphaJournal.
abstract final class LegalConsentConstants {
  static const String termsConsentType = 'terms_of_service';
  static const String privacyConsentType = 'privacy_policy';

  static const String termsVersion = 'Rev 2026.2-INR (2026-11-21)';
  static const String privacyVersion = 'DPDP-2023-v2 (2026-11-22)';
  static const String legalFramework = 'DPDP_ACT_2023';
  static const String legalFrameworkLabel = 'DPDP Act, 2023 (India)';
  static const int minimumAgeYears = 18;

  /// Parses `DD/MM/YYYY`, `DD-MM-YYYY`, or `YYYY-MM-DD` strictly, rejecting
  /// impossible calendar dates (e.g. 31/02/2000) and dates before 1900.
  static DateTime? parseDateOfBirth(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    int? year;
    int? month;
    int? day;

    final isoMatch = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(
      trimmed,
    );
    if (isoMatch != null) {
      year = int.tryParse(isoMatch.group(1)!);
      month = int.tryParse(isoMatch.group(2)!);
      day = int.tryParse(isoMatch.group(3)!);
    } else {
      final dmyMatch = RegExp(
        r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$',
      ).firstMatch(trimmed);
      if (dmyMatch != null) {
        day = int.tryParse(dmyMatch.group(1)!);
        month = int.tryParse(dmyMatch.group(2)!);
        year = int.tryParse(dmyMatch.group(3)!);
      }
    }

    if (year == null || month == null || day == null) return null;
    if (year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }

    final parsed = DateTime.utc(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  /// Returns true when [dob] is at least 18 full calendar years before [now].
  static bool isAdult(DateTime dob, {DateTime? now}) {
    final reference = (now ?? DateTime.now()).toUtc();
    if (dob.year < 1900 || dob.isAfter(reference)) return false;
    int age = reference.year - dob.year;
    if (reference.month < dob.month ||
        (reference.month == dob.month && reference.day < dob.day)) {
      age--;
    }
    return age >= minimumAgeYears;
  }

  static String formatIsoDate(DateTime dob) {
    final y = dob.year.toString().padLeft(4, '0');
    final m = dob.month.toString().padLeft(2, '0');
    final d = dob.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String formatDisplayDate(DateTime dob) {
    final d = dob.day.toString().padLeft(2, '0');
    final m = dob.month.toString().padLeft(2, '0');
    final y = dob.year.toString().padLeft(4, '0');
    return '$d/$m/$y';
  }
}

/// Immutable record of a single legal agreement consent (Terms of Service or Privacy Policy).
@immutable
class LegalConsentItem {
  const LegalConsentItem({
    required this.consentType,
    required this.documentVersion,
    required this.status,
    required this.acceptedAt,
    this.id,
    this.revokedAt,
    this.revocationReason,
    this.deletionRequestId,
    this.legalFramework = LegalConsentConstants.legalFramework,
    this.consentSource = 'signup',
  });

  final String? id;

  /// `'terms_of_service'` | `'privacy_policy'`
  final String consentType;
  final String documentVersion;

  /// `'accepted'` | `'revoked'`
  final String status;
  final DateTime acceptedAt;
  final DateTime? revokedAt;
  final String? revocationReason;
  final String? deletionRequestId;
  final String legalFramework;
  final String consentSource;

  bool get isAccepted => status == 'accepted' && revokedAt == null;
  bool get isRevoked => status == 'revoked' || revokedAt != null;

  factory LegalConsentItem.fromJson(Map<String, dynamic> json) {
    return LegalConsentItem(
      id: json['id'] as String?,
      consentType:
          json['consent_type'] as String? ??
          LegalConsentConstants.privacyConsentType,
      documentVersion: json['document_version'] as String? ?? '',
      status: json['status'] as String? ?? 'accepted',
      acceptedAt:
          DateTime.tryParse(json['accepted_at'] as String? ?? '') ??
          DateTime.now().toUtc(),
      revokedAt: json['revoked_at'] != null
          ? DateTime.tryParse(json['revoked_at'] as String)
          : null,
      revocationReason: json['revocation_reason'] as String?,
      deletionRequestId: json['deletion_request_id'] as String?,
      legalFramework:
          json['legal_framework'] as String? ??
          LegalConsentConstants.legalFramework,
      consentSource: json['consent_source'] as String? ?? 'signup',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (id != null) 'id': id,
    'consent_type': consentType,
    'document_version': documentVersion,
    'status': status,
    'accepted_at': acceptedAt.toUtc().toIso8601String(),
    if (revokedAt != null) 'revoked_at': revokedAt!.toUtc().toIso8601String(),
    if (revocationReason != null) 'revocation_reason': revocationReason,
    if (deletionRequestId != null) 'deletion_request_id': deletionRequestId,
    'legal_framework': legalFramework,
    'consent_source': consentSource,
  };

  LegalConsentItem copyWith({
    String? id,
    String? consentType,
    String? documentVersion,
    String? status,
    DateTime? acceptedAt,
    DateTime? revokedAt,
    String? revocationReason,
    String? deletionRequestId,
    String? legalFramework,
    String? consentSource,
  }) {
    return LegalConsentItem(
      id: id ?? this.id,
      consentType: consentType ?? this.consentType,
      documentVersion: documentVersion ?? this.documentVersion,
      status: status ?? this.status,
      acceptedAt: acceptedAt ?? this.acceptedAt,
      revokedAt: revokedAt ?? this.revokedAt,
      revocationReason: revocationReason ?? this.revocationReason,
      deletionRequestId: deletionRequestId ?? this.deletionRequestId,
      legalFramework: legalFramework ?? this.legalFramework,
      consentSource: consentSource ?? this.consentSource,
    );
  }
}

/// Aggregated view of the user's Terms of Service and Privacy Policy acceptance state.
@immutable
class LegalConsentSummary {
  const LegalConsentSummary({
    this.termsConsent,
    this.privacyConsent,
    this.dateOfBirth,
  });

  final LegalConsentItem? termsConsent;
  final LegalConsentItem? privacyConsent;
  final DateTime? dateOfBirth;

  bool get hasActiveTerms => termsConsent?.isAccepted ?? false;
  bool get hasActivePrivacy => privacyConsent?.isAccepted ?? false;
  bool get hasVerifiedAdultDob =>
      dateOfBirth != null && LegalConsentConstants.isAdult(dateOfBirth!);
  bool get isRevoked =>
      (termsConsent?.isRevoked ?? false) ||
      (privacyConsent?.isRevoked ?? false);

  DateTime? get revokedAt =>
      privacyConsent?.revokedAt ?? termsConsent?.revokedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'terms_of_service': termsConsent?.toJson(),
    'privacy_policy': privacyConsent?.toJson(),
    if (dateOfBirth != null)
      'date_of_birth': LegalConsentConstants.formatIsoDate(dateOfBirth!),
  };

  factory LegalConsentSummary.fromJson(Map<String, dynamic> json) {
    final termsRaw = json['terms_of_service'];
    final privacyRaw = json['privacy_policy'];
    final dobRaw = json['date_of_birth'] as String?;
    return LegalConsentSummary(
      termsConsent: termsRaw is Map
          ? LegalConsentItem.fromJson(Map<String, dynamic>.from(termsRaw))
          : null,
      privacyConsent: privacyRaw is Map
          ? LegalConsentItem.fromJson(Map<String, dynamic>.from(privacyRaw))
          : null,
      dateOfBirth: dobRaw != null
          ? LegalConsentConstants.parseDateOfBirth(dobRaw)
          : null,
    );
  }
}

/// Result returned when a user revokes legal consent and triggers account deletion.
@immutable
class LegalConsentRevocationResult {
  const LegalConsentRevocationResult({
    required this.revokedAt,
    required this.revokedConsents,
    required this.deletionRequest,
  });

  final DateTime revokedAt;
  final List<String> revokedConsents;
  final AccountDeletionRequestModel deletionRequest;
}
