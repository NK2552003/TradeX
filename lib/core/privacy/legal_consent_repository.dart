import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';

abstract class LegalConsentRepository {
  Future<LegalConsentSummary> getConsentSummary({String? userId});

  Future<LegalConsentSummary> recordConsent({
    String? userId,
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    String source = 'signup',
    DateTime? acceptedAt,
    DateTime? dateOfBirth,
  });

  Future<LegalConsentSummary> completeOAuthLegalOnboarding({
    required DateTime dateOfBirth,
    String? userId,
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    String source = 'oauth_signup',
  });

  Future<LegalConsentRevocationResult> revokeConsentAndDeleteAccount({
    required List<String> consentTypes,
    required String reason,
    String dataPurgeCondition = 'immediate_purge',
    bool exportBeforeDelete = false,
    String userRole = 'customer',
  });
}

class LegalConsentRepositoryImpl implements LegalConsentRepository {
  LegalConsentRepositoryImpl._();
  static final LegalConsentRepositoryImpl instance =
      LegalConsentRepositoryImpl._();
  factory LegalConsentRepositoryImpl() => instance;

  static const String _storageKeyPrefix = 'alphajournal_legal_consent_v1:';
  static const String _pendingOAuthConsentKey =
      'alphajournal_pending_oauth_legal_consent_v1';

  final Map<String, LegalConsentSummary> _memoryCache =
      <String, LegalConsentSummary>{};

  String _resolveUserId([String? explicitUserId]) {
    if (explicitUserId != null && explicitUserId.trim().isNotEmpty) {
      return explicitUserId.trim();
    }
    return SupabaseConfig.client?.auth.currentUser?.id ??
        SupabaseAuthBackendService.instance.currentUserProfile?.id ??
        '';
  }

  String _storageKeyFor(String userId) =>
      '$_storageKeyPrefix${userId.isEmpty ? 'local' : userId}';

