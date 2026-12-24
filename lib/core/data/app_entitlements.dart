import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';

/// Paid capabilities that must be enforced before a feature is mounted.
///
/// Keeping this policy outside presentation code ensures navigation, deep
/// links, repositories, and plan copy all use the same tier boundary.
enum AppEntitlement {
  marketIntelligence(
    minimumTier: AppTier.premium,
    title: 'Market Intelligence',
    reason:
        'Full Market Intelligence is included with AlphaJournal Basic and Pro. Free includes only the limited market previews shown in Community.',
  ),
  messages(
    minimumTier: AppTier.premium,
    title: 'Messages',
    reason: 'Private Messages are included with AlphaJournal Basic and Pro.',
  ),
  advancedCalculators(
    minimumTier: AppTier.premium,
    title: 'Advanced calculators',
    reason:
        'Advanced trading, options, forex, and tax calculators are included with AlphaJournal Basic and Pro. Core calculators remain available on Free.',
  );

  const AppEntitlement({
    required this.minimumTier,
    required this.title,
    required this.reason,
  });

  final AppTier minimumTier;
  final String title;
  final String reason;

  bool allows(AppTier tier) => tier.index >= minimumTier.index;

  static AppEntitlement? forDestination(String destination) {
    if (destination == 'messages') return AppEntitlement.messages;
    if (destination == 'market' || destination.startsWith('market_')) {
      return AppEntitlement.marketIntelligence;
    }
    return null;
  }

  static const Set<String> advancedCalculatorIds = <String>{
    'margin',
    'pivot_points',
    'fibonacci',
    'options_pnl',
    'black_scholes',
    'currency',
    'pip_value',
    'turnover',
  };

  static bool calculatorAllowed(String calculatorId, AppTier tier) =>
      !advancedCalculatorIds.contains(calculatorId) ||
      AppEntitlement.advancedCalculators.allows(tier);
}

/// Shared policy enforcing automatic verified badge & paid tier removal once a
/// customer's subscription has remained unpaid for 7 days past its billing
/// expiry.
///
/// Mirrors the server-side PostgreSQL trigger/sweep in
/// `20261224150000_seven_day_badge_expiry_and_media_storage_rls.sql`
/// so stale cached profiles and live server rows stay strictly consistent.
abstract final class SubscriptionBadgePolicy {
  /// Grace window after subscription expiry before the verified badge and paid
  /// plan badge are automatically revoked for non-payment (7 days).
  static const Duration unpaidGracePeriod = Duration(days: 7);

  static const Set<String> _revokedStatuses = <String>{
    'revoked',
    'unpaid',
    'expired',
  };

  /// Returns `true` when a customer's paid badge should be treated as lapsed
  /// and removed. Role badges (`userAdmin`, `affiliate`) never expire from
  /// customer billing cycles.
  static bool isBadgeLapsed({
    required UserRole role,
    required AppTier tier,
    DateTime? subscriptionExpiresAt,
    DateTime? badgeRevokedAt,
    String? subscriptionStatus,
    DateTime? now,
  }) {
    if (role != UserRole.customer) return false;
    if (tier == AppTier.free) return true;
    if (badgeRevokedAt != null) return true;

    final DateTime effectiveNow = (now ?? DateTime.now()).toUtc();
    if (subscriptionExpiresAt != null) {
      final Duration elapsed = effectiveNow.difference(
        subscriptionExpiresAt.toUtc(),
      );
      if (elapsed >= unpaidGracePeriod) {
        return true;
      }
      return false;
    }

    final String normalizedStatus =
        subscriptionStatus?.toLowerCase().trim() ?? '';
    if (_revokedStatuses.contains(normalizedStatus)) {
      return true;
    }
    return false;
  }

  /// Resolves the effective plan tier after applying the 7-day unpaid
  /// subscription revocation policy.
  static AppTier resolveEffectiveTier({
    required UserRole role,
    required AppTier rawTier,
    DateTime? subscriptionExpiresAt,
    DateTime? badgeRevokedAt,
    String? subscriptionStatus,
    DateTime? now,
  }) {
    if (role != UserRole.customer) return rawTier;
    if (isBadgeLapsed(
      role: role,
      tier: rawTier,
      subscriptionExpiresAt: subscriptionExpiresAt,
      badgeRevokedAt: badgeRevokedAt,
      subscriptionStatus: subscriptionStatus,
      now: now,
    )) {
      return AppTier.free;
    }
    return rawTier;
  }

  /// Returns `true` iff the user's verified badge should currently be displayed.
  static bool isVerifiedBadgeActive({
    required UserRole role,
    required AppTier rawTier,
    DateTime? subscriptionExpiresAt,
    DateTime? badgeRevokedAt,
    String? subscriptionStatus,
    DateTime? now,
  }) {
    if (role != UserRole.customer) return true;
    return resolveEffectiveTier(
          role: role,
          rawTier: rawTier,
          subscriptionExpiresAt: subscriptionExpiresAt,
          badgeRevokedAt: badgeRevokedAt,
          subscriptionStatus: subscriptionStatus,
          now: now,
        ) !=
        AppTier.free;
  }
}
