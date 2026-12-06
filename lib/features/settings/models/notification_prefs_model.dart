import 'package:flutter/foundation.dart';

/// User notification preferences persisted in
/// `trader_preferences.notification_settings`.
///
/// Keys strictly align with `supabase/functions/push-dispatch/policy.ts`:
/// - `push_by_category`
/// - `push_by_subtype`
/// - `email_by_category`
/// - `email_digest_frequency` (`'off' | 'daily' | 'weekly'`)
/// - `quiet_hours_enabled`, `quiet_hours_start`, `quiet_hours_end`
/// - `lock_screen_preview` (`'full' | 'sender_only' | 'private'`)
/// - `following_cadence` (`'instant' | 'digest'`)
/// - `focus_until` (nullable UTC ISO-8601 string)
/// - `local_reminders` (nested map of on-device trading desk reminder prefs)
@immutable
class NotificationPrefsModel {
  const NotificationPrefsModel({
    required this.pushByCategory,
    required this.emailByCategory,
    this.pushBySubtype = defaultPushBySubtype,
    this.emailDigestFrequency = 'weekly',
    this.quietHoursEnabled = false,
    this.quietHoursStart = '22:00',
    this.quietHoursEnd = '07:00',
    this.lockScreenPreview = 'full',
    this.followingCadence = 'instant',
    this.focusUntil,
    this.preMarketReminderEnabled = false,
    this.preMarketReminderTime = '08:45',
    this.postMarketReminderEnabled = true,
    this.postMarketReminderTime = '15:45',
    this.weeklyReflectionEnabled = true,
    this.streakSaverEnabled = true,
    this.disciplineNudgeEnabled = true,
    this.skipMarketHolidays = true,
    this.experiencePromptsEnabled = true,
  });

  static const Map<String, bool> defaultPushByCategory = <String, bool>{
    'trade': true,
    'price_alert': true,
    'community': true,
    'message': true,
    'digest': false,
    'affiliate': true,
  };

  static const Map<String, bool> defaultEmailByCategory = <String, bool>{
    'trade': false,
    'price_alert': true,
    'community': false,
    'message': false,
    'digest': true,
    'affiliate': true,
  };

  static const Map<String, bool> defaultPushBySubtype = <String, bool>{
    'follower_posts': true,
    'follower_setups': true,
    'follower_workspace': true,
    'follower_digest': true,
    'live_rooms': true,
    'follows': true,
    'comments': true,
    'mentions': true,
    'likes': true,
    'dm_messages': true,
    'dm_groups': true,
    'dm_reactions': false,
    'price_alerts': true,
    'market_news': false,
    'market_brief': false,
    'ai_insights': true,
    'billing': true,
    'affiliate': true,
    'milestones': true,
  };

  /// Coarse category keys: trade, price_alert, community, message, digest, affiliate.
  final Map<String, bool> pushByCategory;
  final Map<String, bool> emailByCategory;

  /// Granular subtype switches honored ahead of [pushByCategory] by
  /// `push-dispatch/policy.ts`.
  final Map<String, bool> pushBySubtype;

  /// `'off' | 'daily' | 'weekly'`
  final String emailDigestFrequency;
  final bool quietHoursEnabled;

  /// `'HH:mm'` format
  final String? quietHoursStart;
  final String? quietHoursEnd;

  /// `'full' | 'sender_only' | 'private'`
  final String lockScreenPreview;

  /// `'instant' | 'digest'`
  final String followingCadence;

  /// Active Desk Focus Mode expiry (silences non-essential social alerts while
  /// keeping security, price/margin alerts, and payment failures delivering).
  final DateTime? focusUntil;

  // On-device local reminder preferences ($0 zero-server reminders).
  final bool preMarketReminderEnabled;
  final String preMarketReminderTime;
  final bool postMarketReminderEnabled;
  final String postMarketReminderTime;
  final bool weeklyReflectionEnabled;
  final bool streakSaverEnabled;
  final bool disciplineNudgeEnabled;
  final bool skipMarketHolidays;
  final bool experiencePromptsEnabled;

