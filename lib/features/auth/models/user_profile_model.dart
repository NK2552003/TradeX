import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/data/app_entitlements.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';

/// Account status state.
enum ProfileStatus { active, suspended, pendingApproval }

/// Data model representing a user profile in alphajournal platform.
class UserProfileModel {
  const UserProfileModel({
    required this.id,
    required this.handle,
    required this.email,
    required this.displayName,
    required this.role,
    this.status = ProfileStatus.active,
    this.adminKey,
    this.referralCode,
    this.referredByCode,
    this.bio,
    this.avatarUrl,
    this.experienceLevel,
    this.tradingStyle,
    this.location,
    this.website,
    this.avgHoldDuration,
    this.primaryMarket,
    this.topStrategy,
    this.riskMantra,
    this.publicStats = true,
    this.publicJournals = true,
    this.subscriptionTier = 'free',
    this.subscriptionExpiresAt,
    this.badgeRevokedAt,
    this.subscriptionStatus,
    this.followers = 0,
    this.following = 0,
    this.postsCount = 0,
    this.winRate,
    this.verified = false,
    this.termsAcceptedAt,
    this.termsVersion,
    this.privacyPolicyAcceptedAt,
    this.privacyPolicyVersion,
    this.legalConsentRevokedAt,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String handle;
  final String email;
  final String displayName;
  final UserRole role;
  final ProfileStatus status;
  final String? adminKey;
  final String? referralCode;
  final String? referredByCode;
  final String? bio;
  final String? avatarUrl;
  final String? experienceLevel;
  final String? tradingStyle;
  final String? location;
  final String? website;
  final String? avgHoldDuration;
  final String? primaryMarket;
  final String? topStrategy;
  final String? riskMantra;
  final bool publicStats;
  final bool publicJournals;
  final String subscriptionTier;
  final DateTime? subscriptionExpiresAt;
  final DateTime? badgeRevokedAt;
  final String? subscriptionStatus;
  final int followers;
  final int following;
  final int postsCount;
  final double? winRate;
  final bool verified;
  final DateTime? termsAcceptedAt;
  final String? termsVersion;
  final DateTime? privacyPolicyAcceptedAt;
  final String? privacyPolicyVersion;
  final DateTime? legalConsentRevokedAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Effective plan tier after enforcing the 7-day unpaid subscription badge
  /// revocation policy.
  AppTier get effectiveTier => SubscriptionBadgePolicy.resolveEffectiveTier(
    role: role,
    rawTier: AppTokens.parseTier(subscriptionTier),
    subscriptionExpiresAt: subscriptionExpiresAt,
    badgeRevokedAt: badgeRevokedAt,
    subscriptionStatus: subscriptionStatus,
  );

  /// Whether this profile's verified badge is currently active.
  bool get hasActiveVerifiedBadge =>
      SubscriptionBadgePolicy.isVerifiedBadgeActive(
        role: role,
        rawTier: AppTokens.parseTier(subscriptionTier),
        subscriptionExpiresAt: subscriptionExpiresAt,
        badgeRevokedAt: badgeRevokedAt,
        subscriptionStatus: subscriptionStatus,
      );

  factory UserProfileModel.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? notif =
        json['notification_settings'] is Map<String, dynamic>
        ? json['notification_settings'] as Map<String, dynamic>
        : (json['notification_settings'] is Map
              ? Map<String, dynamic>.from(json['notification_settings'] as Map)
              : null);
    final DateTime? parsedExpiresAt = json['subscription_expires_at'] != null
        ? DateTime.tryParse(json['subscription_expires_at'].toString())
        : null;
    final DateTime? parsedRevokedAt = json['badge_revoked_at'] != null
        ? DateTime.tryParse(json['badge_revoked_at'].toString())
        : null;
    final String? parsedSubStatus = json['subscription_status']?.toString();
    final UserRole parsedRole = UserRole.fromId(
      json['role'] as String? ?? 'customer',
    );
    final String parsedSubTier = json['subscription_tier'] as String? ?? 'free';
    final bool rawVerified = json['verified'] as bool? ?? false;
    final bool effectiveVerified =
        rawVerified &&
        !SubscriptionBadgePolicy.isBadgeLapsed(
          role: parsedRole,
          tier: AppTokens.parseTier(parsedSubTier),
          subscriptionExpiresAt: parsedExpiresAt,
          badgeRevokedAt: parsedRevokedAt,
          subscriptionStatus: parsedSubStatus,
        );
    return UserProfileModel(
      id: json['id'] as String,
      handle: json['handle'] as String,
      email: json['email'] as String? ?? '',
      displayName: json['display_name'] as String? ?? '',
      role: parsedRole,
      status: _statusFromString(json['status'] as String?),
      adminKey: json['admin_key'] as String?,
      referralCode: json['referral_code'] as String?,
      referredByCode: json['referred_by_code'] as String?,
      bio: json['bio'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      experienceLevel: json['experience_level'] as String?,
      tradingStyle: json['trading_style'] as String?,
      location: json['location'] as String?,
      website: json['website'] as String?,
      avgHoldDuration: json['avg_hold_duration'] as String?,
      primaryMarket: json['primary_market'] as String?,
      topStrategy: json['top_strategy'] as String?,
      riskMantra: json['risk_mantra'] as String?,
      publicStats:
          json['public_stats'] as bool? ??
          notif?['public_stats'] as bool? ??
          true,
      publicJournals:
          json['public_journals'] as bool? ??
          notif?['public_journals'] as bool? ??
          true,
      subscriptionTier: parsedSubTier,
      subscriptionExpiresAt: parsedExpiresAt,
      badgeRevokedAt: parsedRevokedAt,
      subscriptionStatus: parsedSubStatus,
      followers:
          (json['followers_count'] as num?)?.toInt() ??
          (json['followers'] as num?)?.toInt() ??
          0,
      following:
          (json['following_count'] as num?)?.toInt() ??
          (json['following'] as num?)?.toInt() ??
          0,
      postsCount: (json['posts_count'] as num?)?.toInt() ?? 0,
      winRate: (json['win_rate'] as num?)?.toDouble(),
      verified: effectiveVerified,
      termsAcceptedAt: json['terms_accepted_at'] != null
          ? DateTime.tryParse(json['terms_accepted_at'] as String)
          : null,
      termsVersion: json['terms_version'] as String?,
      privacyPolicyAcceptedAt: json['privacy_policy_accepted_at'] != null
          ? DateTime.tryParse(json['privacy_policy_accepted_at'] as String)
          : null,
      privacyPolicyVersion: json['privacy_policy_version'] as String?,
      legalConsentRevokedAt: json['legal_consent_revoked_at'] != null
          ? DateTime.tryParse(json['legal_consent_revoked_at'] as String)
          : null,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'] as String)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'handle': handle,
      'email': email,
      'display_name': displayName,
      'role': role.id,
      'status': status.name,
      'admin_key': adminKey,
      'referral_code': referralCode,
      'referred_by_code': referredByCode,
      'bio': bio,
      'avatar_url': avatarUrl,
      'experience_level': experienceLevel,
      'trading_style': tradingStyle,
      'location': location,
      'website': website,
      'avg_hold_duration': avgHoldDuration,
      'primary_market': primaryMarket,
      'top_strategy': topStrategy,
      'risk_mantra': riskMantra,
      'public_stats': publicStats,
      'public_journals': publicJournals,
      'subscription_tier': subscriptionTier,
      if (subscriptionExpiresAt != null)
        'subscription_expires_at':
            subscriptionExpiresAt!.toUtc().toIso8601String(),
      if (badgeRevokedAt != null)
        'badge_revoked_at': badgeRevokedAt!.toUtc().toIso8601String(),
      if (subscriptionStatus != null) 'subscription_status': subscriptionStatus,
      'followers_count': followers,
      'following_count': following,
      'posts_count': postsCount,
      'win_rate': winRate,
      'verified': verified,
      if (termsAcceptedAt != null)
        'terms_accepted_at': termsAcceptedAt!.toUtc().toIso8601String(),
      if (termsVersion != null) 'terms_version': termsVersion,
      if (privacyPolicyAcceptedAt != null)
        'privacy_policy_accepted_at':
            privacyPolicyAcceptedAt!.toUtc().toIso8601String(),
      if (privacyPolicyVersion != null)
        'privacy_policy_version': privacyPolicyVersion,
      if (legalConsentRevokedAt != null)
        'legal_consent_revoked_at':
            legalConsentRevokedAt!.toUtc().toIso8601String(),
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  UserProfileModel copyWith({
    String? id,
    String? handle,
    String? email,
    String? displayName,
    UserRole? role,
    ProfileStatus? status,
    String? adminKey,
    String? referralCode,
    String? referredByCode,
    String? bio,
    String? avatarUrl,
    String? experienceLevel,
    String? tradingStyle,
    String? location,
    String? website,
    String? avgHoldDuration,
    String? primaryMarket,
    String? topStrategy,
    String? riskMantra,
    bool? publicStats,
    bool? publicJournals,
    String? subscriptionTier,
    DateTime? subscriptionExpiresAt,
    DateTime? badgeRevokedAt,
    String? subscriptionStatus,
    int? followers,
    int? following,
    int? postsCount,
    double? winRate,
    bool? verified,
    DateTime? termsAcceptedAt,
    String? termsVersion,
    DateTime? privacyPolicyAcceptedAt,
    String? privacyPolicyVersion,
    DateTime? legalConsentRevokedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return UserProfileModel(
      id: id ?? this.id,
      handle: handle ?? this.handle,
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      role: role ?? this.role,
      status: status ?? this.status,
      adminKey: adminKey ?? this.adminKey,
      referralCode: referralCode ?? this.referralCode,
      referredByCode: referredByCode ?? this.referredByCode,
      bio: bio ?? this.bio,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      experienceLevel: experienceLevel ?? this.experienceLevel,
      tradingStyle: tradingStyle ?? this.tradingStyle,
      location: location ?? this.location,
      website: website ?? this.website,
      avgHoldDuration: avgHoldDuration ?? this.avgHoldDuration,
      primaryMarket: primaryMarket ?? this.primaryMarket,
      topStrategy: topStrategy ?? this.topStrategy,
      riskMantra: riskMantra ?? this.riskMantra,
      publicStats: publicStats ?? this.publicStats,
      publicJournals: publicJournals ?? this.publicJournals,
      subscriptionTier: subscriptionTier ?? this.subscriptionTier,
      subscriptionExpiresAt:
          subscriptionExpiresAt ?? this.subscriptionExpiresAt,
      badgeRevokedAt: badgeRevokedAt ?? this.badgeRevokedAt,
      subscriptionStatus: subscriptionStatus ?? this.subscriptionStatus,
      followers: followers ?? this.followers,
      following: following ?? this.following,
      postsCount: postsCount ?? this.postsCount,
      winRate: winRate ?? this.winRate,
      verified: verified ?? this.verified,
      termsAcceptedAt: termsAcceptedAt ?? this.termsAcceptedAt,
      termsVersion: termsVersion ?? this.termsVersion,
      privacyPolicyAcceptedAt:
          privacyPolicyAcceptedAt ?? this.privacyPolicyAcceptedAt,
      privacyPolicyVersion: privacyPolicyVersion ?? this.privacyPolicyVersion,
      legalConsentRevokedAt:
          legalConsentRevokedAt ?? this.legalConsentRevokedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static ProfileStatus _statusFromString(String? value) {
    switch (value) {
      case 'suspended':
        return ProfileStatus.suspended;
      case 'pending_approval':
        return ProfileStatus.pendingApproval;
      case 'active':
      default:
        return ProfileStatus.active;
    }
  }
}
