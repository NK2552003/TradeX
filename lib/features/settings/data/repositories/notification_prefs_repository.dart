import 'dart:async' show unawaited;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/engagement/app_usage_tracker.dart';
import 'package:alphajournal/core/notifications/local_reminder_scheduler.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/settings/models/notification_prefs_model.dart';

abstract class NotificationPrefsRepository {
  Future<NotificationPrefsModel> getPreferences();
  Future<NotificationPrefsModel> updatePreferences(
    NotificationPrefsModel prefs,
  );
}

class NotificationPrefsRepositoryImpl implements NotificationPrefsRepository {
  static final NotificationPrefsRepositoryImpl instance =
      NotificationPrefsRepositoryImpl._();

  NotificationPrefsRepositoryImpl._();

  factory NotificationPrefsRepositoryImpl() => instance;

  static const String _cacheKeyPrefix = 'alphajournal_notification_prefs_v1:';

  NotificationPrefsModel _prefs = NotificationPrefsModel.defaultPrefs();
  final ValueNotifier<NotificationPrefsModel> notifier =
      ValueNotifier<NotificationPrefsModel>(
        NotificationPrefsModel.defaultPrefs(),
      );

  NotificationPrefsModel get cachedPreferences => _prefs;

  String get _targetUserId =>
      SupabaseConfig.client?.auth.currentUser?.id ??
      SupabaseAuthBackendService.instance.currentUserProfile?.id ??
      '';

  String get _storageKey =>
      '$_cacheKeyPrefix${_targetUserId.isEmpty ? 'local' : _targetUserId}';

