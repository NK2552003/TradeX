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
  discussions('Discussions'),
  follows('Follows'),
  live('Live'),
  messages('Messages'),
  markets('Markets'),
  billing('Billing'),
  system('System');

  const NotificationInboxFilter(this.label);
  final String label;

  bool matches(CommunityNotificationItem item) {
    final t = item.type;
    return switch (this) {
      all => true,
      following => t.isFollowingAlert,
      replies => t.isReplyOrMention,
      discussions => t.isDiscussionAlert,
      follows => t.isFollowAlert,
      live => t.isLiveAlert,
      messages => t.isMessageAlert,
      markets => t.isMarketAlert,
      billing => t.isSubscriptionAlert,
      system =>
        t == CommunityNotificationType.security ||
            t == CommunityNotificationType.system ||
            t.isSubscriptionAlert ||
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
    CommunityNotificationType.paymentFailed ||
    CommunityNotificationType.subscriptionBadgeRevoked => colors.bearish,
    CommunityNotificationType.liveRoomStarted ||
    CommunityNotificationType.liveRoomReminder => colors.bearish,
    CommunityNotificationType.like ||
    CommunityNotificationType.recordLike => colors.bearish,
    CommunityNotificationType.followerSetup ||
    CommunityNotificationType.followerStrategy ||
    CommunityNotificationType.discussionAcceptedAnswer ||
    CommunityNotificationType.priceAlert ||
    CommunityNotificationType.watchlistMover ||
    CommunityNotificationType.tradeExecution ||
    CommunityNotificationType.subscriptionUpdate ||
    CommunityNotificationType.milestone ||
    CommunityNotificationType.followerMilestone => colors.bullish,
    CommunityNotificationType.marginAlert ||
    CommunityNotificationType.subscriptionExpiringSoon ||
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

    final bool wide = !context.uiRes.isMobile;
    final bool hasAction =
        widget.actionLabel != null && widget.onAction != null;
    final double bannerRadius = context.sz(theme.radii.xl);
    final Widget card = Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: context.uiText.body.copyWith(
          color: colors.foreground,
          decoration: TextDecoration.none,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: isDark ? 0.92 : 0.96),
            borderRadius: BorderRadius.circular(bannerRadius),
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
          child: Stack(
            children: <Widget>[
                Positioned.directional(
                  textDirection: Directionality.of(context),
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: context.sz(3.5),
                  child: ColoredBox(color: accent),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        context.sp(theme.spacing.md) + context.sp(4),
                        context.sp(theme.spacing.sm) + context.sp(2),
                        context.sp(theme.spacing.sm) + context.sp(2),
                        context.sp(theme.spacing.sm) + context.sp(2),
                      ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _NotificationAvatarBadge(
                              item: item,
                              size: context.sz(38),
                            ),
                            SizedBox(width: context.sp(theme.spacing.sm)),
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
                                      fontSize: context.fs(13.5),
                                      color: colors.foreground,
                                    ),
                                  ),
                                  SizedBox(height: context.sp(2)),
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
                            if (hasAction && wide) ...[
                              SizedBox(width: context.sp(theme.spacing.sm)),
                              UiButton(
                                label: widget.actionLabel!,
                                size: UiSize.sm,
                                variant: UiVariant.soft,
                                rounded: true,
                                onPressed: () {
                                  _dismiss();
                                  widget.onAction!();
                                },
                              ),
                            ] else if (thumb != null && thumb.isNotEmpty) ...[
                              SizedBox(width: context.sp(theme.spacing.xs)),
                              ClipRRect(
                                borderRadius: context.radius(theme.radii.sm),
                                child: UiRemoteImage(
                                  url: thumb,
                                  width: context.sz(38),
                                  height: context.sz(38),
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ],
                            SizedBox(width: context.sp(4)),
                            UiIconButton(
                              icon: Icons.close_rounded,
                              tooltip: 'Dismiss notification',
                              size: UiSize.xs,
                              variant: UiVariant.ghost,
                              onPressed: _dismiss,
                            ),
                          ],
                        ),
                        if (hasAction && !wide) ...[
                          SizedBox(height: context.sp(theme.spacing.sm)),
                          UiButton(
                            label: widget.actionLabel!,
                            size: UiSize.md,
                            variant: UiVariant.soft,
                            rounded: true,
                            expand: true,
                            expandOnMobile: true,
                            alignment: Alignment.center,
                            style: UiButtonStyle(
                              height: theme.sizes.minTapTarget,
                            ),
                            onPressed: () {
                              _dismiss();
                              widget.onAction!();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.vertical(
                      bottom: Radius.circular(bannerRadius),
                    ),
                    child: AnimatedBuilder(
                      animation: _progress,
                      builder: (_, _) => LinearProgressIndicator(
                        value: (1.0 - _progress.value).clamp(0.0, 1.0),
                        minHeight: context.sz(2.2),
                        backgroundColor: colors.border.withValues(alpha: 0.25),
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    // Desktop & tablet: float the banner in the top-right corner (clear of the
    // sidebar) with a gentle slide/fade; phones keep the centered top banner.
    final Widget banner = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: wide ? context.sz(400) : context.sz(460),
      ),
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
          borderRadius: BorderRadius.circular(bannerRadius),
          child: reducedMotion
              ? card
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: card,
                ),
        ),
      ),
    );

    return Semantics(
      liveRegion: true,
      button: true,
      label: '$headline. $body. Double tap to open.',
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.sm),
            wide ? context.sp(theme.spacing.md) : context.sp(theme.spacing.xs),
            wide ? context.sp(theme.spacing.md) : context.sp(theme.spacing.sm),
            0,
          ),
          child: Align(
            alignment: wide ? Alignment.topRight : Alignment.topCenter,
            child: reducedMotion
                ? banner
                : TweenAnimationBuilder<double>(
                    key: ValueKey<String>(item.id),
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: theme.motion.slow,
                    curve: Curves.easeOutCubic,
                    builder: (_, t, child) => Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: wide
                            ? Offset(24 * (1 - t), 0)
                            : Offset(0, -16 * (1 - t)),
                        child: child,
                      ),
                    ),
                    child: banner,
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
    final double miniBadgeSize = (size * 0.43).clamp(
      context.sz(16),
      context.sz(22),
    );
    final double miniIconSize = (miniBadgeSize * 0.56).clamp(
      context.sz(9),
      context.sz(13),
    );
    return SizedBox(
      width: size + context.sz(2),
      height: size + context.sz(2),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          base,
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: miniBadgeSize,
              height: miniBadgeSize,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: colors.surface,
                  width: context.sz(1.5),
                ),
              ),
              child: Icon(
                item.icon,
                size: miniIconSize,
                color: colors.onPrimary,
              ),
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
        leading: _NotificationAvatarBadge(item: item, size: ctx.sz(36)),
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
      trailing = AppFollowBellSplitButton(
        isFollowing: item.isFollowingBack,
        handleLabel: actor.displayHandle,
        followLabel: 'Follow back',
        followingLabel: 'Following',
        size: UiSize.sm,
        iconOnly: true,
        iconOnlyOnMobile: true,
        intent: UiIntent.primary,
        preference: traderNotifyPref ??
            TraderNotifyPreference(
              traderId: actor.id,
              displayName: actor.displayName,
              handle: actor.cleanHandle,
              avatarUrl: actor.avatarUrl,
            ),
        onFollowTap: onFollowToggle,
        onNotifyTap: onTraderBellTap,
      );
    } else if (item.type == CommunityNotificationType.liveRoomStarted) {
      trailing = UiButton(
        label: 'Join Live',
        size: UiSize.xs,
        variant: UiVariant.primary,
        intent: UiIntent.bearish,
        onPressed: onTap,
      );
    } else if (item.type == CommunityNotificationType.subscriptionBadgeRevoked ||
        item.type == CommunityNotificationType.paymentFailed) {
      trailing = UiButton(
        label: 'Renew',
        size: UiSize.xs,
        variant: UiVariant.primary,
        intent: UiIntent.bearish,
        onPressed: onTap,
      );
    } else if (item.type == CommunityNotificationType.subscriptionExpiringSoon) {
      trailing = UiButton(
        label: 'Renew',
        size: UiSize.xs,
        variant: UiVariant.soft,
        intent: UiIntent.warning,
        onPressed: onTap,
      );
    } else if (item.type == CommunityNotificationType.subscriptionUpdate) {
      trailing = UiButton(
        label: 'Billing',
        size: UiSize.xs,
        variant: UiVariant.soft,
        intent: UiIntent.bullish,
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
        borderRadius: context.radius(theme.radii.md),
        child: UiRemoteImage(
          url: thumb,
          width: context.sz(44),
          height: context.sz(44),
          fit: BoxFit.cover,
        ),
      );
    }

    final double effectiveTextScale = MediaQuery.textScalerOf(context).scale(1.0);
    final bool stackTrailingBelow =
        trailing != null && effectiveTextScale >= 1.25 && context.uiRes.isMobile;
    final int bodyMaxLines = effectiveTextScale >= 1.25 ? 4 : 3;

    final Color tileBg = isUnread
        ? Color.alphaBlend(accent.withValues(alpha: 0.065), colors.surface)
        : colors.surface;

    final Widget row = Semantics(
      button: true,
      label: '$primaryName $bodyText',
      child: Material(
        color: tileBg,
        child: InkWell(
          onTap: onTap,
          onLongPress: () => _openPeekSheet(context),
          hoverColor: colors.surfaceHover,
          splashColor: accent.withValues(alpha: 0.12),
          highlightColor: accent.withValues(alpha: 0.07),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: context.sz(64),
              minWidth: double.infinity,
            ),
            child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.md),
              vertical: context.sp(theme.spacing.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _NotificationAvatarBadge(item: item, size: context.sz(42)),
                SizedBox(width: context.sp(theme.spacing.sm)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text.rich(
                        TextSpan(
                          style: context.uiText.body.copyWith(
                            fontSize: context.fs(13.5),
                            height: 1.35,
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
                        maxLines: bodyMaxLines,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (item.postSnippet != null &&
                          item.postSnippet!.trim().isNotEmpty &&
                          !bodyText.toLowerCase().contains(
                            item.postSnippet!.trim().toLowerCase(),
                          )) ...[
                        SizedBox(height: context.sp(3)),
                        Text(
                          item.postSnippet!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.uiText.caption.copyWith(
                            color: colors.foregroundSubtle,
                          ),
                        ),
                      ],
                      SizedBox(height: context.sp(theme.spacing.xxs)),
                      Wrap(
                        spacing: context.sp(theme.spacing.xs),
                        runSpacing: context.sp(theme.spacing.xxs),
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            AppTokens.relativeTime(item.createdAt),
                            style: context.uiText.caption.copyWith(
                              fontSize: context.fs(11.5),
                              color: colors.foregroundSubtle,
                            ),
                          ),
                          if (item.type ==
                              CommunityNotificationType.liveRoomStarted)
                            const UiBadge(
                              label: 'LIVE',
                              intent: UiIntent.bearish,
                              variant: UiBadgeVariant.solid,
                              size: UiSize.xs,
                            ),
                          if (item.type ==
                              CommunityNotificationType.security)
                            const UiBadge(
                              label: 'SECURITY',
                              intent: UiIntent.bearish,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          if (item.type ==
                              CommunityNotificationType.subscriptionBadgeRevoked)
                            const UiBadge(
                              label: 'BADGE REMOVED',
                              intent: UiIntent.bearish,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          if (item.type ==
                              CommunityNotificationType.subscriptionExpiringSoon)
                            const UiBadge(
                              label: 'EXPIRING SOON',
                              intent: UiIntent.warning,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          if (item.type ==
                              CommunityNotificationType.paymentFailed)
                            const UiBadge(
                              label: 'PAYMENT FAILED',
                              intent: UiIntent.bearish,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                          if (item.type ==
                              CommunityNotificationType.subscriptionUpdate)
                            const UiBadge(
                              label: 'SUBSCRIPTION',
                              intent: UiIntent.bullish,
                              variant: UiBadgeVariant.soft,
                              size: UiSize.xs,
                            ),
                        ],
                      ),
                      if (stackTrailingBelow) ...[
                        SizedBox(height: context.sp(theme.spacing.xs)),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: trailing,
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null && !stackTrailingBelow) ...[
                  SizedBox(width: context.sp(theme.spacing.xs)),
                  trailing,
                ],
                if (isUnread) ...[
                  SizedBox(width: context.sp(theme.spacing.xs)),
                  Padding(
                    padding: EdgeInsets.only(top: context.sp(6)),
                    child: Container(
                      width: context.sz(8),
                      height: context.sz(8),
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
        padding: EdgeInsets.symmetric(horizontal: context.sp(theme.spacing.lg)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              item.read
                  ? Icons.mark_email_unread_outlined
                  : Icons.mark_email_read_outlined,
              color: colors.primary,
              size: context.sz(20),
            ),
            SizedBox(width: context.sp(theme.spacing.xs)),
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
        padding: EdgeInsets.symmetric(horizontal: context.sp(theme.spacing.lg)),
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
            SizedBox(width: context.sp(theme.spacing.xs)),
            Icon(
              Icons.archive_outlined,
              color: colors.bearish,
              size: context.sz(20),
            ),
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
      onUnfollow: () async {
        await widget.repository.toggleFollow(actor.id);
      },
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
            context.sp(theme.spacing.md),
            context.sp(widget.compactHeader ? theme.spacing.sm : theme.spacing.md),
            context.sp(theme.spacing.xs),
            context.sp(theme.spacing.xs),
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
                          fontSize: context.fs(widget.compactHeader ? 17 : 20),
                          color: colors.foreground,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.repository.unreadNotifications > 0) ...[
                      SizedBox(width: context.sp(theme.spacing.xs)),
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
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.xxs),
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.xs),
          ),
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
              SizedBox(width: context.sp(theme.spacing.xs)),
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
                SizedBox(width: context.sp(theme.spacing.xs)),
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
                SizedBox(width: context.sp(theme.spacing.xs)),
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
            padding: EdgeInsets.fromLTRB(
              context.sp(theme.spacing.md),
              0,
              context.sp(theme.spacing.md),
              context.sp(theme.spacing.xs),
            ),
            child: UiSearchField(
              value: _searchQuery,
              hintText: 'Filter by trader, ticker, or message…',
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),

        // Scrollable category filter pills
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.xxs),
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.xs),
          ),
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
                SizedBox(width: context.sp(theme.spacing.xs)),
              ],
            ],
          ),
        ),
        const UiDivider(),

        // Push opt-in strip (platform-aware copy — never says "browser" on native!)
        if (showPushStrip)
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.sp(theme.spacing.md),
              context.sp(theme.spacing.sm),
              context.sp(theme.spacing.md),
              context.sp(theme.spacing.xxs),
            ),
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
              onClose: () => setState(() => _dismissedPushStrip = true),
              action: UiButton(
                label: _push.status == 'denied'
                    ? (_push.isNativePlatform ? 'Open settings' : 'Retry')
                    : 'Enable',
                size: UiSize.sm,
                variant: UiVariant.primary,
                rounded: true,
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
                      message: err.toString().replaceFirst('Bad state: ', ''),
                      intent: UiIntent.warning,
                    );
                  }
                },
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
                      context.sp(theme.spacing.lg),
                      context.sp(theme.spacing.xxl),
                      context.sp(theme.spacing.lg),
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
                          padding: EdgeInsets.fromLTRB(
                            context.sp(theme.spacing.md),
                            context.sp(theme.spacing.md),
                            context.sp(theme.spacing.md),
                            context.sp(theme.spacing.xxs),
                          ),
                          child: Text(
                            bucketTitle.toUpperCase(),
                            style: context.uiText.caption.copyWith(
                              fontSize: context.fs(11),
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
                            indent: context.sp(theme.spacing.md) +
                                context.sz(42) +
                                context.sp(theme.spacing.sm),
                            color: colors.border.withValues(alpha: 0.45),
                          ),
                        ],
                      ],
                      if (widget.repository.hasMoreNotifications &&
                          allItems.length >= 40)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            context.sp(theme.spacing.md),
                            context.sp(theme.spacing.md),
                            context.sp(theme.spacing.md),
                            context.sp(theme.spacing.xs),
                          ),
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
