import 'dart:async';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/notifications/local_notification_bridge.dart';
import 'package:alphajournal/core/notifications/push_service.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_sidebar_widgets.dart';
import 'package:alphajournal/features/settings/data/repositories/notification_prefs_repository.dart';
import 'package:alphajournal/features/settings/models/notification_prefs_model.dart';
import 'package:alphajournal/features/watchlists/data/watchlist_alerts_repository.dart';

class NotificationsSettingsPage extends StatefulWidget {
  const NotificationsSettingsPage({super.key, this.repository});

  final NotificationPrefsRepository? repository;

  @override
  State<NotificationsSettingsPage> createState() =>
      _NotificationsSettingsPageState();
}

class _NotificationsSettingsPageState extends State<NotificationsSettingsPage> {
  static const String _dismissedPushBannerKey =
      'alphajournal_push_card_dismissed_v1';

  late final NotificationPrefsRepository _repo;
  NotificationPrefsModel _prefs = NotificationPrefsModel.defaultPrefs();
  bool _loading = true;
  bool _pushBannerDismissed = false;
  bool _sendingTest = false;
  bool _loadingDevices = false;
  bool _showOemGuide = false;
  bool _showGranular = false;
  List<RegisteredPushDevice> _devices = const <RegisteredPushDevice>[];
  Timer? _saveDebounce;
  NotificationPrefsModel? _pendingPrefs;
  NotificationPrefsModel? _rollbackPrefs;

  final List<String> _digestOptions = const <String>['off', 'daily', 'weekly'];

  static final List<String> _timeSlots = List<String>.generate(48, (index) {
    final totalMinutes = index * 30;
    final h = (totalMinutes ~/ 60).toString().padLeft(2, '0');
    final m = (totalMinutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  });

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? NotificationPrefsRepositoryImpl();
    PushService.instance.addListener(_onPushChanged);
    _loadPreferences();
    _loadDevices();
  }

