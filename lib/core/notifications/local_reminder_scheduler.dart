import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_notification_bridge.dart';
import 'market_calendar_helper.dart';

/// Configuration snapshot consumed by [LocalReminderScheduler].
class LocalReminderConfig {
  const LocalReminderConfig({
    this.preMarketEnabled = false,
    this.preMarketTime = '08:45',
    this.postMarketEnabled = true,
    this.postMarketTime = '15:45',
    this.weeklyReflectionEnabled = true,
    this.streakSaverEnabled = true,
    this.disciplineNudgeEnabled = true,
    this.experienceCheckinEnabled = true,
    this.skipMarketHolidays = true,
    this.loggedTradeToday = false,
    this.currentStreakDays = 0,
  });

  final bool preMarketEnabled;
  final String preMarketTime;
  final bool postMarketEnabled;
  final String postMarketTime;
  final bool weeklyReflectionEnabled;
  final bool streakSaverEnabled;
  final bool disciplineNudgeEnabled;
  final bool experienceCheckinEnabled;
  final bool skipMarketHolidays;
  final bool loggedTradeToday;
  final int currentStreakDays;
}

/// Schedules zero-cost on-device trading desk reminders using
/// [LocalNotificationBridge] and [MarketCalendarHelper].
class LocalReminderScheduler {
  LocalReminderScheduler._();

  static final LocalReminderScheduler instance = LocalReminderScheduler._();

  static const int idPreMarket = 41001;
  static const int idPostMarket = 41002;
  static const int idWeeklyReflection = 41003;
  static const int idStreakSaver = 41004;
  static const int idDisciplineNudge = 41005;
  static const int idExperienceCheckin = 41006;
  static const int idWinbackDay7 = 41007;
  static const int idWinbackDay21 = 41008;
  static const int idSnoozed = 41009;

  static const String _experienceCheckinSentPrefix =
      'aj_local_experience_checkin_v1_';