  Future<void> _saveLocalCache(NotificationPrefsModel prefs) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_storageKey, jsonEncode(prefs.toJson()));
    } catch (_) {}
  }

  Future<NotificationPrefsModel?> _loadLocalCache() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_storageKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return NotificationPrefsModel.fromJson(decoded);
      }
      if (decoded is Map) {
        return NotificationPrefsModel.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {}
    return null;
  }

  void _applyPrefs(NotificationPrefsModel prefs) {
    _prefs = prefs;
    notifier.value = prefs;
    unawaited(
      LocalReminderScheduler.instance
          .syncAll(
            LocalReminderConfig(
              preMarketEnabled: prefs.preMarketReminderEnabled,
              preMarketTime: prefs.preMarketReminderTime,
              postMarketEnabled: prefs.postMarketReminderEnabled,
              postMarketTime: prefs.postMarketReminderTime,
              weeklyReflectionEnabled: prefs.weeklyReflectionEnabled,
              streakSaverEnabled: prefs.streakSaverEnabled,
              disciplineNudgeEnabled: prefs.disciplineNudgeEnabled,
              experienceCheckinEnabled: prefs.experiencePromptsEnabled,
              skipMarketHolidays: prefs.skipMarketHolidays,
              currentStreakDays:
                  AppUsageTracker.instance.snapshot.currentStreakDays,
            ),
          )
          .catchError((Object _) {}),
    );
  }

  /// Toggles or extends 1-tap Desk Focus Mode (`focus_until`).
  Future<NotificationPrefsModel> setFocusMode(Duration? duration) {
    final next = duration == null
        ? _prefs.copyWith(clearFocusUntil: true)
        : _prefs.copyWith(focusUntil: DateTime.now().toUtc().add(duration));
    return updatePreferences(next);
  }

  static String? _subtypeFor(CommunityNotificationType type) => switch (type) {
    CommunityNotificationType.followerPost ||
    CommunityNotificationType.followerArticle ||
    CommunityNotificationType.followerPoll => 'follower_posts',
    CommunityNotificationType.followerSetup ||
    CommunityNotificationType.followerStrategy => 'follower_setups',
    CommunityNotificationType.followerNote ||
    CommunityNotificationType.followerJournal => 'follower_workspace',
    CommunityNotificationType.liveRoomStarted ||
    CommunityNotificationType.liveRoomReminder => 'live_rooms',
    CommunityNotificationType.follow ||
    CommunityNotificationType.followBack => 'follows',
    CommunityNotificationType.comment ||
    CommunityNotificationType.reply ||
    CommunityNotificationType.recordComment ||
    CommunityNotificationType.recordReply ||
    CommunityNotificationType.discussionReply ||
    CommunityNotificationType.discussionAcceptedAnswer ||
    CommunityNotificationType.discussionShared => 'comments',
    CommunityNotificationType.mention ||
    CommunityNotificationType.discussionMention => 'mentions',
    CommunityNotificationType.like ||
    CommunityNotificationType.repost ||
    CommunityNotificationType.recordLike => 'likes',
    CommunityNotificationType.message ||
    CommunityNotificationType.messageRequest => 'dm_messages',
    CommunityNotificationType.groupAdded => 'dm_groups',
    CommunityNotificationType.messageReaction => 'dm_reactions',
    CommunityNotificationType.priceAlert ||
    CommunityNotificationType.watchlistMover ||
    CommunityNotificationType.signal => 'price_alerts',
    CommunityNotificationType.tickerNews => 'market_news',
    CommunityNotificationType.marketBrief => 'market_brief',
    CommunityNotificationType.aiInsight => 'ai_insights',
    CommunityNotificationType.subscriptionUpdate ||
    CommunityNotificationType.subscriptionExpiringSoon ||
    CommunityNotificationType.subscriptionBadgeRevoked ||
    CommunityNotificationType.paymentFailed => 'billing',
    CommunityNotificationType.affiliateUpdate => 'affiliate',
    CommunityNotificationType.followerMilestone ||
    CommunityNotificationType.milestone ||
    CommunityNotificationType.reviewResolved => 'milestones',
    _ => null,
  };

  static bool _isFocusExempt(CommunityNotificationType type) => switch (type) {
    CommunityNotificationType.security ||
    CommunityNotificationType.priceAlert ||
    CommunityNotificationType.marginAlert ||
    CommunityNotificationType.subscriptionBadgeRevoked ||
    CommunityNotificationType.paymentFailed => true,
    _ => false,
  };

  /// Evaluates whether an incoming live notification banner should be surfaced
  /// according to granular subtype switches, Focus Mode, cadence, and Quiet
  /// Hours (mirroring `supabase/functions/push-dispatch/policy.ts`).
  bool shouldSurfaceInApp(CommunityNotificationType type, {DateTime? now}) {
    if (type == CommunityNotificationType.security ||
        type == CommunityNotificationType.system) {
      return true;
    }

    final clock = now ?? DateTime.now();
    if (_prefs.isFocusModeActive(clock) && !_isFocusExempt(type)) {
      return false;
    }

    if (_prefs.followingCadence == 'digest' && type.isFollowingAlert) {
      return false;
    }

    final category = switch (type) {
      CommunityNotificationType.tradeExecution ||
      CommunityNotificationType.marginAlert => 'trade',
      CommunityNotificationType.signal ||
      CommunityNotificationType.priceAlert ||
      CommunityNotificationType.watchlistMover ||
      CommunityNotificationType.marketBrief ||
      CommunityNotificationType.tickerNews => 'price_alert',
      CommunityNotificationType.message ||
      CommunityNotificationType.messageRequest ||
      CommunityNotificationType.messageReaction ||
      CommunityNotificationType.groupAdded => 'message',
      CommunityNotificationType.affiliateUpdate => 'affiliate',
      CommunityNotificationType.subscriptionUpdate ||
      CommunityNotificationType.subscriptionExpiringSoon ||
      CommunityNotificationType.subscriptionBadgeRevoked ||
      CommunityNotificationType.paymentFailed => 'system',
      CommunityNotificationType.security ||
      CommunityNotificationType.system => 'system',
      _ => 'community',
    };
    if (_prefs.pushByCategory[category] == false) {
      return false;
    }

    final subtype = _subtypeFor(type);
    if (subtype != null && _prefs.pushBySubtype[subtype] == false) {
      return false;
    }

    if (_prefs.quietHoursEnabled &&
        isWithinQuietHours(
          clock,
          start: _prefs.quietHoursStart,
          end: _prefs.quietHoursEnd,
        )) {
      return false;
    }

    return true;
  }

  static bool isWithinQuietHours(
    DateTime when, {
    required String? start,
    required String? end,
  }) {
    final startMin = _parseMinutes(start);
    final endMin = _parseMinutes(end);
    if (startMin == null || endMin == null || startMin == endMin) {
      return false;
    }
    final curMin = when.hour * 60 + when.minute;
    if (startMin < endMin) {
      return curMin >= startMin && curMin < endMin;
    }
    return curMin >= startMin || curMin < endMin;
  }

  static int? _parseMinutes(String? hhmm) {
    if (hhmm == null) return null;
    final parts = hhmm.trim().split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  static const String _syncThrottleKey = 'notification_prefs_sync';
  static const Duration _syncFreshWindow = Duration(minutes: 30);

  @override
  Future<NotificationPrefsModel> getPreferences() async {
    final localCached = await _loadLocalCache();
    if (localCached != null) {
      _applyPrefs(localCached);
    }
    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final targetUserId = _targetUserId;
        if (targetUserId.isEmpty) {
          return _prefs;
        }
        if (localCached != null &&
            await StaleCacheStore.isThrottleWindowActive(
              _syncThrottleKey,
              _syncFreshWindow,
              actor: targetUserId,
            )) {
          return _prefs;
        }

        final data = await client
            .from('trader_preferences')
            .select('notification_settings')
            .eq('user_id', targetUserId)
            .maybeSingle();

        unawaited(
          StaleCacheStore.markThrottleWindow(
            _syncThrottleKey,
            actor: targetUserId,
          ),
        );
        if (data != null && data['notification_settings'] != null) {
          final settingsMap =
              data['notification_settings'] as Map<String, dynamic>;
          if (settingsMap.isNotEmpty) {
            final parsed = NotificationPrefsModel.fromJson(settingsMap);
            _applyPrefs(parsed);
            await _saveLocalCache(parsed);
            return _prefs;
          }
        }
      } catch (e) {
        debugPrint('NotificationPrefsRepositoryImpl.getPreferences error: $e');
      }
    }
    return _prefs;
  }

  @override
  Future<NotificationPrefsModel> updatePreferences(
    NotificationPrefsModel prefs,
  ) async {
    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final targetUserId = _targetUserId;
        if (targetUserId.isEmpty) {
          throw StateError('Sign in to save preferences.');
        }

        await client.from('trader_preferences').upsert({
          'user_id': targetUserId,
          'notification_settings': prefs.toJson(),
          'updated_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('Notification preferences could not be saved: $e');
        rethrow;
      }
    }
    _applyPrefs(prefs);
    await _saveLocalCache(prefs);
    return _prefs;
  }
}
