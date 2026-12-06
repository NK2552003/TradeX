import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/billing/revenuecat_billing.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/config/customer_quota_usage.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/data/app_session.dart';
import 'package:alphajournal/core/engagement/app_usage_tracker.dart';
import 'package:alphajournal/core/engagement/engagement_prompt_coordinator.dart';
import 'package:alphajournal/core/notifications/local_reminder_scheduler.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/core/notifications/push_service.dart';
import 'package:alphajournal/core/security/private_message_service.dart';
import 'package:alphajournal/core/utils/markdown_pdf_export.dart';
import 'package:alphajournal/features/admin_console/data/admin_console_repository.dart';
import 'package:alphajournal/features/calculators/ui/calculator_journal_draft.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/linking/entity_ticker_links_repository.dart';
import 'package:alphajournal/features/linking/link_graph_service.dart';
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/market_data/data/yahoo_finance_service.dart';
import 'package:alphajournal/features/notes/data/notes_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/privacy_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';
import 'package:alphajournal/features/strategies/data/strategies_repository.dart';
import 'package:alphajournal/features/watchlists/data/watchlist_alerts_repository.dart';
import 'package:alphajournal/features/workspace/data/workspace_post_service.dart';

/// Centralized sign-out and account-switch teardown helper.
///
/// Must be invoked on both explicit `signOut()` and passive
/// `AuthChangeEvent.signedOut` transitions so no singletons, Realtime channels,
/// E2EE caches, billing identities, push tokens, or unscoped local preferences
/// survive across accounts on a shared device.
class AppSessionCleaner {
  AppSessionCleaner._();

  static const List<String> _exactUserPrefKeys = <String>[
    'alphajournal_trading_extras_v1',
    'alphajournal_trading_core_v1',
    'alphajournal_ai_settings_v1',
    'alphajournal_calculator_logged_trades_v1',
    'community_search_history_v1',
    'alphajournal_demo_device_sessions_v1',
    'alphajournal_security_prefs_v1',
  ];

  static const List<String> _userPrefKeyPrefixes = <String>[
    'alphajournal.admin_console.',
    'alphajournal_ai_settings_v1:',
    'alphajournal_notification_prefs_v1:',
    'alphajournal_privacy_settings_v1:',
    'copilot.draft.',
    'market_intelligence_likes:',
  ];

  /// Performs all synchronous in-memory resets immediately (safe inside sync
  /// state callbacks such as `AuthWrapper._resetToSignedOutState`).
  static void clearSyncState() {
    ProfileSettingsRepositoryImpl.instance.clearCachedProfile();
    PrivacyRepositoryImpl.instance.clearCachedState();
    YahooFinanceService.instance.clearCache();
    AppLinkGraphService.instance.resetForSignOut();
    WorkspacePostService.instance.resetForSignOut();
    EntityTickerLinksRepository.instance.resetForSignOut();

    final journalRepo = JournalRepositoryScope.repository;
    if (journalRepo is JournalRepositoryImpl) {
      journalRepo.resetForSignOut();
    }
    final notesRepo = NotesRepositoryScope.repository;
    if (notesRepo is NotesRepositoryImpl) {
      notesRepo.resetForSignOut();
    }
    final strategiesRepo = StrategiesRepositoryScope.repository;
    if (strategiesRepo is StrategiesRepositoryImpl) {
      strategiesRepo.resetForSignOut();
    }

    AppSession.instance.resetForSignOut();
    NotificationRouter.instance.clearForSignOut();
    AppEngagementPromptCoordinator.instance.resetSession();
    WatchlistAlertsRepository.instance.resetForSignOut();
    CustomerQuotaUsage.invalidate();
  }

  /// Runs full synchronous + asynchronous teardown (caches, RevenueCat, E2EE
  /// unlock & peer keys, push token, Realtime channels, and unscoped prefs).
  static Future<void> clearAll({
    String? previousUserId,
    bool disablePush = true,
  }) async {
    clearSyncState();

    if (disablePush) {
      try {
        await PushService.instance.disable();
      } catch (_) {}
    }

    await Future.wait<void>(<Future<void>>[
      RevenueCatBilling.clearIdentity().catchError((Object _) {}),
      PrivateMessageService.clearLocalUnlockCache(
        userId: previousUserId,
      ).catchError((Object _) {}),
      StaleCacheStore.clearAll().catchError((Object _) {}),
      AssetMarketRepository.shared
          .clearPaidCache(actor: previousUserId)
          .catchError((Object _) {}),
      AdminConsoleRepository.instance.resetForSignOut().catchError((Object _) {}),
      CalculatorHistoryStore.instance.clearForSignOut().catchError((Object _) {}),
      AppUsageTracker.instance.resetForSignOut().catchError((Object _) {}),
      LocalReminderScheduler.instance
          .cancelAllForSignOut()
          .catchError((Object _) {}),
      MarkdownPdfExporter.purgeTempExports().catchError((Object _) {}),
      _clearUserPreferences().catchError((Object _) {}),
      if (SupabaseConfig.isConfigured && SupabaseConfig.client != null)
        SupabaseConfig.client!
            .removeAllChannels()
            .then<void>((_) {}, onError: (Object _) {}),
    ]);
  }

  static Future<void> _clearUserPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in _exactUserPrefKeys) {
      await prefs.remove(key);
    }
    final allKeys = prefs.getKeys().toList(growable: false);
    for (final key in allKeys) {
      if (_userPrefKeyPrefixes.any(key.startsWith)) {
        await prefs.remove(key);
      }
    }
  }
}