  Future<void> _saveLocal(String userId, LegalConsentSummary summary) async {
    final key = _storageKeyFor(userId);
    _memoryCache[key] = summary;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(summary.toJson()));
    } catch (_) {}
  }

  Future<LegalConsentSummary?> _loadLocal(String userId) async {
    final key = _storageKeyFor(userId);
    if (_memoryCache.containsKey(key)) {
      return _memoryCache[key];
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final summary = LegalConsentSummary.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        _memoryCache[key] = summary;
        return summary;
      }
    } catch (_) {}
    return null;
  }

  /// Stores pending legal consent & DOB right before redirecting to OAuth signup
  /// so it can be persisted to the account once OAuth returns.
  Future<void> cachePendingOAuthConsent({
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    DateTime? dateOfBirth,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _pendingOAuthConsentKey,
        jsonEncode(<String, dynamic>{
          'terms_version': termsVersion,
          'privacy_version': privacyVersion,
          'accepted_at': DateTime.now().toUtc().toIso8601String(),
          if (dateOfBirth != null)
            'date_of_birth': LegalConsentConstants.formatIsoDate(dateOfBirth),
        }),
      );
    } catch (_) {}
  }

  /// Flushes any pending OAuth consent recorded before the OAuth redirect.
  Future<void> flushPendingOAuthConsentIfAny({String? userId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingOAuthConsentKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final termsVer =
            decoded['terms_version'] as String? ??
            LegalConsentConstants.termsVersion;
        final privacyVer =
            decoded['privacy_version'] as String? ??
            LegalConsentConstants.privacyVersion;
        final acceptedAt = DateTime.tryParse(
          decoded['accepted_at'] as String? ?? '',
        );
        final dobRaw = decoded['date_of_birth'] as String?;
        final dob = dobRaw != null
            ? LegalConsentConstants.parseDateOfBirth(dobRaw)
            : null;
        if (dob != null && LegalConsentConstants.isAdult(dob)) {
          await completeOAuthLegalOnboarding(
            dateOfBirth: dob,
            userId: userId,
            termsVersion: termsVer,
            privacyVersion: privacyVer,
            source: 'oauth_signup',
          );
        } else {
          await recordConsent(
            userId: userId,
            termsVersion: termsVer,
            privacyVersion: privacyVer,
            source: 'oauth_signup',
            acceptedAt: acceptedAt,
          );
        }
      }
      await prefs.remove(_pendingOAuthConsentKey);
    } catch (_) {}
  }

  @override
  Future<LegalConsentSummary> getConsentSummary({String? userId}) async {
    final targetUserId = _resolveUserId(userId);
    final local = await _loadLocal(targetUserId);

    if (SupabaseConfig.isConfigured && targetUserId.isNotEmpty) {
      final client = SupabaseConfig.client;
      if (client != null && client.auth.currentUser != null) {
        try {
          final rows = await client
              .from('user_legal_consents')
              .select(
                'id, consent_type, document_version, legal_framework, status, '
                'consent_source, accepted_at, revoked_at, revocation_reason, '
                'deletion_request_id, date_of_birth',
              )
              .eq('user_id', targetUserId)
              .order('created_at', ascending: false)
              .limit(20);

          LegalConsentItem? terms;
          LegalConsentItem? privacy;
          DateTime? remoteDob = local?.dateOfBirth;
          for (final dynamic row in (rows as List<dynamic>)) {
            if (row is! Map) continue;
            final map = Map<String, dynamic>.from(row);
            final rowDob = map['date_of_birth'] as String?;
            if (remoteDob == null && rowDob != null) {
              remoteDob = LegalConsentConstants.parseDateOfBirth(rowDob);
            }
            final item = LegalConsentItem.fromJson(map);
            if (item.consentType == LegalConsentConstants.termsConsentType &&
                terms == null) {
              terms = item;
            } else if (item.consentType ==
                    LegalConsentConstants.privacyConsentType &&
                privacy == null) {
              privacy = item;
            }
          }

          if (remoteDob == null) {
            try {
              final profileRow = await client
                  .from('profiles')
                  .select('date_of_birth')
                  .eq('id', targetUserId)
                  .maybeSingle();
              final profileDobRaw = profileRow?['date_of_birth']?.toString();
              if (profileDobRaw != null && profileDobRaw.isNotEmpty) {
                remoteDob = LegalConsentConstants.parseDateOfBirth(
                  profileDobRaw,
                );
              }
            } catch (_) {}
          }

          if (terms != null || privacy != null || remoteDob != null) {
            final remoteSummary = LegalConsentSummary(
              termsConsent: terms ?? local?.termsConsent,
              privacyConsent: privacy ?? local?.privacyConsent,
              dateOfBirth: remoteDob,
            );
            await _saveLocal(targetUserId, remoteSummary);
            return remoteSummary;
          }
        } catch (e) {
          debugPrint('[LegalConsentRepository] getConsentSummary remote fallback: $e');
        }

        // Fallback: check auth user metadata if table migration is not yet applied
        final meta = client.auth.currentUser?.userMetadata;
        if (meta != null && local == null) {
          final termsAt = DateTime.tryParse(
            meta['terms_accepted_at'] as String? ?? '',
          );
          final privacyAt = DateTime.tryParse(
            meta['privacy_policy_accepted_at'] as String? ?? '',
          );
          final dobMeta = meta['date_of_birth'] as String?;
          final parsedMetaDob = dobMeta != null
              ? LegalConsentConstants.parseDateOfBirth(dobMeta)
              : null;
          if (termsAt != null || privacyAt != null || parsedMetaDob != null) {
            final metaSummary = LegalConsentSummary(
              termsConsent: termsAt != null
                  ? LegalConsentItem(
                      consentType: LegalConsentConstants.termsConsentType,
                      documentVersion:
                          meta['terms_version'] as String? ??
                          LegalConsentConstants.termsVersion,
                      status: 'accepted',
                      acceptedAt: termsAt,
                    )
                  : null,
              privacyConsent: privacyAt != null
                  ? LegalConsentItem(
                      consentType: LegalConsentConstants.privacyConsentType,
                      documentVersion:
                          meta['privacy_policy_version'] as String? ??
                          LegalConsentConstants.privacyVersion,
                      status: 'accepted',
                      acceptedAt: privacyAt,
                    )
                  : null,
              dateOfBirth: parsedMetaDob,
            );
            await _saveLocal(targetUserId, metaSummary);
            return metaSummary;
          }
        }
      }
    }

    if (local != null) return local;

    // Fallback for existing active accounts created before DPDP consent ledger rollout
    final profile = SupabaseAuthBackendService.instance.currentUserProfile;
    if (profile != null && profile.createdAt != null) {
      final created = profile.createdAt!.toUtc();
      return LegalConsentSummary(
        termsConsent: LegalConsentItem(
          consentType: LegalConsentConstants.termsConsentType,
          documentVersion:
              profile.termsVersion ?? LegalConsentConstants.termsVersion,
          status: profile.legalConsentRevokedAt != null ? 'revoked' : 'accepted',
          acceptedAt: profile.termsAcceptedAt ?? created,
          revokedAt: profile.legalConsentRevokedAt,
          consentSource: 'account_creation',
        ),
        privacyConsent: LegalConsentItem(
          consentType: LegalConsentConstants.privacyConsentType,
          documentVersion:
              profile.privacyPolicyVersion ??
              LegalConsentConstants.privacyVersion,
          status: profile.legalConsentRevokedAt != null ? 'revoked' : 'accepted',
          acceptedAt: profile.privacyPolicyAcceptedAt ?? created,
          revokedAt: profile.legalConsentRevokedAt,
          consentSource: 'account_creation',
        ),
      );
    }

    return const LegalConsentSummary();
  }

  @override
  Future<LegalConsentSummary> recordConsent({
    String? userId,
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    String source = 'signup',
    DateTime? acceptedAt,
    DateTime? dateOfBirth,
  }) async {
    final targetUserId = _resolveUserId(userId);
    final now = (acceptedAt ?? DateTime.now()).toUtc();

    final summary = LegalConsentSummary(
      termsConsent: LegalConsentItem(
        consentType: LegalConsentConstants.termsConsentType,
        documentVersion: termsVersion,
        status: 'accepted',
        acceptedAt: now,
        consentSource: source,
      ),
      privacyConsent: LegalConsentItem(
        consentType: LegalConsentConstants.privacyConsentType,
        documentVersion: privacyVersion,
        status: 'accepted',
        acceptedAt: now,
        consentSource: source,
      ),
      dateOfBirth: dateOfBirth,
    );

    await _saveLocal(targetUserId, summary);

    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client;
      if (client != null && client.auth.currentUser != null) {
        try {
          if (dateOfBirth != null &&
              LegalConsentConstants.isAdult(dateOfBirth)) {
            await client.rpc(
              'complete_legal_onboarding',
              params: <String, dynamic>{
                'p_date_of_birth': LegalConsentConstants.formatIsoDate(
                  dateOfBirth,
                ),
                'p_terms_version': termsVersion,
                'p_privacy_version': privacyVersion,
                'p_source': source,
              },
            );
          } else {
            await client.rpc(
              'record_legal_consent',
              params: <String, dynamic>{
                'p_terms_version': termsVersion,
                'p_privacy_version': privacyVersion,
                'p_source': source,
              },
            );
          }
        } catch (e) {
          debugPrint('[LegalConsentRepository] record_legal_consent RPC note: $e');
        }
      }
    }

    return summary;
  }

  @override
  Future<LegalConsentSummary> completeOAuthLegalOnboarding({
    required DateTime dateOfBirth,
    String? userId,
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    String source = 'oauth_signup',
  }) async {
    if (!LegalConsentConstants.isAdult(dateOfBirth)) {
      throw StateError(
        'AlphaJournal is restricted to adults aged 18 or older under the DPDP Act, 2023 and Indian Contract Act, 1872.',
      );
    }
    return recordConsent(
      userId: userId,
      termsVersion: termsVersion,
      privacyVersion: privacyVersion,
      source: source,
      dateOfBirth: dateOfBirth,
    );
  }

  @override
  Future<LegalConsentRevocationResult> revokeConsentAndDeleteAccount({
    required List<String> consentTypes,
    required String reason,
    String dataPurgeCondition = 'immediate_purge',
    bool exportBeforeDelete = false,
    String userRole = 'customer',
  }) async {
    final normalizedTypes = consentTypes
        .where(
          (t) =>
              t == LegalConsentConstants.termsConsentType ||
              t == LegalConsentConstants.privacyConsentType,
        )
        .toSet()
        .toList();
    if (normalizedTypes.isEmpty) {
      throw ArgumentError(
        'At least one consent type (terms_of_service or privacy_policy) must be specified.',
      );
    }
    final cleanReason = reason.trim().isNotEmpty
        ? reason.trim()
        : 'User withdrew Privacy Policy / Terms of Service consent under DPDP Act, 2023';

    final targetUserId = _resolveUserId();
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;

    if (SupabaseConfig.isConfigured && client != null && user != null) {
      try {
        final dynamic rpcRes = await client.rpc(
          'revoke_legal_consent_and_delete_account',
          params: <String, dynamic>{
            'p_consent_types': normalizedTypes,
            'p_reason': cleanReason,
            'p_data_purge_condition': dataPurgeCondition,
            'p_export_before_delete': exportBeforeDelete,
          },
        );
        if (rpcRes is Map && rpcRes['deletion_request'] is Map) {
          final revokedAt =
              DateTime.tryParse(rpcRes['revoked_at'] as String? ?? '') ??
              DateTime.now().toUtc();
          final deletionRequest = AccountDeletionRequestModel.fromJson(
            Map<String, dynamic>.from(rpcRes['deletion_request'] as Map),
          );
          await _persistLocalRevocation(
            targetUserId,
            normalizedTypes,
            revokedAt,
            cleanReason,
            deletionRequest.id,
          );
          return LegalConsentRevocationResult(
            revokedAt: revokedAt,
            revokedConsents: normalizedTypes,
            deletionRequest: deletionRequest,
          );
        }
      } catch (e) {
        final msg = e.toString().toLowerCase();
        // If the new RPC is not yet deployed on the remote DB, fall back cleanly
        // to the existing canonical requestAccountDeletion RPC so deletion still works.
        if (!msg.contains('could not find the function') &&
            !msg.contains('pgrst202') &&
            !msg.contains('42883')) {
          rethrow;
        }
      }
    }

    // Local / fallback path: invoke canonical deletion request repository
    final deletionRequest = await ProfileSettingsRepositoryImpl.instance
        .requestAccountDeletion(
          reason: cleanReason,
          feedback:
              'DPDP Act, 2023 Section 6(4) consent withdrawal for: ${normalizedTypes.join(', ')}',
          dataPurgeCondition: dataPurgeCondition,
          purgeJournalsNotesStrategies: true,
          purgeCommunityMessages: true,
          purgeAiWorkspace: true,
          purgeAffiliateCampaigns: true,
          exportBeforeDelete: exportBeforeDelete,
          userRole: userRole,
        );

    final now = DateTime.now().toUtc();
    await _persistLocalRevocation(
      targetUserId,
      normalizedTypes,
      now,
      cleanReason,
      deletionRequest.id,
    );

    return LegalConsentRevocationResult(
      revokedAt: now,
      revokedConsents: normalizedTypes,
      deletionRequest: deletionRequest,
    );
  }

  Future<void> _persistLocalRevocation(
    String userId,
    List<String> revokedTypes,
    DateTime revokedAt,
    String reason,
    String deletionRequestId,
  ) async {
    final existing = await _loadLocal(userId);
    final revokeTerms = revokedTypes.contains(
      LegalConsentConstants.termsConsentType,
    );
    final revokePrivacy = revokedTypes.contains(
      LegalConsentConstants.privacyConsentType,
    );

    final nextTerms = revokeTerms
        ? (existing?.termsConsent ??
                  LegalConsentItem(
                    consentType: LegalConsentConstants.termsConsentType,
                    documentVersion: LegalConsentConstants.termsVersion,
                    status: 'revoked',
                    acceptedAt: revokedAt,
                  ))
              .copyWith(
                status: 'revoked',
                revokedAt: revokedAt,
                revocationReason: reason,
                deletionRequestId: deletionRequestId,
              )
        : existing?.termsConsent;

    final nextPrivacy = revokePrivacy
        ? (existing?.privacyConsent ??
                  LegalConsentItem(
                    consentType: LegalConsentConstants.privacyConsentType,
                    documentVersion: LegalConsentConstants.privacyVersion,
                    status: 'revoked',
                    acceptedAt: revokedAt,
                  ))
              .copyWith(
                status: 'revoked',
                revokedAt: revokedAt,
                revocationReason: reason,
                deletionRequestId: deletionRequestId,
              )
        : existing?.privacyConsent;

    await _saveLocal(
      userId,
      LegalConsentSummary(
        termsConsent: nextTerms,
        privacyConsent: nextPrivacy,
      ),
    );
  }

  @visibleForTesting
  void clearMemoryCache() {
    _memoryCache.clear();
  }
}