  static (int, int) parseHm(String value, int fallbackH, int fallbackM) {
    final parts = value.trim().split(':');
    if (parts.length != 2) return (fallbackH, fallbackM);
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return (fallbackH, fallbackM);
    }
    return (h, m);
  }

  /// Reconciles all recurring local reminders against [config].
  Future<void> syncAll(
    LocalReminderConfig config, {
    DateTime? now,
  }) async {
    final bridge = LocalNotificationBridge.instance;
    if (!bridge.isSupported) return;
    final clock = (now ?? DateTime.now()).toUtc();

    if (config.preMarketEnabled) {
      final (h, m) = parseHm(config.preMarketTime, 8, 45);
      final slot = MarketCalendarHelper.nextTradingSlotUtc(
        after: clock,
        hour: h,
        minute: m,
        skipHolidays: config.skipMarketHolidays,
      );
      await bridge.scheduleUtc(
        id: idPreMarket,
        scheduledUtc: slot,
        title: 'Pre-Market Checklist',
        body: 'Review your watchlist levels and max risk before the bell.',
        channelId: 'aj_desk_reminders',
        categoryIdentifier: 'AJ_REMINDER',
        payload: const <String, dynamic>{
          'target_kind': 'journal',
          'deep_link': 'https://app.alphajournal.in/journal',
          'type': 'pre_market_reminder',
        },
        androidActions: const [
          AndroidNotificationAction(
            'SNOOZE_1H',
            'Snooze 1h',
            showsUserInterface: false,
          ),
        ],
      );
    } else {
      await bridge.cancel(idPreMarket);
    }

    if (config.postMarketEnabled) {
      final (h, m) = parseHm(config.postMarketTime, 15, 45);
      final slot = MarketCalendarHelper.nextTradingSlotUtc(
        after: clock,
        hour: h,
        minute: m,
        skipHolidays: config.skipMarketHolidays,
        skipToday: config.loggedTradeToday,
      );
      await bridge.scheduleUtc(
        id: idPostMarket,
        scheduledUtc: slot,
        title: 'Post-Market Journal Review',
        body: 'Log today’s executions and notes while the setup is fresh.',
        channelId: 'aj_desk_reminders',
        categoryIdentifier: 'AJ_REMINDER',
        payload: const <String, dynamic>{
          'target_kind': 'journal',
          'deep_link': 'https://app.alphajournal.in/journal',
          'type': 'post_market_reminder',
        },
        androidActions: const [
          AndroidNotificationAction(
            'SNOOZE_1H',
            'Snooze 1h',
            showsUserInterface: false,
          ),
        ],
      );
    } else {
      await bridge.cancel(idPostMarket);
    }

    if (config.weeklyReflectionEnabled) {
      final slot = MarketCalendarHelper.nextWeeklySlotUtc(
        after: clock,
        weekday: DateTime.sunday,
        hour: 18,
        minute: 0,
      );
      await bridge.scheduleUtc(
        id: idWeeklyReflection,
        scheduledUtc: slot,
        title: 'Weekly Trading Reflection',
        body: 'Recap your best setups, rule breaks, and plan for next week.',
        channelId: 'aj_desk_reminders',
        categoryIdentifier: 'AJ_REMINDER',
        payload: const <String, dynamic>{
          'target_kind': 'notes',
          'deep_link': 'https://app.alphajournal.in/notes',
          'type': 'weekly_reflection_reminder',
        },
      );
    } else {
      await bridge.cancel(idWeeklyReflection);
    }

    if (config.streakSaverEnabled && config.currentStreakDays >= 3) {
      final slot = MarketCalendarHelper.nextTradingSlotUtc(
        after: clock,
        hour: 20,
        minute: 30,
        skipHolidays: config.skipMarketHolidays,
        skipToday: config.loggedTradeToday,
      );
      await bridge.scheduleUtc(
        id: idStreakSaver,
        scheduledUtc: slot,
        title: 'Keep your ${config.currentStreakDays}-day streak alive',
        body: 'Add a quick trade or market note before midnight IST.',
        channelId: 'aj_desk_reminders',
        categoryIdentifier: 'AJ_REMINDER',
        payload: const <String, dynamic>{
          'target_kind': 'journal',
          'deep_link': 'https://app.alphajournal.in/journal',
          'type': 'streak_saver',
        },
      );
    } else {
      await bridge.cancel(idStreakSaver);
    }

    // 2-shot idle win-back nudges (refreshed whenever the user opens the app).
    await bridge.scheduleUtc(
      id: idWinbackDay7,
      scheduledUtc: clock.add(const Duration(days: 7)),
      title: 'Your trading desk is waiting',
      body: 'Catch up on watchlist moves and journal your latest setups.',
      channelId: 'aj_milestones',
      categoryIdentifier: 'AJ_REMINDER',
      payload: const <String, dynamic>{
        'target_kind': 'workspace',
        'deep_link': 'https://app.alphajournal.in/workspace',
        'type': 'idle_winback_7d',
      },
    );
    await bridge.scheduleUtc(
      id: idWinbackDay21,
      scheduledUtc: clock.add(const Duration(days: 21)),
      title: 'Fresh market week ahead',
      body: 'Review your open strategies and community notes on AlphaJournal.',
      channelId: 'aj_milestones',
      categoryIdentifier: 'AJ_REMINDER',
      payload: const <String, dynamic>{
        'target_kind': 'workspace',
        'deep_link': 'https://app.alphajournal.in/workspace',
        'type': 'idle_winback_21d',
      },
    );
  }

  /// Surfaces a gentle discipline guard after consecutive losing trades.
  Future<void> triggerDisciplineNudge({
    required int consecutiveLosses,
    required bool enabled,
  }) async {
    if (!enabled || consecutiveLosses < 3) return;
    await LocalNotificationBridge.instance.show(
      id: idDisciplineNudge,
      title: 'Pause & Protect Capital',
      body:
          'You logged $consecutiveLosses losses in a row. Step back and review your rules before the next trade.',
      channelId: 'aj_desk_reminders',
      categoryIdentifier: 'AJ_REMINDER',
      payload: const <String, dynamic>{
        'target_kind': 'journal',
        'deep_link': 'https://app.alphajournal.in/journal',
        'type': 'discipline_nudge',
      },
    );
  }

  /// Schedules a single respectful experience check-in once the user has
  /// crossed 2 hours of active time and hasn't dismissed/rated this version.
  Future<void> scheduleExperienceCheckinOnce({
    required String userId,
    required String appVersion,
    required bool enabled,
  }) async {
    if (!enabled || userId.isEmpty || appVersion.isEmpty) return;
    final bridge = LocalNotificationBridge.instance;
    if (!bridge.isSupported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_experienceCheckinSentPrefix${userId}_$appVersion';
      if (prefs.getBool(key) == true) return;
      await prefs.setBool(key, true);
      await bridge.scheduleUtc(
        id: idExperienceCheckin,
        scheduledUtc: DateTime.now().toUtc().add(const Duration(hours: 2)),
        title: 'How’s your AlphaJournal experience?',
        body: 'You’ve spent 2+ hours on your desk. Tap to share a quick rating.',
        channelId: 'aj_milestones',
        categoryIdentifier: 'AJ_REVIEW',
        payload: const <String, dynamic>{
          'target_kind': 'app_review',
          'deep_link': 'https://app.alphajournal.in/open/review',
          'type': 'experience_checkin_2h',
        },
      );
    } catch (_) {}
  }

  /// Reschedules a snoozed reminder 1 hour from now.
  Future<void> snoozeOneHour({
    String title = 'Reminder from AlphaJournal',
    String body = 'Tap to jump back to your trading desk.',
    Map<String, dynamic>? payload,
  }) async {
    await LocalNotificationBridge.instance.scheduleUtc(
      id: idSnoozed,
      scheduledUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
      title: title,
      body: body,
      channelId: 'aj_desk_reminders',
      categoryIdentifier: 'AJ_REMINDER',
      payload: payload ??
          const <String, dynamic>{
            'target_kind': 'journal',
            'deep_link': 'https://app.alphajournal.in/journal',
          },
    );
  }

  /// Cancels all scheduled reminders on sign-out so the next account on the
  /// device never sees stale reminders.
  Future<void> cancelAllForSignOut() async {
    await LocalNotificationBridge.instance.cancelAll();
  }
}
