import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../features/community/data/community_repository.dart';
import '../../../features/community/models/community_models.dart';
import '../../../features/settings/data/repositories/notification_prefs_repository.dart';
import '../../../features/settings/models/notification_prefs_model.dart';
import '../../flutter-ui/flutter_ui.dart';
import '../../notifications/push_service.dart';
import '../shell/app_compact_bottom_sheet.dart';
import '../theme/app_tokens.dart';
import 'trader_notify_blocks.dart';

/// Filter pills inside the unified [AppNotificationsCenterBody].
enum NotificationInboxFilter {
  all('All'),
  following('Following'),
  replies('Replies & @'),
  follows('Follows'),
  live('Live'),
  messages('Messages'),
  markets('Markets'),
  system('System');

  const NotificationInboxFilter(this.label);
  final String label;

  bool matches(CommunityNotificationItem item) {
    final t = item.type;
    return switch (this) {
      all => true,
      following => t.isFollowingAlert,
      replies => t.isReplyOrMention,
      follows => t.isFollowAlert,
      live => t.isLiveAlert,
      messages => t.isMessageAlert,
      markets => t.isMarketAlert,
      system =>
        t == CommunityNotificationType.security ||
            t == CommunityNotificationType.system ||
            t == CommunityNotificationType.subscriptionUpdate ||
            t == CommunityNotificationType.paymentFailed ||
            t == CommunityNotificationType.affiliateUpdate ||
            t == CommunityNotificationType.exportReady ||
            t == CommunityNotificationType.aiInsight ||
            t == CommunityNotificationType.experienceCheckin ||
            t == CommunityNotificationType.reviewResolved ||
            t == CommunityNotificationType.milestone ||
            t == CommunityNotificationType.followerMilestone ||
            t == CommunityNotificationType.adminQueue,
    };
  }
}

Color _accentForType(CommunityNotificationType type, UiColors colors) {
  return switch (type) {
    CommunityNotificationType.security ||
    CommunityNotificationType.paymentFailed => colors.bearish,
    CommunityNotificationType.liveRoomStarted ||
    CommunityNotificationType.liveRoomReminder => colors.bearish,
    CommunityNotificationType.like ||
    CommunityNotificationType.recordLike => colors.bearish,
    CommunityNotificationType.followerSetup ||
    CommunityNotificationType.followerStrategy ||
    CommunityNotificationType.priceAlert ||
    CommunityNotificationType.watchlistMover ||
    CommunityNotificationType.tradeExecution ||
    CommunityNotificationType.milestone ||
    CommunityNotificationType.followerMilestone => colors.bullish,
    CommunityNotificationType.marginAlert ||
    CommunityNotificationType.experienceCheckin ||
    CommunityNotificationType.reviewResolved => colors.warning,
    CommunityNotificationType.marketBrief ||
    CommunityNotificationType.tickerNews ||
    CommunityNotificationType.aiInsight => colors.info,
    _ => colors.primary,
  };
}

/// Top-floating glassmorphic live notification banner rendered below the status
/// bar / Dynamic Island for incoming foreground push & realtime notifications.
///
/// Auto-dismisses after [duration] (default 4.5s) with a subtle hairline
/// progress bar that pauses while the user touches/holds the banner. Supports
/// swipe-up dismissal, direct tap routing, optional quick CTA button, reduced
/// motion, and text scaling.
class AppLiveNotificationBanner extends StatefulWidget {
  const AppLiveNotificationBanner({
    super.key,
    required this.item,
    required this.onTap,
    required this.onDismiss,
    this.duration = const Duration(milliseconds: 4500),
    this.actionLabel,
    this.onAction,
  });

  final CommunityNotificationItem item;
  final VoidCallback onTap;
  final VoidCallback onDismiss;
  final Duration duration;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<AppLiveNotificationBanner> createState() =>
      _AppLiveNotificationBannerState();
}

