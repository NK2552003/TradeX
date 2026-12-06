import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Action emitted when a user taps a local notification or one of its quick
/// action buttons.
class LocalNotificationAction {
  const LocalNotificationAction({
    this.actionId,
    required this.payload,
  });

  final String? actionId;
  final Map<String, dynamic> payload;
}

@pragma('vm:entry-point')
void _onBackgroundNotificationResponse(NotificationResponse response) {
  // Background action responses are replayed by the OS/app when foregrounded
  // via getNotificationAppLaunchDetails; keep this entry point side-effect-free.
}

/// Manages Android 8+ notification channel groups/channels, foreground/local
/// presentation, and quick-action response forwarding.
class LocalNotificationBridge {
  LocalNotificationBridge._();

  static final LocalNotificationBridge instance = LocalNotificationBridge._();

  static const Color _accentColor = Color(0xFF10B981);

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final StreamController<LocalNotificationAction> _actions =
      StreamController<LocalNotificationAction>.broadcast();

  bool _initialized = false;
  bool _tzInitialized = false;
  bool _channelsRegistered = false;
  LocalNotificationAction? _pendingLaunchAction;

  Stream<LocalNotificationAction> get actions => _actions.stream;

  bool get isSupported =>
      !kIsWeb &&
      const <TargetPlatform>{
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }.contains(defaultTargetPlatform);

  bool get channelsRegistered => _channelsRegistered;

  /// Canonical 5 Android channel groups matching `push-dispatch/formatter.ts`.
  static const List<AndroidNotificationChannelGroup> channelGroups = [
    AndroidNotificationChannelGroup(
      'aj_group_social',
      'Community & Following',
      description: 'Followed trader bell alerts, live rooms, replies, and likes',
    ),
    AndroidNotificationChannelGroup(
      'aj_group_messages',
      'Private Messages',
      description: 'End-to-end encrypted direct and group chat alerts',
    ),
    AndroidNotificationChannelGroup(
      'aj_group_markets',
      'Markets & AI',
      description: 'Watchlist price alerts, market briefs, and AI Copilot',
    ),
    AndroidNotificationChannelGroup(
      'aj_group_desk',
      'Trading Desk & Milestones',
      description: 'Journal reminders, streak savers, and experience check-ins',
    ),
    AndroidNotificationChannelGroup(
      'aj_group_account',
      'Account & Security',
      description: 'Security notices, billing, partner updates, and exports',
    ),
  ];

  /// Canonical 13 Android notification channels matching `push-dispatch` IDs.
  static const List<AndroidNotificationChannel> channels = [
    AndroidNotificationChannel(
      'aj_following_alerts',
      'Followed Trader Alerts',
      description: 'New posts, trade setups, polls, and notes from bell traders',
      groupId: 'aj_group_social',
      importance: Importance.high,
    ),
    AndroidNotificationChannel(
      'aj_live_rooms',
      'Live Rooms',
      description: 'Alerts when followed traders go live or rooms start soon',
      groupId: 'aj_group_social',
      importance: Importance.max,
    ),
    AndroidNotificationChannel(
      'aj_mentions_replies',
      'Mentions & Replies',
      description: 'Direct @mentions, comments, and replies on your content',
      groupId: 'aj_group_social',
      importance: Importance.high,
    ),
    AndroidNotificationChannel(
      'aj_social',
      'Social Activity',
      description: 'New followers, likes, reposts, and poll results',
      groupId: 'aj_group_social',
      importance: Importance.defaultImportance,
    ),
    AndroidNotificationChannel(
      'aj_messages',
      'Private Messages',
      description: 'Private E2EE direct and group message notifications',
      groupId: 'aj_group_messages',
      importance: Importance.high,
    ),
    AndroidNotificationChannel(
      'aj_market_alerts',
      'Market & Price Alerts',
      description: 'Triggered watchlist price alerts and significant movers',
      groupId: 'aj_group_markets',
      importance: Importance.max,
    ),
    AndroidNotificationChannel(
      'aj_market_briefs',
      'Market Briefs & News',
      description: 'Daily session summaries and ticker news',
      groupId: 'aj_group_markets',
      importance: Importance.low,
    ),
    AndroidNotificationChannel(
      'aj_ai_copilot',
      'AI Copilot',
      description: 'Completion alerts for AI Copilot research tasks',
      groupId: 'aj_group_markets',
      importance: Importance.defaultImportance,
    ),
    AndroidNotificationChannel(
      'aj_desk_reminders',
      'Trading Desk Reminders',
      description: 'Pre-market prep, post-market review, weekly & streak nudges',
      groupId: 'aj_group_desk',
      importance: Importance.defaultImportance,
    ),
    AndroidNotificationChannel(
      'aj_milestones',
      'Milestones & Check-ins',
      description: 'Journal streaks, follower milestones, and app experience',
      groupId: 'aj_group_desk',
      importance: Importance.low,
    ),
    AndroidNotificationChannel(
      'aj_security',
      'Security Alerts',
      description: 'New logins, password changes, and E2EE key resets',
      groupId: 'aj_group_account',
      importance: Importance.max,
    ),
    AndroidNotificationChannel(
      'aj_account_billing',
      'Account, Billing & Partner',
      description: 'Subscription status, partner payouts, exports, admin queue',
      groupId: 'aj_group_account',
      importance: Importance.high,
    ),
    AndroidNotificationChannel(
      'alphajournal_activity',
      'General Activity',
      description: 'Default AlphaJournal notification channel',
      groupId: 'aj_group_account',
      importance: Importance.defaultImportance,
    ),
  ];