  void _onPushChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDevices() async {
    if (!SupabaseConfig.isConfigured ||
        SupabaseConfig.client?.auth.currentUser == null) {
      return;
    }
    if (mounted) setState(() => _loadingDevices = true);
    try {
      final list = await PushService.instance.listRegisteredDevices();
      if (mounted) setState(() => _devices = list);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingDevices = false);
    }
  }

  Future<void> _sendTestPush() async {
    if (_sendingTest) return;
    setState(() => _sendingTest = true);
    try {
      await PushService.instance.sendTestNotification();
      if (!mounted) return;
      UiToast.show(
        context,
        title: 'Test alert queued',
        message:
            'A test notification has been sent to your active AlphaJournal devices (max 3 every 10 min).',
        intent: UiIntent.success,
      );
    } catch (err) {
      if (!mounted) return;
      UiToast.show(
        context,
        title: 'Could not send test alert',
        message: err.toString().replaceFirst('Bad state: ', ''),
        intent: UiIntent.warning,
      );
    } finally {
      if (mounted) setState(() => _sendingTest = false);
    }
  }

  void _toggleSubtype(String key, bool val) {
    final updatedSub = Map<String, bool>.from(_prefs.pushBySubtype);
    updatedSub[key] = val;
    final updatedCat = Map<String, bool>.from(_prefs.pushByCategory);
    if (val) {
      for (final entry in _categorySubtypes.entries) {
        if (entry.value.contains(key) && updatedCat[entry.key] == false) {
          updatedCat[entry.key] = true;
        }
      }
    }
    _updatePrefsOptimistic(
      _prefs.copyWith(pushByCategory: updatedCat, pushBySubtype: updatedSub),
    );
  }

  Future<void> _openFollowedTradersManager() async {
    final repo = CommunityRepositoryScope.active;
    if (repo == null) {
      UiToast.show(
        context,
        title: 'Followed trader alerts',
        message: 'Open Community to customize individual trader bells.',
      );
      return;
    }
    final list = await repo.fetchNotifiedTraders();
    if (!mounted) return;
    await AppCompactBottomSheet.show<void>(
      context,
      builder: (ctx) => _FollowedTraderAlertsSheet(
        repository: repo,
        initialTraders: list,
      ),
    );
  }

  Future<void> _openPriceAlertsManager() async {
    await WatchlistAlertsRepository.instance.fetchAll(force: true);
    if (!mounted) return;
    await AppCompactBottomSheet.show<void>(
      context,
      builder: (ctx) => const _ActivePriceAlertsSheet(),
    );
  }

  @override
  void dispose() {
    PushService.instance.removeListener(_onPushChanged);
    if (_saveDebounce != null) {
      _saveDebounce!.cancel();
      _saveDebounce = null;
      final pending = _pendingPrefs;
      _pendingPrefs = null;
      _rollbackPrefs = null;
      if (pending != null) {
        unawaited(_repo.updatePreferences(pending).catchError((_) => pending));
      }
    }
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<dynamic>([
        _repo.getPreferences(),
        SharedPreferences.getInstance(),
      ]);
      final p = results[0] as NotificationPrefsModel;
      final sp = results[1] as SharedPreferences;
      final dismissed = sp.getBool(_dismissedPushBannerKey) ?? false;
      if (mounted) {
        setState(() {
          _prefs = p;
          _pushBannerDismissed = dismissed;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setPushBannerDismissed(bool dismissed) async {
    setState(() => _pushBannerDismissed = dismissed);
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool(_dismissedPushBannerKey, dismissed);
    } catch (_) {}
  }

  List<UiOption<String>> _buildTimeOptions(String? currentValue) {
    final values = List<String>.from(_timeSlots);
    if (currentValue != null &&
        currentValue.isNotEmpty &&
        !values.contains(currentValue)) {
      values.add(currentValue);
      values.sort();
    }
    return values
        .map((v) => UiOption<String>(label: _formatTimeLabel(v), value: v))
        .toList();
  }

  static String _formatTimeLabel(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return hhmm;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return hhmm;
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    final mm = m.toString().padLeft(2, '0');
    return '$hhmm ($h12:$mm $period)';
  }

  Future<void> _pickCustomQuietTime({required bool isStart}) async {
    final raw =
        (isStart ? _prefs.quietHoursStart : _prefs.quietHoursEnd) ??
        (isStart ? '22:00' : '07:00');
    final parts = raw.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(parts.first) ?? (isStart ? 22 : 7),
      minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0,
    );
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null || !mounted) return;
    final formatted =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    await _updatePrefsOptimistic(
      isStart
          ? _prefs.copyWith(quietHoursStart: formatted)
          : _prefs.copyWith(quietHoursEnd: formatted),
    );
  }

  Future<void> _updatePrefsOptimistic(NotificationPrefsModel newPrefs) async {
    final oldPrefs = _rollbackPrefs ?? _prefs;
    setState(() => _prefs = newPrefs);
    if (SupabaseConfig.isConfigured) {
      _rollbackPrefs ??= oldPrefs;
      _pendingPrefs = newPrefs;
      _saveDebounce?.cancel();
      _saveDebounce = Timer(const Duration(milliseconds: 400), () {
        _saveDebounce = null;
        final toCommit = _pendingPrefs;
        final rollback = _rollbackPrefs ?? oldPrefs;
        _pendingPrefs = null;
        _rollbackPrefs = null;
        if (toCommit != null) {
          unawaited(_commitPrefs(toCommit, rollback));
        }
      });
      return;
    }
    await _commitPrefs(newPrefs, oldPrefs);
  }

  Future<void> _commitPrefs(
    NotificationPrefsModel newPrefs,
    NotificationPrefsModel oldPrefs,
  ) async {
    try {
      await _repo.updatePreferences(newPrefs);
    } catch (e) {
      if (mounted) {
        setState(() => _prefs = oldPrefs);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not sync notification preferences. Rolled back.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  static const Map<String, List<String>> _categorySubtypes =
      <String, List<String>>{
        'community': <String>[
          'follower_posts',
          'follower_setups',
          'follower_workspace',
          'follower_digest',
          'live_rooms',
          'follows',
          'comments',
          'mentions',
          'likes',
        ],
        'message': <String>['dm_messages', 'dm_groups', 'dm_reactions'],
        'price_alert': <String>['price_alerts', 'market_news', 'market_brief'],
        'affiliate': <String>['affiliate'],
      };

  void _togglePushCategory(String key, bool val) {
    final updated = Map<String, bool>.from(_prefs.pushByCategory);
    updated[key] = val;
    final updatedSub = Map<String, bool>.from(_prefs.pushBySubtype);
    final children = _categorySubtypes[key];
    if (children != null) {
      for (final sub in children) {
        updatedSub[sub] = val;
      }
    }
    _updatePrefsOptimistic(
      _prefs.copyWith(pushByCategory: updated, pushBySubtype: updatedSub),
    );
  }

  void _toggleEmailCategory(String key, bool val) {
    final updated = Map<String, bool>.from(_prefs.emailByCategory);
    updated[key] = val;
    _updatePrefsOptimistic(_prefs.copyWith(emailByCategory: updated));
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;

    if (_loading) {
      return UiSkeleton.settingsDetail(sections: 3, rowsPerSection: 4);
    }

    final double keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final bool isMobile = context.uiRes.isMobile;
    final double pagePad = context.sp(
      isMobile ? theme.spacing.md : theme.spacing.lg,
    );
    final double bottomInset = isMobile
        ? (keyboardInset > 0 ? keyboardInset + 24.0 : context.uiDockInset)
        : context.sp(theme.spacing.lg);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        pagePad,
        MediaQuery.paddingOf(context).top + pagePad,
        pagePad,
        bottomInset,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_pushBannerDismissed)
                CommunityPushNotificationsCard(
                  onDismiss: () => _setPushBannerDismissed(true),
                )
              else
                UiCard(
                  child: Row(
                    children: [
                      Icon(
                        Icons.notifications_none_rounded,
                        size: context.sz(18),
                        color: theme.colors.foregroundMuted,
                      ),
                      UiGap.h(theme.spacing.sm),
                      Expanded(
                        child: Text(
                          PushService.instance.isNativePlatform
                              ? 'Device notification setup banner is hidden.'
                              : 'Web notification setup banner is hidden.',
                          style: context.uiText.caption.copyWith(
                            color: theme.colors.foregroundMuted,
                          ),
                        ),
                      ),
                      UiButton(
                        label: 'Configure Device Push',
                        variant: UiVariant.ghost,
                        size: UiSize.xs,
                        onPressed: () => _setPushBannerDismissed(false),
                      ),
                    ],
                  ),
                ),
              UiGap.v(theme.spacing.md),
              // Push notifications section
              AppSettingsSectionBlock(
                title: 'Push Notifications',
                description:
                    'Instant alerts sent to your mobile device or web browser.',
                children: [
                  AppSettingCard(
                    title: 'Trade Executions & Orders',
                    description:
                        'Fills, partial fills, stop-loss triggers, and order cancellations.',
                    icon: Icons.receipt_long_outlined,
                    control: UiSwitch(
                      value: _prefs.pushByCategory['trade'] ?? true,
                      onChanged: (v) => _togglePushCategory('trade', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Price Alerts & Key Levels',
                    description:
                        'Trigger notifications when watchlisted assets cross your price targets.',
                    icon: Icons.notifications_active_outlined,
                    control: UiSwitch(
                      value: _prefs.pushByCategory['price_alert'] ?? true,
                      onChanged: (v) => _togglePushCategory('price_alert', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Direct Messages & Mentions',
                    description:
                        'Direct chats from trader peers and mentions in community threads.',
                    icon: Icons.chat_bubble_outline_rounded,
                    control: UiSwitch(
                      value: _prefs.pushByCategory['message'] ?? true,
                      onChanged: (v) => _togglePushCategory('message', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Community Activity & Comments',
                    description:
                        'Replies, likes, and strategy forks from other members.',
                    icon: Icons.forum_outlined,
                    control: UiSwitch(
                      value: _prefs.pushByCategory['community'] ?? true,
                      onChanged: (v) => _togglePushCategory('community', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Affiliate & Referral Updates',
                    description:
                        'Commissions earned, payout updates, and new partner referrals.',
                    icon: Icons.monetization_on_outlined,
                    control: UiSwitch(
                      value: _prefs.pushByCategory['affiliate'] ?? true,
                      onChanged: (v) => _togglePushCategory('affiliate', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Performance Digest Push',
                    description:
                        'Push summary when your scheduled trading performance review is ready.',
                    icon: Icons.summarize_outlined,
                    control: UiSwitch(
                      value: _prefs.pushByCategory['digest'] ?? false,
                      onChanged: (v) => _togglePushCategory('digest', v),
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),

              // Email preferences section
              AppSettingsSectionBlock(
                title: 'Email Notifications & Digest',
                description:
                    'Manage frequency of email communications sent to your account.',
                children: [
                  AppSettingCard(
                    title: 'Email Digest Frequency',
                    description:
                        'Periodic summary of portfolio performance, AI reviews, and top strategies.',
                    icon: Icons.mark_email_read_outlined,
                    control: UiSelect<String>(
                      value: _prefs.emailDigestFrequency,
                      options: _digestOptions
                          .map(
                            (o) => UiOption<String>(
                              label: o.toUpperCase(),
                              value: o,
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        _updatePrefsOptimistic(
                          _prefs.copyWith(emailDigestFrequency: v),
                        );
                      },
                    ),
                  ),
                  AppSettingCard(
                    title: 'Price Alert Emails',
                    description:
                        'Receive backup email for critical market alerts.',
                    icon: Icons.alternate_email_rounded,
                    control: UiSwitch(
                      value: _prefs.emailByCategory['price_alert'] ?? false,
                      onChanged: (v) => _toggleEmailCategory('price_alert', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Trade Execution Emails',
                    description:
                        'Email receipts for filled orders and stop-loss triggers.',
                    icon: Icons.receipt_outlined,
                    control: UiSwitch(
                      value: _prefs.emailByCategory['trade'] ?? false,
                      onChanged: (v) => _toggleEmailCategory('trade', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Direct Message Emails',
                    description:
                        'Email alerts for unread direct messages when you are away.',
                    icon: Icons.mail_outline_rounded,
                    control: UiSwitch(
                      value: _prefs.emailByCategory['message'] ?? false,
                      onChanged: (v) => _toggleEmailCategory('message', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Community Activity Emails',
                    description:
                        'Email updates for thread replies and mentions.',
                    icon: Icons.forum_outlined,
                    control: UiSwitch(
                      value: _prefs.emailByCategory['community'] ?? false,
                      onChanged: (v) => _toggleEmailCategory('community', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Affiliate Payout Emails',
                    description:
                        'Commission statements and partner payout confirmations.',
                    icon: Icons.payments_outlined,
                    control: UiSwitch(
                      value: _prefs.emailByCategory['affiliate'] ?? true,
                      onChanged: (v) => _toggleEmailCategory('affiliate', v),
                    ),
                  ),
                  AppSettingCard(
                    title: 'Weekly Market Review & AI Insights',
                    description:
                        'Curated technical signals and trading journal analysis.',
                    icon: Icons.auto_awesome_outlined,
                    control: UiSwitch(
                      value: _prefs.emailByCategory['digest'] ?? true,
                      onChanged: (v) => _toggleEmailCategory('digest', v),
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),

              // Quiet Hours Section
              AppSettingsSectionBlock(
                title: 'Quiet Hours Schedule',
                description:
                    'Mute non-critical push notifications during your sleep or focus schedule.',
                children: [
                  AppSettingCard(
                    title: 'Enable Quiet Hours',
                    description: _prefs.quietHoursEnabled
                        ? 'Active from ${_prefs.quietHoursStart ?? '22:00'} to ${_prefs.quietHoursEnd ?? '07:00'} (security alerts remain urgent)'
                        : 'Disabled. You will receive notifications 24/7.',
                    icon: Icons.nightlight_round,
                    control: UiSwitch(
                      value: _prefs.quietHoursEnabled,
                      onChanged: (v) => _updatePrefsOptimistic(
                        _prefs.copyWith(quietHoursEnabled: v),
                      ),
                    ),
                  ),
                  if (_prefs.quietHoursEnabled) ...[
                    UiCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (isMobile) ...[
                            UiField(
                              label: 'Starts At',
                              child: Row(
                                children: [
                                  Expanded(
                                    child: UiSelect<String>(
                                      value: _prefs.quietHoursStart ?? '22:00',
                                      options: _buildTimeOptions(
                                        _prefs.quietHoursStart,
                                      ),
                                      onChanged: (v) => _updatePrefsOptimistic(
                                        _prefs.copyWith(quietHoursStart: v),
                                      ),
                                    ),
                                  ),
                                  UiGap.h(theme.spacing.xs),
                                  UiIconButton(
                                    icon: Icons.schedule_rounded,
                                    tooltip: 'Pick exact start time',
                                    onPressed: () =>
                                        _pickCustomQuietTime(isStart: true),
                                  ),
                                ],
                              ),
                            ),
                            UiGap.v(theme.spacing.sm),
                            UiField(
                              label: 'Ends At',
                              child: Row(
                                children: [
                                  Expanded(
                                    child: UiSelect<String>(
                                      value: _prefs.quietHoursEnd ?? '07:00',
                                      options: _buildTimeOptions(
                                        _prefs.quietHoursEnd,
                                      ),
                                      onChanged: (v) => _updatePrefsOptimistic(
                                        _prefs.copyWith(quietHoursEnd: v),
                                      ),
                                    ),
                                  ),
                                  UiGap.h(theme.spacing.xs),
                                  UiIconButton(
                                    icon: Icons.schedule_rounded,
                                    tooltip: 'Pick exact end time',
                                    onPressed: () =>
                                        _pickCustomQuietTime(isStart: false),
                                  ),
                                ],
                              ),
                            ),
                          ] else
                            Row(
                              children: [
                                Expanded(
                                  child: UiField(
                                    label: 'Starts At',
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: UiSelect<String>(
                                            value:
                                                _prefs.quietHoursStart ??
                                                '22:00',
                                            options: _buildTimeOptions(
                                              _prefs.quietHoursStart,
                                            ),
                                            onChanged: (v) =>
                                                _updatePrefsOptimistic(
                                                  _prefs.copyWith(
                                                    quietHoursStart: v,
                                                  ),
                                                ),
                                          ),
                                        ),
                                        UiGap.h(theme.spacing.xs),
                                        UiIconButton(
                                          icon: Icons.schedule_rounded,
                                          tooltip: 'Pick exact start time',
                                          onPressed: () => _pickCustomQuietTime(
                                            isStart: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SizedBox(width: context.sp(theme.spacing.md)),
                                Expanded(
                                  child: UiField(
                                    label: 'Ends At',
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: UiSelect<String>(
                                            value:
                                                _prefs.quietHoursEnd ?? '07:00',
                                            options: _buildTimeOptions(
                                              _prefs.quietHoursEnd,
                                            ),
                                            onChanged: (v) =>
                                                _updatePrefsOptimistic(
                                                  _prefs.copyWith(
                                                    quietHoursEnd: v,
                                                  ),
                                                ),
                                          ),
                                        ),
                                        UiGap.h(theme.spacing.xs),
                                        UiIconButton(
                                          icon: Icons.schedule_rounded,
                                          tooltip: 'Pick exact end time',
                                          onPressed: () => _pickCustomQuietTime(
                                            isStart: false,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              UiGap.v(theme.spacing.md),
              _buildDeliveryHealthSection(context, theme),
              UiGap.v(theme.spacing.md),
              _buildPrivacyCadenceAndFocusSection(context, theme),
              UiGap.v(theme.spacing.md),
              _buildManagedAlertsSection(context, theme),
              UiGap.v(theme.spacing.md),
              _buildGranularSubtypesSection(context, theme),
              UiGap.v(theme.spacing.md),
              _buildLocalDeskRemindersSection(context, theme),
              UiGap.v(theme.spacing.md),
              const UiCallout(
                intent: UiIntent.warning,
                title: 'Security alerts are always on',
                message:
                    'New sign-ins, password changes, and E2EE key resets always notify you and bypass Quiet Hours and Desk Focus Mode.',
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
                UiGap.v(theme.spacing.md),
                _buildAndroidOemBatteryGuide(context, theme),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeliveryHealthSection(BuildContext context, UiTheme theme) {
    final push = PushService.instance;
    final colors = theme.colors;
    final permOk = push.status == 'subscribed';
    final permDenied = push.status == 'denied';
    final configured = push.isConfigured;
    final tzLabel = PushService.formattedUtcOffset();
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final channelsOk =
        !isAndroid || LocalNotificationBridge.instance.channelsRegistered;

    Widget checkRow(String label, String detail, bool ok, {bool warn = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(
              ok
                  ? Icons.check_circle_rounded
                  : (warn
                        ? Icons.warning_amber_rounded
                        : Icons.radio_button_unchecked_rounded),
              size: 18,
              color: ok
                  ? colors.bullish
                  : (warn ? colors.warning : colors.foregroundSubtle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label, style: context.uiText.bodyStrong),
            ),
            Flexible(
              child: Text(
                detail,
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundMuted,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    return AppSettingsSectionBlock(
      title: 'Delivery Health & Devices',
      description:
          'Verify end-to-end notification delivery and manage signed-in devices.',
      children: [
        UiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              checkRow(
                'Device permission',
                permOk
                    ? 'Active'
                    : (permDenied ? 'Blocked in OS settings' : 'Not enabled'),
                permOk,
                warn: permDenied,
              ),
              checkRow(
                'Push credentials',
                configured
                    ? (push.isNativePlatform ? 'FCM / APNs ready' : 'Web Push ready')
                    : 'Not configured in build',
                configured,
              ),
              checkRow(
                isAndroid ? 'Android notification channels' : 'OS channels',
                isAndroid
                    ? (channelsOk ? '13 channels registered' : 'Pending init')
                    : 'Active',
                channelsOk,
              ),
              checkRow('Quiet hours timezone', tzLabel, true),
              UiGap.v(theme.spacing.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  UiButton(
                    label: 'Send test notification',
                    leadingIcon: Icons.send_outlined,
                    size: UiSize.sm,
                    variant: UiVariant.outline,
                    loading: _sendingTest,
                    onPressed: _sendingTest ? null : _sendTestPush,
                  ),
                  if (push.isNativePlatform)
                    UiButton(
                      label: 'OS notification settings',
                      leadingIcon: Icons.settings_outlined,
                      size: UiSize.sm,
                      variant: UiVariant.ghost,
                      onPressed: push.openSystemNotificationSettings,
                    ),
                ],
              ),
              if (_loadingDevices || _devices.isNotEmpty) ...[
                UiGap.v(theme.spacing.md),
                const UiDivider(),
                UiGap.v(theme.spacing.xs),
                Text(
                  'Registered devices (${_devices.length})',
                  style: context.uiText.caption.copyWith(
                    color: colors.foregroundMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                UiGap.v(theme.spacing.xs),
                for (final device in _devices)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Icon(
                          device.platform == 'web'
                              ? Icons.language_rounded
                              : Icons.smartphone_rounded,
                          size: 16,
                          color: colors.foregroundMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${device.deviceLabel}${device.isCurrentDevice ? ' (This device)' : ''}'
                            '${device.appVersion != null && device.appVersion!.isNotEmpty ? ' · v${device.appVersion}' : ''}',
                            style: context.uiText.body,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        UiIconButton(
                          icon: Icons.delete_outline_rounded,
                          tooltip: 'Remove device',
                          size: UiSize.xs,
                          variant: UiVariant.ghost,
                          onPressed: () async {
                            await push.removeRegisteredDevice(device);
                            await _loadDevices();
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPrivacyCadenceAndFocusSection(
    BuildContext context,
    UiTheme theme,
  ) {
    final focusActive = _prefs.isFocusModeActive();
    return AppSettingsSectionBlock(
      title: 'Lock-Screen Privacy, Cadence & Focus',
      description:
          'Control how much text appears on your lock screen. Private E2EE messages never reveal message contents in any mode.',
      children: [
        AppSettingCard(
          title: 'Lock-Screen Preview',
          description: switch (_prefs.lockScreenPreview) {
            'private' => 'Private: hides sender name and preview text.',
            'sender_only' => 'Sender only: shows @handle without post body.',
            _ => 'Full: shows public post titles/images (E2EE DMs still redacted).',
          },
          icon: Icons.lock_outline_rounded,
          control: SizedBox(
            width: 156,
            child: UiSelect<String>(
              value: _prefs.lockScreenPreview,
              options: const <UiOption<String>>[
                UiOption(label: 'Full (public)', value: 'full'),
                UiOption(label: 'Sender only', value: 'sender_only'),
                UiOption(label: 'Private', value: 'private'),
              ],
              onChanged: (v) {
                _updatePrefsOptimistic(_prefs.copyWith(lockScreenPreview: v));
              },
            ),
          ),
        ),
        AppSettingCard(
          title: 'Followed Trader Cadence',
          description:
              'Receive instant push alerts when bell traders post, or bundle them into an evening recap.',
          icon: Icons.bolt_outlined,
          control: SizedBox(
            width: 156,
            child: UiSelect<String>(
              value: _prefs.followingCadence,
              options: const <UiOption<String>>[
                UiOption(label: 'Instant', value: 'instant'),
                UiOption(label: 'Evening digest', value: 'digest'),
              ],
              onChanged: (v) {
                _updatePrefsOptimistic(_prefs.copyWith(followingCadence: v));
              },
            ),
          ),
        ),
        AppSettingCard(
          title: 'Desk Focus Mode (2h)',
          description:
              'Silences social chatter while keeping price alerts, margin alerts, payment issues, and security active.',
          icon: Icons.do_not_disturb_on_outlined,
          control: UiSwitch(
            value: focusActive,
            onChanged: (v) => _updatePrefsOptimistic(
              v
                  ? _prefs.copyWith(
                      focusUntil:
                          DateTime.now().toUtc().add(const Duration(hours: 2)),
                    )
                  : _prefs.copyWith(clearFocusUntil: true),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildManagedAlertsSection(BuildContext context, UiTheme theme) {
    return AppSettingsSectionBlock(
      title: 'Followed Trader & Ticker Bells',
      description:
          'Review individual traders and watchlist symbols with active alerts.',
      children: [
        AppSettingCard(
          title: 'Followed Trader Alerts',
          description:
              'Manage All posts, Highlights, Live rooms, or silence all bell traders.',
          icon: Icons.person_search_outlined,
          control: UiButton(
            label: 'Manage',
            size: UiSize.xs,
            variant: UiVariant.outline,
            onPressed: _openFollowedTradersManager,
          ),
        ),
        AppSettingCard(
          title: 'Active Watchlist Price Alerts',
          description:
              'Free: up to 3 active alerts · Basic / Pro: up to 50 active alerts.',
          icon: Icons.alarm_on_outlined,
          control: UiButton(
            label: 'View',
            size: UiSize.xs,
            variant: UiVariant.outline,
            onPressed: _openPriceAlertsManager,
          ),
        ),
      ],
    );
  }

  Widget _buildGranularSubtypesSection(BuildContext context, UiTheme theme) {
    const groups = <(String, String, String)>[
      ('follower_posts', 'Followed trader posts & polls', 'New threads, polls, and articles from bell traders'),
      ('follower_setups', 'Trade setups & strategy shares', 'Annotated trade setups and published strategies'),
      ('follower_workspace', 'Public notes & journal entries', 'Shared workspace notes and journal breakdowns'),
      ('live_rooms', 'Live Rooms & reminders', 'When followed traders go live or a room starts soon'),
      ('follows', 'New followers & follow-backs', 'When another trader follows you'),
      ('comments', 'Comments & nested replies', 'Replies on your posts, notes, journals, and strategies'),
      ('mentions', 'Direct @mentions', 'When someone tags your @handle'),
      ('likes', 'Likes & reposts', 'Reactions and reposts on your content'),
      ('dm_messages', 'Direct messages & requests', 'E2EE message alerts (sender only / private)'),
      ('dm_groups', 'Group chat invites', 'When added to a private trader group'),
      ('dm_reactions', 'Message reactions', 'Emoji reactions inside private conversations'),
      ('price_alerts', 'Triggered price alerts & movers', 'Watchlist threshold crosses and volume spikes'),
      ('market_brief', 'Session market briefs', 'Opening and closing market summaries'),
      ('market_news', 'Ticker news updates', 'News stories on your watched symbols'),
      ('ai_insights', 'AI Copilot ready', 'When a background AI research run completes'),
      ('billing', 'Subscription & billing', 'Plan activations, renewals, and failed payments'),
      ('milestones', 'Milestones & review updates', 'Follower/streak milestones and resolved feedback'),
    ];
    return AppSettingsSectionBlock(
      title: 'Fine-Grained Event Switches',
      description:
          'Override individual alert types independently of broad category toggles.',
      children: [
        UiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _showGranular
                          ? 'Showing ${groups.length} event types'
                          : 'Customize ${groups.length} individual alert events',
                      style: context.uiText.bodyStrong,
                    ),
                  ),
                  UiButton(
                    label: _showGranular ? 'Collapse' : 'Expand',
                    size: UiSize.xs,
                    variant: UiVariant.ghost,
                    onPressed: () =>
                        setState(() => _showGranular = !_showGranular),
                  ),
                ],
              ),
              if (_showGranular) ...[
                UiGap.v(theme.spacing.xs),
                const UiDivider(),
                for (final (key, title, desc) in groups)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: context.uiText.bodyStrong),
                              Text(
                                desc,
                                style: context.uiText.caption.copyWith(
                                  color: theme.colors.foregroundMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        UiSwitch(
                          value: _prefs.subtypeEnabled(key),
                          onChanged: (v) => _toggleSubtype(key, v),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLocalDeskRemindersSection(BuildContext context, UiTheme theme) {
    return AppSettingsSectionBlock(
      title: 'Trading Desk & Local Reminders',
      description:
          'Zero-latency on-device reminders that respect IST weekends & NSE/BSE holidays.',
      children: [
        AppSettingCard(
          title: 'Pre-Market Checklist (${_prefs.preMarketReminderTime} IST)',
          description: 'Review key levels and max daily risk before open.',
          icon: Icons.wb_sunny_outlined,
          control: UiSwitch(
            value: _prefs.preMarketReminderEnabled,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(preMarketReminderEnabled: v),
            ),
          ),
        ),
        AppSettingCard(
          title: 'Post-Market Review (${_prefs.postMarketReminderTime} IST)',
          description: 'Log executions and notes (skips if you already logged today).',
          icon: Icons.menu_book_outlined,
          control: UiSwitch(
            value: _prefs.postMarketReminderEnabled,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(postMarketReminderEnabled: v),
            ),
          ),
        ),
        AppSettingCard(
          title: 'Weekly Reflection (Sun 18:00 IST)',
          description: 'Recap best setups and next week’s playbook.',
          icon: Icons.calendar_today_outlined,
          control: UiSwitch(
            value: _prefs.weeklyReflectionEnabled,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(weeklyReflectionEnabled: v),
            ),
          ),
        ),
        AppSettingCard(
          title: 'Journal Streak Saver (20:30 IST)',
          description: 'Gentle nudge when your 3+ day streak is at risk.',
          icon: Icons.local_fire_department_outlined,
          control: UiSwitch(
            value: _prefs.streakSaverEnabled,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(streakSaverEnabled: v),
            ),
          ),
        ),
        AppSettingCard(
          title: 'Consecutive-Loss Discipline Guard',
          description: 'Pause reminder after 3 consecutive losing trades.',
          icon: Icons.health_and_safety_outlined,
          control: UiSwitch(
            value: _prefs.disciplineNudgeEnabled,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(disciplineNudgeEnabled: v),
            ),
          ),
        ),
        AppSettingCard(
          title: 'Skip IST Weekends & NSE Holidays',
          description: 'Keep trading reminders silent when Indian equity markets are closed.',
          icon: Icons.event_busy_outlined,
          control: UiSwitch(
            value: _prefs.skipMarketHolidays,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(skipMarketHolidays: v),
            ),
          ),
        ),
        AppSettingCard(
          title: 'Occasional Experience Check-ins',
          description: 'Allow respectful in-app rating prompts after milestones.',
          icon: Icons.star_outline_rounded,
          control: UiSwitch(
            value: _prefs.experiencePromptsEnabled,
            onChanged: (v) => _updatePrefsOptimistic(
              _prefs.copyWith(experiencePromptsEnabled: v),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAndroidOemBatteryGuide(BuildContext context, UiTheme theme) {
    const tips = <(String, String)>[
      ('Xiaomi / Redmi / POCO', 'App Info → Autostart ON · Battery saver → No restrictions'),
      ('Samsung', 'App Info → Battery → Unrestricted (remove from Deep sleeping apps)'),
      ('OnePlus', 'App Info → Battery usage → Allow background activity & auto-launch'),
      ('Vivo / iQOO', 'App Info → Battery → Unrestricted · Allow high background power'),
      ('Realme / OPPO', 'App Info → Battery usage → Allow background activity & autostart'),
    ];
    return AppSettingsSectionBlock(
      title: 'Delayed Notifications on Android?',
      description:
          'Some manufacturers pause background alerts to save battery.',
      children: [
        UiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Device battery optimization guide',
                      style: context.uiText.bodyStrong,
                    ),
                  ),
                  UiButton(
                    label: _showOemGuide ? 'Hide' : 'Show tips',
                    size: UiSize.xs,
                    variant: UiVariant.ghost,
                    onPressed: () =>
                        setState(() => _showOemGuide = !_showOemGuide),
                  ),
                ],
              ),
              if (_showOemGuide) ...[
                UiGap.v(theme.spacing.xs),
                for (final (oem, steps) in tips)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(oem, style: context.uiText.bodyStrong),
                        Text(
                          steps,
                          style: context.uiText.caption.copyWith(
                            color: theme.colors.foregroundMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                UiGap.v(theme.spacing.sm),
                UiButton(
                  label: 'Open Android App Info',
                  leadingIcon: Icons.open_in_new_rounded,
                  size: UiSize.sm,
                  variant: UiVariant.outline,
                  onPressed: PushService.instance.openAppInfoSettings,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _FollowedTraderAlertsSheet extends StatefulWidget {
  const _FollowedTraderAlertsSheet({
    required this.repository,
    required this.initialTraders,
  });

  final CommunityRepository repository;
  final List<TraderNotifyPreference> initialTraders;

  @override
  State<_FollowedTraderAlertsSheet> createState() =>
      _FollowedTraderAlertsSheetState();
}

class _FollowedTraderAlertsSheetState
    extends State<_FollowedTraderAlertsSheet> {
  late List<TraderNotifyPreference> _traders;

  @override
  void initState() {
    super.initState();
    _traders = List<TraderNotifyPreference>.from(widget.initialTraders);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    return AppCompactBottomSheet(
      title: 'Followed trader alerts',
      subtitle: '${_traders.length} active bell ${_traders.length == 1 ? 'subscription' : 'subscriptions'}',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_traders.isEmpty)
            Text(
              'No trader bells turned on yet. Tap the bell icon on any trader you follow in Community.',
              style: context.uiText.body.copyWith(color: colors.foregroundMuted),
            )
          else ...[
            for (final pref in _traders)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    UiAvatar(
                      name: pref.displayName.isNotEmpty
                          ? pref.displayName
                          : pref.handle,
                      imageUrl: pref.avatarUrl,
                      size: UiSize.sm,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pref.displayName.isNotEmpty
                                ? pref.displayName
                                : '@${pref.handle}',
                            style: context.uiText.bodyStrong,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${pref.level.label}${pref.isSnoozed ? ' · Snoozed' : ''}',
                            style: context.uiText.caption.copyWith(
                              color: colors.foregroundMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppTraderNotifyBellButton(
                      preference: pref,
                      size: UiSize.xs,
                      onPressed: () async {
                        final updated = await AppTraderNotifySheet.show(
                          context,
                          initial: pref,
                          onSave: widget.repository.setTraderNotifyPreference,
                        );
                        if (updated != null && mounted) {
                          setState(() {
                            _traders = _traders
                                .map(
                                  (t) => t.traderId == updated.traderId
                                      ? updated
                                      : t,
                                )
                                .where(
                                  (t) =>
                                      t.level != TraderNotifyLevel.off ||
                                      t.notifyWorkspaceShares,
                                )
                                .toList();
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
            UiGap.v(context.ui.spacing.md),
            UiButton(
              label: 'Silence all trader bells',
              variant: UiVariant.outline,
              intent: UiIntent.bearish,
              expand: true,
              onPressed: () async {
                await widget.repository.silenceAllTraderAlerts();
                if (!mounted) return;
                setState(() => _traders = const <TraderNotifyPreference>[]);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _ActivePriceAlertsSheet extends StatelessWidget {
  const _ActivePriceAlertsSheet();

  @override
  Widget build(BuildContext context) {
    final repo = WatchlistAlertsRepository.instance;
    return ListenableBuilder(
      listenable: repo,
      builder: (ctx, _) {
        final active = repo.activeAlerts;
        final colors = ctx.ui.colors;
        return AppCompactBottomSheet(
          title: 'Active price alerts',
          subtitle: '${active.length} active watchlist ${active.length == 1 ? 'alert' : 'alerts'}',
          child: active.isEmpty
              ? Text(
                  'No active price alerts yet. Open any ticker in Markets and tap the bell icon to set one.',
                  style: ctx.uiText.body.copyWith(
                    color: colors.foregroundMuted,
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final alert in active)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    alert.symbol,
                                    style: ctx.uiText.bodyStrong,
                                  ),
                                  Text(
                                    '${alert.direction.label} ${alert.targetPrice.toStringAsFixed(2)}'
                                    '${alert.repeat ? ' · Repeat' : ''}',
                                    style: ctx.uiText.caption.copyWith(
                                      color: colors.foregroundMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            UiIconButton(
                              icon: Icons.delete_outline_rounded,
                              tooltip: 'Delete alert',
                              size: UiSize.xs,
                              variant: UiVariant.ghost,
                              onPressed: () => repo.deleteAlert(alert.id),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}