  bool isFocusModeActive([DateTime? now]) {
    final until = focusUntil;
    if (until == null) return false;
    return until.toUtc().isAfter((now ?? DateTime.now()).toUtc());
  }

  bool subtypeEnabled(String key, {String? fallbackCategory}) {
    final explicit = pushBySubtype[key];
    if (explicit != null) return explicit;
    if (fallbackCategory != null) {
      return pushByCategory[fallbackCategory] ?? true;
    }
    return defaultPushBySubtype[key] ?? true;
  }

  factory NotificationPrefsModel.defaultPrefs() {
    return const NotificationPrefsModel(
      pushByCategory: defaultPushByCategory,
      emailByCategory: defaultEmailByCategory,
      pushBySubtype: defaultPushBySubtype,
      emailDigestFrequency: 'weekly',
      quietHoursEnabled: false,
      quietHoursStart: '22:00',
      quietHoursEnd: '07:00',
      lockScreenPreview: 'full',
      followingCadence: 'instant',
    );
  }

  /// Backward-compatible JSON merge: older stored objects missing new keys
  /// cleanly inherit defaults while preserving every user-customized boolean.
  factory NotificationPrefsModel.fromJson(Map<String, dynamic> json) {
    Map<String, bool> mergeBoolMap(
      Map<String, bool> defaults,
      Object? raw,
    ) {
      final merged = Map<String, bool>.from(defaults);
      if (raw is Map) {
        for (final entry in raw.entries) {
          final v = entry.value;
          if (v is bool) {
            merged[entry.key.toString()] = v;
          }
        }
      }
      return merged;
    }

    final rawPreview = json['lock_screen_preview']?.toString();
    final preview =
        rawPreview == 'sender_only' ||
            rawPreview == 'private' ||
            rawPreview == 'full'
        ? rawPreview!
        : 'full';
    final rawCadence = json['following_cadence']?.toString();
    final cadence = rawCadence == 'digest' ? 'digest' : 'instant';
    final rawFocus = json['focus_until']?.toString();
    final focusUntil =
        rawFocus != null && rawFocus.isNotEmpty
        ? DateTime.tryParse(rawFocus)?.toUtc()
        : null;
    final local = json['local_reminders'] is Map
        ? Map<String, dynamic>.from(json['local_reminders'] as Map)
        : const <String, dynamic>{};

    return NotificationPrefsModel(
      pushByCategory: mergeBoolMap(
        defaultPushByCategory,
        json['push_by_category'],
      ),
      emailByCategory: mergeBoolMap(
        defaultEmailByCategory,
        json['email_by_category'],
      ),
      pushBySubtype: mergeBoolMap(
        defaultPushBySubtype,
        json['push_by_subtype'],
      ),
      emailDigestFrequency:
          json['email_digest_frequency'] as String? ?? 'weekly',
      quietHoursEnabled: json['quiet_hours_enabled'] as bool? ?? false,
      quietHoursStart: json['quiet_hours_start'] as String? ?? '22:00',
      quietHoursEnd: json['quiet_hours_end'] as String? ?? '07:00',
      lockScreenPreview: preview,
      followingCadence: cadence,
      focusUntil: focusUntil,
      preMarketReminderEnabled: local['pre_market_enabled'] as bool? ?? false,
      preMarketReminderTime: local['pre_market_time'] as String? ?? '08:45',
      postMarketReminderEnabled: local['post_market_enabled'] as bool? ?? true,
      postMarketReminderTime: local['post_market_time'] as String? ?? '15:45',
      weeklyReflectionEnabled:
          local['weekly_reflection_enabled'] as bool? ?? true,
      streakSaverEnabled: local['streak_saver_enabled'] as bool? ?? true,
      disciplineNudgeEnabled:
          local['discipline_nudge_enabled'] as bool? ?? true,
      skipMarketHolidays: local['skip_market_holidays'] as bool? ?? true,
      experiencePromptsEnabled:
          local['experience_prompts_enabled'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'push_by_category': pushByCategory,
      'email_by_category': emailByCategory,
      'push_by_subtype': pushBySubtype,
      'email_digest_frequency': emailDigestFrequency,
      'quiet_hours_enabled': quietHoursEnabled,
      'quiet_hours_start': quietHoursStart,
      'quiet_hours_end': quietHoursEnd,
      'lock_screen_preview': lockScreenPreview,
      'following_cadence': followingCadence,
      'focus_until': focusUntil?.toUtc().toIso8601String(),
      'local_reminders': <String, dynamic>{
        'pre_market_enabled': preMarketReminderEnabled,
        'pre_market_time': preMarketReminderTime,
        'post_market_enabled': postMarketReminderEnabled,
        'post_market_time': postMarketReminderTime,
        'weekly_reflection_enabled': weeklyReflectionEnabled,
        'streak_saver_enabled': streakSaverEnabled,
        'discipline_nudge_enabled': disciplineNudgeEnabled,
        'skip_market_holidays': skipMarketHolidays,
        'experience_prompts_enabled': experiencePromptsEnabled,
      },
    };
  }

  NotificationPrefsModel copyWith({
    Map<String, bool>? pushByCategory,
    Map<String, bool>? emailByCategory,
    Map<String, bool>? pushBySubtype,
    String? emailDigestFrequency,
    bool? quietHoursEnabled,
    String? quietHoursStart,
    String? quietHoursEnd,
    String? lockScreenPreview,
    String? followingCadence,
    DateTime? focusUntil,
    bool clearFocusUntil = false,
    bool? preMarketReminderEnabled,
    String? preMarketReminderTime,
    bool? postMarketReminderEnabled,
    String? postMarketReminderTime,
    bool? weeklyReflectionEnabled,
    bool? streakSaverEnabled,
    bool? disciplineNudgeEnabled,
    bool? skipMarketHolidays,
    bool? experiencePromptsEnabled,
  }) {
    return NotificationPrefsModel(
      pushByCategory: pushByCategory ?? this.pushByCategory,
      emailByCategory: emailByCategory ?? this.emailByCategory,
      pushBySubtype: pushBySubtype ?? this.pushBySubtype,
      emailDigestFrequency: emailDigestFrequency ?? this.emailDigestFrequency,
      quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
      quietHoursStart: quietHoursStart ?? this.quietHoursStart,
      quietHoursEnd: quietHoursEnd ?? this.quietHoursEnd,
      lockScreenPreview: lockScreenPreview ?? this.lockScreenPreview,
      followingCadence: followingCadence ?? this.followingCadence,
      focusUntil: clearFocusUntil ? null : (focusUntil ?? this.focusUntil),
      preMarketReminderEnabled:
          preMarketReminderEnabled ?? this.preMarketReminderEnabled,
      preMarketReminderTime:
          preMarketReminderTime ?? this.preMarketReminderTime,
      postMarketReminderEnabled:
          postMarketReminderEnabled ?? this.postMarketReminderEnabled,
      postMarketReminderTime:
          postMarketReminderTime ?? this.postMarketReminderTime,
      weeklyReflectionEnabled:
          weeklyReflectionEnabled ?? this.weeklyReflectionEnabled,
      streakSaverEnabled: streakSaverEnabled ?? this.streakSaverEnabled,
      disciplineNudgeEnabled:
          disciplineNudgeEnabled ?? this.disciplineNudgeEnabled,
      skipMarketHolidays: skipMarketHolidays ?? this.skipMarketHolidays,
      experiencePromptsEnabled:
          experiencePromptsEnabled ?? this.experiencePromptsEnabled,
    );
  }
}