  void _ensureTimezone() {
    if (_tzInitialized) return;
    try {
      tz_data.initializeTimeZones();
      tz.setLocalLocation(tz.UTC);
    } catch (_) {
      // Ignore if already initialized in tests.
    }
    _tzInitialized = true;
  }

  Future<void> initialize() async {
    if (_initialized || !isSupported) return;
    _ensureTimezone();
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_alphajournal'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
        macOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: _handleResponse,
        onDidReceiveBackgroundNotificationResponse:
            _onBackgroundNotificationResponse,
      );
      if (defaultTargetPlatform == TargetPlatform.android) {
        await _registerAndroidChannels();
      }
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      final launchResponse = launchDetails?.notificationResponse;
      if (launchDetails?.didNotificationLaunchApp == true &&
          launchResponse != null) {
        _pendingLaunchAction = _decodeResponse(launchResponse);
      }
      _initialized = true;
    } on MissingPluginException {
      // Unit/widget tests without platform channels stay silent.
    } on PlatformException {
      // Avoid crashing app boot if platform notification APIs fail.
    } catch (_) {
      // Non-fatal fallback.
    }
  }

  Future<void> _registerAndroidChannels() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    for (final group in channelGroups) {
      await android.createNotificationChannelGroup(group);
    }
    for (final channel in channels) {
      await android.createNotificationChannel(channel);
    }
    _channelsRegistered = true;
  }

  LocalNotificationAction? takePendingLaunchAction() {
    final action = _pendingLaunchAction;
    _pendingLaunchAction = null;
    return action;
  }

  void _handleResponse(NotificationResponse response) {
    if (_actions.isClosed) return;
    _actions.add(_decodeResponse(response));
  }

  LocalNotificationAction _decodeResponse(NotificationResponse response) {
    Map<String, dynamic> map = const {};
    final raw = response.payload;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          map = decoded;
        }
      } catch (_) {
        map = <String, dynamic>{'deep_link': raw};
      }
    }
    return LocalNotificationAction(
      actionId: response.actionId?.isEmpty == true ? null : response.actionId,
      payload: map,
    );
  }

  Future<void> show({
    required int id,
    required String title,
    required String body,
    String channelId = 'aj_desk_reminders',
    String categoryIdentifier = 'AJ_REMINDER',
    String? threadIdentifier,
    String? tag,
    Map<String, dynamic>? payload,
    List<AndroidNotificationAction>? androidActions,
    Importance importance = Importance.defaultImportance,
  }) async {
    if (!isSupported) return;
    if (!_initialized) await initialize();
    if (!_initialized) return;
    final channelMeta = channels.firstWhere(
      (c) => c.id == channelId,
      orElse: () => channels.last,
    );
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        payload: payload == null ? null : jsonEncode(payload),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelMeta.id,
            channelMeta.name,
            channelDescription: channelMeta.description,
            importance: importance,
            priority: importance == Importance.max ||
                    importance == Importance.high
                ? Priority.high
                : Priority.defaultPriority,
            icon: 'ic_stat_alphajournal',
            color: _accentColor,
            tag: tag,
            groupKey: threadIdentifier,
            actions: androidActions,
          ),
          iOS: DarwinNotificationDetails(
            categoryIdentifier: categoryIdentifier,
            threadIdentifier: threadIdentifier,
          ),
          macOS: DarwinNotificationDetails(
            categoryIdentifier: categoryIdentifier,
            threadIdentifier: threadIdentifier,
          ),
        ),
      );
    } on MissingPluginException {
      // Safe no-op in tests.
    } on PlatformException {
      // Safe no-op.
    }
  }

  Future<void> scheduleUtc({
    required int id,
    required DateTime scheduledUtc,
    required String title,
    required String body,
    String channelId = 'aj_desk_reminders',
    String categoryIdentifier = 'AJ_REMINDER',
    Map<String, dynamic>? payload,
    List<AndroidNotificationAction>? androidActions,
  }) async {
    if (!isSupported) return;
    if (!scheduledUtc.toUtc().isAfter(DateTime.now().toUtc())) return;
    if (!_initialized) await initialize();
    if (!_initialized) return;
    _ensureTimezone();
    final channelMeta = channels.firstWhere(
      (c) => c.id == channelId,
      orElse: () => channels.last,
    );
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.from(scheduledUtc.toUtc(), tz.UTC),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: payload == null ? null : jsonEncode(payload),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelMeta.id,
            channelMeta.name,
            channelDescription: channelMeta.description,
            importance: channelMeta.importance,
            icon: 'ic_stat_alphajournal',
            color: _accentColor,
            actions: androidActions,
          ),
          iOS: DarwinNotificationDetails(
            categoryIdentifier: categoryIdentifier,
          ),
          macOS: DarwinNotificationDetails(
            categoryIdentifier: categoryIdentifier,
          ),
        ),
      );
    } on MissingPluginException {
      // Safe no-op in tests.
    } on PlatformException {
      // Safe no-op.
    }
  }

  Future<void> cancel(int id, {String? tag}) async {
    if (!isSupported || !_initialized) return;
    try {
      await _plugin.cancel(id: id, tag: tag);
    } catch (_) {}
  }

  Future<void> cancelAll() async {
    if (!isSupported || !_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }
}