class _AppLiveNotificationBannerState extends State<AppLiveNotificationBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _progress = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_dismissed) {
          _dismiss();
        }
      })
      ..forward();
  }

  @override
  void didUpdateWidget(covariant AppLiveNotificationBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _dismissed = false;
      _progress
        ..duration = widget.duration
        ..forward(from: 0);
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final item = widget.item;
    final accent = _accentForType(item.type, colors);
    final headline = (item.title != null && item.title!.trim().isNotEmpty)
        ? item.title!.trim()
        : (item.actor?.displayName ?? 'AlphaJournal');
    final body = (item.body != null && item.body!.trim().isNotEmpty)
        ? item.body!.trim()
        : item.label;
    final thumb = item.thumbnailUrl;

    final Widget card = Container(
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: isDark ? 0.90 : 0.95),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.36 : 0.28),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.44 : 0.14),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: [
                _NotificationAvatarBadge(item: item, size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.uiText.bodyStrong.copyWith(
                          fontSize: 13.5,
                          color: colors.foreground,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.actionLabel != null && widget.onAction != null) ...[
                  const SizedBox(width: 8),
                  UiButton(
                    label: widget.actionLabel!,
                    size: UiSize.xs,
                    variant: UiVariant.soft,
                    onPressed: () {
                      _dismiss();
                      widget.onAction!();
                    },
                  ),
                ] else if (thumb != null && thumb.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: UiRemoteImage(
                      url: thumb,
                      width: 38,
                      height: 38,
                      fit: BoxFit.cover,
                    ),
                  ),
                ],
                const SizedBox(width: 2),
                UiIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Dismiss notification',
                  size: UiSize.xs,
                  variant: UiVariant.ghost,
                  onPressed: _dismiss,
                ),
              ],
            ),
          ),
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(20),
            ),
            child: AnimatedBuilder(
              animation: _progress,
              builder: (_, _) => LinearProgressIndicator(
                value: (1.0 - _progress.value).clamp(0.0, 1.0),
                minHeight: 2.2,
                backgroundColor: colors.border.withValues(alpha: 0.25),
                valueColor: AlwaysStoppedAnimation<Color>(accent),
              ),
            ),
          ),
        ],
      ),
    );

    return Semantics(
      liveRegion: true,
      button: true,
      label: '$headline. $body. Double tap to open.',
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: GestureDetector(
                onTap: () {
                  _dismiss();
                  widget.onTap();
                },
                onPanDown: (_) => _progress.stop(),
                onPanCancel: () {
                  if (!_dismissed && mounted) _progress.forward();
                },
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) < -180) {
                    _dismiss();
                  } else if (!_dismissed && mounted) {
                    _progress.forward();
                  }
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: reducedMotion
                      ? card
                      : BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: card,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationAvatarBadge extends StatelessWidget {
  const _NotificationAvatarBadge({
    required this.item,
    this.size = 42,
  });

  final CommunityNotificationItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final accent = _accentForType(item.type, colors);
    final actor = item.actor;
    final hasStacked =
        actor != null &&
        item.actorCount > 1 &&
        item.secondaryAvatarUrls.isNotEmpty;

    Widget base;
    if (actor == null) {
      base = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.14),
          shape: BoxShape.circle,
          border: Border.all(color: accent.withValues(alpha: 0.28)),
        ),
        child: Icon(item.icon, size: size * 0.48, color: accent),
      );
    } else if (hasStacked) {
      final mini = size * 0.68;
      base = SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              child: UiAvatar(
                name: 'Trader',
                imageUrl: item.secondaryAvatarUrls.first,
                diameter: mini,
              ),
            ),
            Positioned(
              bottom: 0,
              right: 0,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.surface, width: 1.5),
                ),
                child: UiAvatar(
                  name: actor.displayName,
                  imageUrl: actor.avatarUrl,
                  diameter: mini,
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      base = UiAvatar(
        name: actor.displayName,
        imageUrl: actor.avatarUrl,
        diameter: size,
      );
    }

    if (actor == null) return base;
    return SizedBox(
      width: size + 2,
      height: size + 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          base,
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                border: Border.all(color: colors.surface, width: 1.5),
              ),
              child: Icon(item.icon, size: 10, color: colors.onPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive notification inbox tile with stacked dual avatars, thumbnail,
/// swipe-right read/unread toggle, swipe-left archive + Undo, long-press peek
/// sheet, and inline contextual CTA (`Follow Back` ↔ Bell / `Join Live` /
/// `Rate App`).
class AppNotificationTile extends StatelessWidget {
  const AppNotificationTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onToggleRead,
    this.onArchive,
    this.onFollowToggle,
    this.onTraderBellTap,
    this.traderNotifyPref,
    this.onSnoozeTrader,
  });

  final CommunityNotificationItem item;
  final VoidCallback onTap;
  final VoidCallback? onToggleRead;
  final VoidCallback? onArchive;
  final VoidCallback? onFollowToggle;
  final VoidCallback? onTraderBellTap;
  final TraderNotifyPreference? traderNotifyPref;
  final VoidCallback? onSnoozeTrader;

  void _openPeekSheet(BuildContext context) {
    HapticFeedback.mediumImpact();
    AppCompactBottomSheet.show<void>(
      context,
      barrierLabel: 'Close notification actions',
      builder: (ctx) => AppCompactBottomSheet(
        leading: _NotificationAvatarBadge(item: item, size: 36),
        title: item.title?.trim().isNotEmpty == true
            ? item.title!
            : (item.actor?.displayName ?? 'AlphaJournal'),
        subtitle: AppTokens.relativeTime(item.createdAt),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if ((item.body ?? item.postSnippet)?.trim().isNotEmpty == true) ...[
              Text(
                (item.body ?? item.postSnippet)!.trim(),
                style: ctx.uiText.body.copyWith(
                  color: ctx.ui.colors.foregroundMuted,
                ),
              ),
              UiGap.v(ctx.ui.spacing.md),
            ],
            UiButton(
              label: 'Open',
              leadingIcon: Icons.open_in_new_rounded,
              variant: UiVariant.primary,
              expand: true,
              onPressed: () {
                Navigator.of(ctx).pop();
                onTap();
              },
            ),
            if (onToggleRead != null) ...[
              UiGap.v(ctx.ui.spacing.xs),
              UiButton(
                label: item.read ? 'Mark as unread' : 'Mark as read',
                leadingIcon: item.read
                    ? Icons.mark_email_unread_outlined
                    : Icons.mark_email_read_outlined,
                variant: UiVariant.outline,
                expand: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onToggleRead!();
                },
              ),
            ],
            if (item.actor != null && onTraderBellTap != null) ...[
              UiGap.v(ctx.ui.spacing.xs),
              UiButton(
                label: 'Customize alerts for ${item.actor!.displayHandle}',
                leadingIcon: Icons.notifications_active_outlined,
                variant: UiVariant.outline,
                expand: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onTraderBellTap!();
                },
              ),
            ],
            if (item.actor != null && onSnoozeTrader != null) ...[
              UiGap.v(ctx.ui.spacing.xs),
              UiButton(
                label: 'Snooze ${item.actor!.displayHandle} for 7 days',
                leadingIcon: Icons.notifications_paused_outlined,
                variant: UiVariant.ghost,
                expand: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onSnoozeTrader!();
                },
              ),
            ],
            if (onArchive != null) ...[
              UiGap.v(ctx.ui.spacing.xs),
              UiButton(
                label: 'Archive notification',
                leadingIcon: Icons.archive_outlined,
                variant: UiVariant.ghost,
                expand: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onArchive!();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final isUnread = !item.read;
    final accent = _accentForType(item.type, colors);
    final actor = item.actor;
    final othersCount = item.actorCount > 1 ? item.actorCount - 1 : 0;
    final primaryName = actor != null
        ? (othersCount > 0
              ? '${actor.displayName} and $othersCount ${othersCount == 1 ? 'other' : 'others'}'
              : actor.displayName)
        : (item.title?.trim().isNotEmpty == true
              ? item.title!.trim()
              : 'AlphaJournal');
    final bodyText = actor != null
        ? (item.body?.trim().isNotEmpty == true ? item.body!.trim() : item.label)
        : (item.body?.trim().isNotEmpty == true ? item.body!.trim() : item.label);
    final thumb = item.thumbnailUrl;

    Widget? trailing;
    if (item.type.isFollowAlert && actor != null && onFollowToggle != null) {
      if (item.isFollowingBack && onTraderBellTap != null) {
        trailing = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTraderNotifyBellButton(
              preference: traderNotifyPref ??
                  TraderNotifyPreference(
                    traderId: actor.id,
                    displayName: actor.displayName,
                    handle: actor.cleanHandle,
                    avatarUrl: actor.avatarUrl,
                  ),
              size: UiSize.xs,
              onPressed: onTraderBellTap,
            ),
          ],
        );
      } else {
        trailing = UiButton(
          label: item.isFollowingBack ? 'Following' : 'Follow back',
          size: UiSize.xs,
          variant: item.isFollowingBack ? UiVariant.outline : UiVariant.primary,
          onPressed: onFollowToggle,
        );
      }
    } else if (item.type == CommunityNotificationType.liveRoomStarted) {
      trailing = UiButton(
        label: 'Join Live',
        size: UiSize.xs,
        variant: UiVariant.primary,
        intent: UiIntent.bearish,
        onPressed: onTap,
      );
    } else if (item.type == CommunityNotificationType.experienceCheckin) {
      trailing = UiButton(
        label: 'Rate',
        size: UiSize.xs,
        variant: UiVariant.soft,
        intent: UiIntent.warning,
        onPressed: onTap,
      );
    } else if (thumb != null && thumb.isNotEmpty) {
      trailing = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: UiRemoteImage(
          url: thumb,
          width: 44,
          height: 44,
          fit: BoxFit.cover,
        ),
      );
    }

    final Widget row = Material(
      color: isUnread
          ? accent.withValues(alpha: 0.065)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: () => _openPeekSheet(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _NotificationAvatarBadge(item: item, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text.rich(
                        TextSpan(
                          style: context.uiText.body.copyWith(
                            fontSize: 13.5,
                            height: 1.32,
                            color: colors.foreground,
                          ),
                          children: [
                            TextSpan(
                              text: primaryName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            TextSpan(
                              text: ' $bodyText',
                              style: TextStyle(
                                color: isUnread
                                    ? colors.foreground.withValues(alpha: 0.92)
                                    : colors.foregroundMuted,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (item.postSnippet != null &&
                          item.postSnippet!.trim().isNotEmpty &&
                          !bodyText.toLowerCase().contains(
                            item.postSnippet!.trim().toLowerCase(),
                          )) ...[
                        const SizedBox(height: 3),
                        Text(
                          item.postSnippet!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.uiText.caption.copyWith(
                            color: colors.foregroundSubtle,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Text(
                            AppTokens.relativeTime(item.createdAt),
                            style: context.uiText.caption.copyWith(
                              fontSize: 11.5,
                              color: colors.foregroundSubtle,
                            ),
                          ),
                          if (item.type ==
                              CommunityNotificationType.liveRoomStarted) ...[
                            const SizedBox(width: 6),
                            const UiBadge(
                              label: 'LIVE',
                              intent: UiIntent.bearish,
                              variant: UiBadgeVariant.solid,
                              size: UiSize.xs,
                            ),
                          ],
                          if (item.type ==
                              CommunityNotificationType.security) ...[
                            const SizedBox(width: 6),
                            const UiBadge(
                              label: 'SECURITY',
                              intent: UiIntent.bearish,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  trailing,
                ],
                if (isUnread) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    if (onToggleRead == null && onArchive == null) return row;

    return Dismissible(
      key: ValueKey<String>('notif-tile-${item.id}'),
      direction: (onToggleRead != null && onArchive != null)
          ? DismissDirection.horizontal
          : (onArchive != null
                ? DismissDirection.endToStart
                : DismissDirection.startToEnd),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          onToggleRead?.call();
          return false; // Snap back after toggling read/unread.
        }
        onArchive?.call();
        return false; // Repository state removes archived item optimistically.
      },
      background: Container(
        color: colors.primary.withValues(alpha: 0.16),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              item.read
                  ? Icons.mark_email_unread_outlined
                  : Icons.mark_email_read_outlined,
              color: colors.primary,
              size: 20,
            ),
            const SizedBox(width: 6),
            Text(
              item.read ? 'Unread' : 'Read',
              style: context.uiText.caption.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      secondaryBackground: Container(
        color: colors.bearish.withValues(alpha: 0.16),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Archive',
              style: context.uiText.caption.copyWith(
                color: colors.bearish,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.archive_outlined, color: colors.bearish, size: 20),
          ],
        ),
      ),
      child: row,
    );
  }
}

/// Single authoritative Notification Center body shared by BOTH
/// `AppGlobalNotificationsPage` and `AppNotificationsOverlay`.
///
/// Renders zero hardcoded/fake sample alerts: reads strictly from
/// [CommunityRepository.notifications].
class AppNotificationsCenterBody extends StatefulWidget {
  const AppNotificationsCenterBody({
    super.key,
    required this.repository,
    required this.onItemTap,
    this.onOpenSettings,
    this.onClose,
    this.compactHeader = false,
    this.bottomPadding = 24,
    this.pushService,
  });

  final CommunityRepository repository;
  final ValueChanged<CommunityNotificationItem> onItemTap;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onClose;
  final bool compactHeader;
  final double bottomPadding;
  final PushService? pushService;

  @override
  State<AppNotificationsCenterBody> createState() =>
      _AppNotificationsCenterBodyState();
}

class _AppNotificationsCenterBodyState
    extends State<AppNotificationsCenterBody> {
  NotificationInboxFilter _filter = NotificationInboxFilter.all;
  bool _unreadOnly = false;
  bool _searchOpen = false;
  bool _refreshing = false;
  bool _dismissedPushStrip = false;
  String? _errorMessage;
  String _searchQuery = '';
  late final PushService _push;

  @override
  void initState() {
    super.initState();
    _push = widget.pushService ?? PushService.instance;
    widget.repository.addListener(_onChanged);
    _push.addListener(_onChanged);
    NotificationPrefsRepositoryImpl.instance.notifier.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.repository.removeListener(_onChanged);
    _push.removeListener(_onChanged);
    NotificationPrefsRepositoryImpl.instance.notifier.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _errorMessage = null;
    });
    try {
      await widget.repository.fetchNotificationsFromSupabase();
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Could not refresh notifications.');
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  List<CommunityNotificationItem> _filteredItems() {
    final query = _searchQuery.trim().toLowerCase();
    return widget.repository.notifications.where((item) {
      if (!_filter.matches(item)) return false;
      if (_unreadOnly && item.read) return false;
      if (query.isNotEmpty) {
        final hay = [
          item.title ?? '',
          item.body ?? '',
          item.postSnippet ?? '',
          item.actor?.displayName ?? '',
          item.actor?.handle ?? '',
          item.label,
        ].join(' ').toLowerCase();
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList(growable: false);
  }

  List<(String label, List<CommunityNotificationItem> items)> _bucketByTime(
    List<CommunityNotificationItem> items,
  ) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final weekStart = todayStart.subtract(const Duration(days: 7));
    final monthStart = todayStart.subtract(const Duration(days: 30));

    final fresh = <CommunityNotificationItem>[];
    final today = <CommunityNotificationItem>[];
    final week = <CommunityNotificationItem>[];
    final month = <CommunityNotificationItem>[];
    final earlier = <CommunityNotificationItem>[];

    for (final item in items) {
      final local = item.createdAt.toLocal();
      if (!item.read && now.difference(local).inHours < 6) {
        fresh.add(item);
      } else if (!local.isBefore(todayStart)) {
        today.add(item);
      } else if (!local.isBefore(weekStart)) {
        week.add(item);
      } else if (!local.isBefore(monthStart)) {
        month.add(item);
      } else {
        earlier.add(item);
      }
    }
    return <(String, List<CommunityNotificationItem>)>[
      if (fresh.isNotEmpty) ('New', fresh),
      if (today.isNotEmpty) ('Today', today),
      if (week.isNotEmpty) ('This Week', week),
      if (month.isNotEmpty) ('This Month', month),
      if (earlier.isNotEmpty) ('Earlier', earlier),
    ];
  }

  Future<void> _toggleFocusMode(NotificationPrefsModel prefs) async {
    final active = prefs.isFocusModeActive();
    try {
      await NotificationPrefsRepositoryImpl.instance.setFocusMode(
        active ? null : const Duration(hours: 2),
      );
      if (!mounted) return;
      UiToast.show(
        context,
        title: active ? 'Focus Mode Off' : 'Desk Focus Mode On',
        message: active
            ? 'All notification banners are active again.'
            : 'Active for 2h. Price & security alerts stay active.',
        intent: active ? UiIntent.neutral : UiIntent.info,
      );
    } catch (_) {}
  }

  Future<void> _archiveWithUndo(CommunityNotificationItem item) async {
    await widget.repository.archiveNotification(item.id);
    if (!mounted) return;
    UiToast.show(
      context,
      title: 'Archived',
      message: 'Notification moved out of your inbox.',
      actionLabel: 'Undo',
      onAction: () => widget.repository.restoreNotification(item.id),
    );
  }

  Future<void> _openBellSheetForActor(CommunityAuthor actor) async {
    final pref = await widget.repository.loadTraderNotifyPreference(
      actor.id,
      displayName: actor.displayName,
      handle: actor.cleanHandle,
      avatarUrl: actor.avatarUrl,
    );
    if (!mounted) return;
    await AppTraderNotifySheet.show(
      context,
      initial: pref,
      pushDisabledHint: _push.isConfigured && _push.status != 'subscribed',
      onEnablePush: _push.enable,
      onSave: widget.repository.setTraderNotifyPreference,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final allItems = widget.repository.notifications;
    final filtered = _filteredItems();
    final buckets = _bucketByTime(filtered);
    final prefs = NotificationPrefsRepositoryImpl.instance.cachedPreferences;
    final focusActive = prefs.isFocusModeActive();
    final unreadInTab =
        filtered.where((n) => !n.read).map((n) => n.id).toList(growable: false);
    final showPushStrip =
        !_dismissedPushStrip &&
        _push.isConfigured &&
        (_push.status == 'default' || _push.status == 'denied');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top header toolbar
        Padding(
          padding: EdgeInsets.fromLTRB(
            14,
            widget.compactHeader ? 10 : 14,
            8,
            6,
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'Notifications',
                        style: context.uiText.bodyStrong.copyWith(
                          fontSize: widget.compactHeader ? 17 : 20,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.repository.unreadNotifications > 0) ...[
                      const SizedBox(width: 8),
                      UiBadge.count(widget.repository.unreadNotifications),
                    ],
                  ],
                ),
              ),
              UiIconButton(
                icon: _searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
                tooltip: _searchOpen ? 'Hide search' : 'Search notifications',
                size: UiSize.sm,
                variant: UiVariant.ghost,
                onPressed: () {
                  setState(() {
                    _searchOpen = !_searchOpen;
                    if (!_searchOpen) _searchQuery = '';
                  });
                },
              ),
              if (widget.onOpenSettings != null)
                UiIconButton(
                  icon: Icons.tune_rounded,
                  tooltip: 'Notification settings',
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: widget.onOpenSettings,
                ),
              if (widget.onClose != null)
                UiIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close notifications',
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: widget.onClose,
                ),
            ],
          ),
        ),

        // Quick utility chips: Unread only · Desk Focus Mode · Mark tab read · Archive read
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
          child: Row(
            children: [
              UiBadge(
                label: 'Unread only',
                icon: _unreadOnly
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                intent: _unreadOnly ? UiIntent.primary : UiIntent.neutral,
                variant:
                    _unreadOnly ? UiBadgeVariant.solid : UiBadgeVariant.outline,
                size: UiSize.sm,
                onTap: () => setState(() => _unreadOnly = !_unreadOnly),
              ),
              const SizedBox(width: 8),
              UiBadge(
                label: focusActive ? 'Focus ON (2h)' : 'Desk Focus',
                icon: focusActive
                    ? Icons.do_not_disturb_on_rounded
                    : Icons.do_not_disturb_on_outlined,
                intent: focusActive ? UiIntent.info : UiIntent.neutral,
                variant:
                    focusActive ? UiBadgeVariant.solid : UiBadgeVariant.outline,
                size: UiSize.sm,
                onTap: () => _toggleFocusMode(prefs),
              ),
              if (unreadInTab.isNotEmpty) ...[
                const SizedBox(width: 8),
                UiBadge(
                  label: _filter == NotificationInboxFilter.all
                      ? 'Mark all read'
                      : 'Mark tab read',
                  icon: Icons.done_all_rounded,
                  variant: UiBadgeVariant.soft,
                  size: UiSize.sm,
                  onTap: () =>
                      widget.repository.markNotificationsReadByIds(unreadInTab),
                ),
              ],
              if (allItems.any((n) => n.read)) ...[
                const SizedBox(width: 8),
                UiBadge(
                  label: 'Archive read',
                  icon: Icons.archive_outlined,
                  variant: UiBadgeVariant.ghost,
                  size: UiSize.sm,
                  onTap: () => widget.repository.archiveReadNotifications(),
                ),
              ],
            ],
          ),
        ),

        // Collapsible search field
        if (_searchOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: UiSearchField(
              value: _searchQuery,
              hintText: 'Filter by trader, ticker, or message…',
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),

        // Scrollable category filter pills
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
          child: Row(
            children: [
              for (final filter in NotificationInboxFilter.values) ...[
                Builder(
                  builder: (_) {
                    final selected = _filter == filter;
                    final unread = allItems
                        .where((n) => !n.read && filter.matches(n))
                        .length;
                    final label = unread > 0 && filter != NotificationInboxFilter.all
                        ? '${filter.label} · $unread'
                        : filter.label;
                    return UiBadge(
                      label: label,
                      intent: selected ? UiIntent.primary : UiIntent.neutral,
                      variant: selected
                          ? UiBadgeVariant.solid
                          : UiBadgeVariant.soft,
                      size: UiSize.sm,
                      onTap: () => setState(() => _filter = filter),
                    );
                  },
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        const UiDivider(),

        // Push opt-in strip (platform-aware copy — never says "browser" on native!)
        if (showPushStrip)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: UiCallout(
              intent: _push.status == 'denied' ? UiIntent.warning : UiIntent.info,
              title: _push.status == 'denied'
                  ? 'Notifications blocked on this device'
                  : (_push.isNativePlatform
                        ? 'Turn on mobile push notifications'
                        : 'Turn on web push notifications'),
              message: _push.status == 'denied'
                  ? (_push.isNativePlatform
                        ? 'Allow AlphaJournal in device settings for lock-screen alerts.'
                        : 'Allow notifications in your browser site settings.')
                  : 'Get instant alerts from followed traders, live rooms, and price targets.',
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UiButton(
                    label: _push.status == 'denied'
                        ? (_push.isNativePlatform ? 'Open settings' : 'Retry')
                        : 'Enable',
                    size: UiSize.xs,
                    variant: UiVariant.primary,
                    loading: _push.busy,
                    onPressed: () async {
                      if (_push.status == 'denied' && _push.isNativePlatform) {
                        await _push.openSystemNotificationSettings();
                        return;
                      }
                      try {
                        await _push.enable();
                      } catch (err) {
                        if (!context.mounted) return;
                        UiToast.show(
                          context,
                          title: 'Notifications unavailable',
                          message: err
                              .toString()
                              .replaceFirst('Bad state: ', ''),
                          intent: UiIntent.warning,
                        );
                      }
                    },
                  ),
                  const SizedBox(width: 4),
                  UiIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Dismiss',
                    size: UiSize.xs,
                    variant: UiVariant.ghost,
                    onPressed: () =>
                        setState(() => _dismissedPushStrip = true),
                  ),
                ],
              ),
            ),
          ),

        // Main inbox list
        Expanded(
          child: _errorMessage != null && filtered.isEmpty
              ? Center(
                  child: UiEmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'Couldn’t load notifications',
                    message: _errorMessage!,
                    actionLabel: 'Retry',
                    onActionPressed: _refresh,
                  ),
                )
              : filtered.isEmpty
              ? RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      20,
                      48,
                      20,
                      widget.bottomPadding,
                    ),
                    children: [
                      UiEmptyState(
                        icon: _unreadOnly
                            ? Icons.mark_email_read_outlined
                            : Icons.notifications_none_rounded,
                        title: _unreadOnly
                            ? 'No unread notifications'
                            : (_filter == NotificationInboxFilter.all
                                  ? 'You’re all caught up'
                                  : 'No ${_filter.label.toLowerCase()} alerts yet'),
                        message: _filter == NotificationInboxFilter.following
                            ? 'Tap the bell icon on any trader you follow to get notified when they post or go live.'
                            : 'New activity from followed traders, live rooms, watchlists, and messages will appear here.',
                        actionLabel: _unreadOnly
                            ? 'Show all'
                            : (_filter != NotificationInboxFilter.all
                                  ? 'View all alerts'
                                  : 'Refresh'),
                        onActionPressed: _unreadOnly
                            ? () => setState(() => _unreadOnly = false)
                            : (_filter != NotificationInboxFilter.all
                                  ? () => setState(
                                      () =>
                                          _filter = NotificationInboxFilter.all,
                                    )
                                  : _refresh),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.only(bottom: widget.bottomPadding),
                    children: [
                      for (final (bucketTitle, bucketItems) in buckets) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                          child: Text(
                            bucketTitle.toUpperCase(),
                            style: context.uiText.caption.copyWith(
                              fontSize: 11,
                              letterSpacing: 0.6,
                              fontWeight: FontWeight.w700,
                              color: colors.foregroundSubtle,
                            ),
                          ),
                        ),
                        for (final item in bucketItems) ...[
                          AppNotificationTile(
                            item: item,
                            onTap: () => widget.onItemTap(item),
                            onToggleRead: () => item.read
                                ? widget.repository.markNotificationUnread(
                                    item.id,
                                  )
                                : widget.repository.markNotificationRead(
                                    item.id,
                                  ),
                            onArchive: () => _archiveWithUndo(item),
                            onFollowToggle: item.actor == null
                                ? null
                                : () => widget.repository
                                      .toggleFollowFromNotification(item),
                            traderNotifyPref: item.actor == null
                                ? null
                                : widget.repository.traderNotifyPreferenceFor(
                                    item.actor!.id,
                                    displayName: item.actor!.displayName,
                                    handle: item.actor!.cleanHandle,
                                    avatarUrl: item.actor!.avatarUrl,
                                  ),
                            onTraderBellTap: item.actor == null
                                ? null
                                : () => _openBellSheetForActor(item.actor!),
                            onSnoozeTrader: item.actor == null
                                ? null
                                : () async {
                                    await widget.repository.snoozeTraderAlerts(
                                      item.actor!.id,
                                    );
                                    if (!context.mounted) return;
                                    UiToast.show(
                                      context,
                                      title: 'Alerts snoozed',
                                      message:
                                          'Snoozed ${item.actor!.displayHandle} for 7 days.',
                                    );
                                  },
                          ),
                          Divider(
                            height: 1,
                            thickness: 0.5,
                            indent: 68,
                            color: colors.border.withValues(alpha: 0.45),
                          ),
                        ],
                      ],
                      if (widget.repository.hasMoreNotifications &&
                          allItems.length >= 40)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                          child: UiButton(
                            label: 'Load earlier notifications',
                            variant: UiVariant.outline,
                            size: UiSize.sm,
                            loading: widget.repository.loadingMoreNotifications,
                            onPressed: widget.repository.loadMoreNotifications,
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
