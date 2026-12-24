import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../features/watchlists/data/watchlist_alerts_repository.dart';
import '../../flutter-ui/flutter_ui.dart';
import '../shell/app_compact_bottom_sheet.dart';
import '../theme/app_tokens.dart';

/// Per-followed-trader notification level stored in `community_follows.notify_level`.
enum TraderNotifyLevel {
  off('off', 'Off', 'No post alerts from this trader'),
  highlights(
    'highlights',
    'Highlights',
    'Trade setups, polls, and articles only',
  ),
  all('all', 'All posts', 'Every new post, thread, poll, and chart');

  const TraderNotifyLevel(this.wireValue, this.label, this.description);
  final String wireValue;
  final String label;
  final String description;

  static TraderNotifyLevel fromWire(String? raw) {
    return switch ((raw ?? '').trim().toLowerCase()) {
      'all' => TraderNotifyLevel.all,
      'highlights' => TraderNotifyLevel.highlights,
      _ => TraderNotifyLevel.off,
    };
  }
}

/// Complete per-trader notification preference snapshot.
@immutable
class TraderNotifyPreference {
  const TraderNotifyPreference({
    required this.traderId,
    this.displayName = '',
    this.handle = '',
    this.avatarUrl,
    this.level = TraderNotifyLevel.off,
    this.notifyLive = true,
    this.notifyWorkspaceShares = false,
    this.mutedUntil,
  });

  final String traderId;
  final String displayName;
  final String handle;
  final String? avatarUrl;
  final TraderNotifyLevel level;
  final bool notifyLive;
  final bool notifyWorkspaceShares;
  final DateTime? mutedUntil;

  bool get isSnoozed =>
      mutedUntil != null && mutedUntil!.toUtc().isAfter(DateTime.now().toUtc());

  bool get isActive =>
      !isSnoozed && (level != TraderNotifyLevel.off || notifyWorkspaceShares);

  TraderNotifyPreference copyWith({
    String? displayName,
    String? handle,
    String? avatarUrl,
    TraderNotifyLevel? level,
    bool? notifyLive,
    bool? notifyWorkspaceShares,
    DateTime? mutedUntil,
    bool clearMutedUntil = false,
  }) {
    return TraderNotifyPreference(
      traderId: traderId,
      displayName: displayName ?? this.displayName,
      handle: handle ?? this.handle,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      level: level ?? this.level,
      notifyLive: notifyLive ?? this.notifyLive,
      notifyWorkspaceShares:
          notifyWorkspaceShares ?? this.notifyWorkspaceShares,
      mutedUntil: clearMutedUntil ? null : (mutedUntil ?? this.mutedUntil),
    );
  }
}

/// Accessible >= 44×44dp notification bell toggle rendered next to Follow /
/// Following controls on trader profiles, cards, and follow lists.
class AppTraderNotifyBellButton extends StatelessWidget {
  const AppTraderNotifyBellButton({
    super.key,
    required this.preference,
    required this.onPressed,
    this.size = UiSize.sm,
    this.compact = false,
  });

  final TraderNotifyPreference preference;
  final VoidCallback? onPressed;
  final UiSize size;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isSnoozed = preference.isSnoozed;
    final isAll = !isSnoozed && preference.level == TraderNotifyLevel.all;
    final isHighlights =
        !isSnoozed && preference.level == TraderNotifyLevel.highlights;
    final isActive = isAll || isHighlights;

    final IconData icon = isSnoozed
        ? Icons.notifications_paused_outlined
        : isAll
            ? Icons.notifications_active_rounded
            : isHighlights
                ? Icons.notifications_rounded
                : Icons.notifications_none_rounded;

    final String tooltip = isSnoozed
        ? 'Alerts snoozed for @${preference.handle.isEmpty ? 'trader' : preference.handle}'
        : isAll
            ? 'All post alerts on — tap to customize'
            : isHighlights
                ? 'Highlight alerts on — tap to customize'
                : 'Turn on post alerts for this trader';

    return Semantics(
      button: true,
      label: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Center(
          child: UiIconButton(
            icon: icon,
            tooltip: tooltip,
            size: size,
            variant: isActive ? UiVariant.soft : UiVariant.outline,
            intent: isSnoozed
                ? UiIntent.warning
                : (isActive ? UiIntent.primary : null),
            onPressed: onPressed,
          ),
        ),
      ),
    );
  }
}

/// Unified YouTube-style split toggle combining a left rounded notification
/// bell icon, a hairline vertical divider, and a right rounded Following
/// control inside one capsule.
///
/// - When `isFollowing == false`: renders a single rounded Follow / Subscribe
///   pill (icon-only on mobile when [iconOnlyOnMobile] is true).
/// - When `isFollowing == true` and [onNotifyTap] is provided: renders ONE
///   combined pill `[ 🔔 | Following ]` (or `[ 🔔 | ✓ ]` on mobile when
///   [iconOnlyOnMobile] is true) so the bell and follow states match perfectly.
class AppFollowBellSplitButton extends StatelessWidget {
  const AppFollowBellSplitButton({
    super.key,
    required this.isFollowing,
    required this.onFollowTap,
    this.preference,
    this.onNotifyTap,
    this.handleLabel = '',
    this.followLabel = 'Follow',
    this.followingLabel = 'Following',
    this.followIcon,
    this.followingIcon,
    this.size = UiSize.sm,
    this.outlinedFollow = false,
    this.iconOnly = false,
    this.iconOnlyOnMobile = true,
    this.loading = false,
    this.expand = false,
    this.intent,
  });

  final bool isFollowing;
  final VoidCallback? onFollowTap;
  final TraderNotifyPreference? preference;
  final VoidCallback? onNotifyTap;
  final String handleLabel;
  final String followLabel;
  final String followingLabel;
  final IconData? followIcon;
  final IconData? followingIcon;
  final UiSize size;
  final bool outlinedFollow;
  final bool iconOnly;
  final bool iconOnlyOnMobile;
  final bool loading;
  final bool expand;
  final UiIntent? intent;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final bool isMobile = context.uiRes.isMobile;
    final bool compactIcons = (iconOnly || (iconOnlyOnMobile && isMobile)) && !expand;

    final double pillHeight = size.height(context);
    final double iconSize = switch (size) {
      UiSize.xs => context.sz(16),
      UiSize.sm => context.sz(17),
      UiSize.md => context.sz(18),
      UiSize.lg => context.sz(20),
      UiSize.xl => context.sz(22),
    };
    final double fontSize = switch (size) {
      UiSize.xs => context.fs(12.5),
      UiSize.sm => context.fs(13),
      UiSize.md => context.fs(13.5),
      UiSize.lg => context.fs(14.5),
      UiSize.xl => context.fs(15.5),
    };
    final double hPad = switch (size) {
      UiSize.xs => context.sp(11),
      UiSize.sm => context.sp(13),
      UiSize.md => context.sp(15),
      UiSize.lg => context.sp(18),
      UiSize.xl => context.sp(22),
    };
    final double bellPad = switch (size) {
      UiSize.xs => context.sp(9),
      UiSize.sm => context.sp(11),
      UiSize.md => context.sp(12),
      UiSize.lg => context.sp(14),
      UiSize.xl => context.sp(16),
    };
    final double radiusVal = pillHeight / 2;
    final BorderRadius pillRadius = BorderRadius.circular(radiusVal);
    final String cleanTarget = handleLabel.trim().isEmpty
        ? 'trader'
        : handleLabel.trim();

    final Color accentColor = switch (intent) {
      UiIntent.warning => colors.warning,
      UiIntent.success => colors.bullish,
      UiIntent.danger => colors.bearish,
      UiIntent.primary => colors.primary,
      _ => colors.foreground,
    };
    final Color accentFg = switch (intent) {
      UiIntent.warning => colors.onPrimary,
      UiIntent.success => colors.onPrimary,
      UiIntent.danger => colors.onPrimary,
      UiIntent.primary => colors.onPrimary,
      _ => colors.background,
    };

    // -------------------------------------------------------------------------
    // NOT FOLLOWING -> single matching rounded Follow / Subscribe capsule
    // -------------------------------------------------------------------------
    if (!isFollowing) {
      final bool filled = !outlinedFollow;
      final Color bg = filled ? accentColor : colors.surface;
      final Color fg = filled ? accentFg : colors.foreground;
      final Color borderCol = filled
          ? accentColor
          : colors.border.withValues(alpha: 0.92);
      final String labelTooltip = '$followLabel $cleanTarget';

      final Widget followChild = loading
          ? SizedBox(
              width: iconSize,
              height: iconSize,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: fg,
              ),
            )
          : compactIcons
              ? Icon(
                  followIcon ?? Icons.person_add_alt_1_rounded,
                  size: iconSize,
                  color: fg,
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (followIcon != null) ...[
                      Icon(followIcon, size: iconSize - 1, color: fg),
                      SizedBox(width: context.sp(5)),
                    ],
                    Flexible(
                      child: Text(
                        followLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.uiText.caption.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w700,
                          fontSize: fontSize,
                        ),
                      ),
                    ),
                  ],
                );

      return Semantics(
        button: true,
        label: labelTooltip,
        child: Tooltip(
          message: labelTooltip,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: 44,
              minWidth: compactIcons ? 44 : 0,
            ),
            child: Center(
              widthFactor: expand ? null : 1,
              child: Material(
                color: bg,
                shape: RoundedRectangleBorder(
                  borderRadius: pillRadius,
                  side: BorderSide(
                    color: borderCol,
                    width: theme.borders.hairline,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: loading ? null : onFollowTap,
                  borderRadius: pillRadius,
                  hoverColor: filled
                      ? fg.withValues(alpha: 0.08)
                      : colors.surfaceHover,
                  splashColor: fg.withValues(alpha: 0.12),
                  child: Container(
                    height: pillHeight,
                    width: expand ? double.infinity : null,
                    constraints: BoxConstraints(
                      minWidth: compactIcons
                          ? pillHeight + context.sp(6)
                          : context.sz(outlinedFollow ? 72 : 82),
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: compactIcons ? bellPad : hPad,
                    ),
                    alignment: Alignment.center,
                    child: followChild,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // -------------------------------------------------------------------------
    // FOLLOWING -> ONE combined split capsule [ 🔔 | Following ]
    // -------------------------------------------------------------------------
    final pref = preference ?? const TraderNotifyPreference(traderId: '');
    final bool isSnoozed = pref.isSnoozed;
    final bool isAll = !isSnoozed && pref.level == TraderNotifyLevel.all;
    final bool isHighlights =
        !isSnoozed && pref.level == TraderNotifyLevel.highlights;
    final bool bellActive = isAll || isHighlights;
    final bool showBell = onNotifyTap != null;

    final IconData bellIcon = isSnoozed
        ? Icons.notifications_paused_outlined
        : isAll
            ? Icons.notifications_active_rounded
            : isHighlights
                ? Icons.notifications_rounded
                : Icons.notifications_none_rounded;

    final Color bellFg = isSnoozed
        ? colors.warning
        : bellActive
            ? colors.primary
            : colors.foregroundMuted;
    final Color bellBg = isSnoozed
        ? colors.warning.withValues(alpha: 0.12)
        : bellActive
            ? colors.primary.withValues(alpha: 0.12)
            : Colors.transparent;

    final String bellTooltip = isSnoozed
        ? 'Alerts snoozed for $cleanTarget — tap to customize'
        : isAll
            ? 'All alerts on for $cleanTarget — tap to customize'
            : isHighlights
                ? 'Highlight alerts on for $cleanTarget — tap to customize'
                : 'Customize alerts for $cleanTarget';

    final String followTooltip = '$followingLabel $cleanTarget — tap to unfollow';
    final Color outerBg = colors.surfaceMuted.withValues(alpha: 0.45);
    final Color borderCol = colors.border.withValues(alpha: 0.92);
    final Color dividerCol = colors.border.withValues(alpha: 0.92);
    final Color followFg = colors.foreground;

    final Widget rightContent = loading
        ? SizedBox(
            width: iconSize,
            height: iconSize,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: followFg,
            ),
          )
        : compactIcons
            ? Icon(
                followingIcon ?? Icons.how_to_reg_rounded,
                size: iconSize,
                color: followFg,
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!showBell) ...[
                    Icon(
                      followingIcon ?? Icons.check_rounded,
                      size: iconSize - 1,
                      color: followFg,
                    ),
                    SizedBox(width: context.sp(5)),
                  ],
                  Flexible(
                    child: Text(
                      followingLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.uiText.caption.copyWith(
                        color: followFg,
                        fontWeight: FontWeight.w700,
                        fontSize: fontSize,
                      ),
                    ),
                  ),
                ],
              );

    final Widget rightSegment = Semantics(
      button: true,
      label: followTooltip,
      child: Tooltip(
        message: followTooltip,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: loading ? null : onFollowTap,
            borderRadius: showBell
                ? BorderRadius.horizontal(right: Radius.circular(radiusVal))
                : pillRadius,
            hoverColor: colors.surfaceHover,
            splashColor: colors.primary.withValues(alpha: 0.12),
            child: Container(
              height: pillHeight,
              padding: EdgeInsets.symmetric(
                horizontal: compactIcons ? bellPad : hPad,
              ),
              alignment: Alignment.center,
              child: rightContent,
            ),
          ),
        ),
      ),
    );

    final Widget pill = Container(
      height: pillHeight,
      decoration: BoxDecoration(
        color: outerBg,
        borderRadius: pillRadius,
        border: Border.all(color: borderCol, width: theme.borders.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showBell) ...[
            Semantics(
              button: true,
              label: bellTooltip,
              child: Tooltip(
                message: bellTooltip,
                child: Material(
                  color: bellBg,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onNotifyTap!();
                    },
                    borderRadius: BorderRadius.horizontal(
                      left: Radius.circular(radiusVal),
                    ),
                    hoverColor: colors.surfaceHover,
                    splashColor: colors.primary.withValues(alpha: 0.14),
                    child: Container(
                      height: pillHeight,
                      constraints: BoxConstraints(
                        minWidth: pillHeight + context.sp(4),
                      ),
                      padding: EdgeInsets.symmetric(horizontal: bellPad),
                      alignment: Alignment.center,
                      child: Icon(bellIcon, size: iconSize, color: bellFg),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              width: theme.borders.hairline < 1.0 ? 1.0 : theme.borders.hairline,
              color: dividerCol,
            ),
          ],
          if (expand) Expanded(child: rightSegment) else rightSegment,
        ],
      ),
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Center(
        widthFactor: expand ? null : 1,
        child: pill,
      ),
    );
  }
}

/// Compact floating bottom sheet allowing a user to configure per-trader bell
/// notifications (`All posts` / `Highlights` / `Off`, Live rooms toggle, public
/// workspace notes/journal/strategy shares toggle, quick 7-day snooze, and
/// optional YouTube-style Unfollow action).
class AppTraderNotifySheet extends StatefulWidget {
  const AppTraderNotifySheet({
    super.key,
    required this.initial,
    required this.onSave,
    this.pushDisabledHint = false,
    this.onEnablePush,
    this.onUnfollow,
    this.unfollowLabel,
  });

  final TraderNotifyPreference initial;
  final Future<void> Function(TraderNotifyPreference updated) onSave;
  final bool pushDisabledHint;
  final Future<void> Function()? onEnablePush;
  final Future<void> Function()? onUnfollow;
  final String? unfollowLabel;

  static Future<TraderNotifyPreference?> show(
    BuildContext context, {
    required TraderNotifyPreference initial,
    required Future<void> Function(TraderNotifyPreference updated) onSave,
    bool pushDisabledHint = false,
    Future<void> Function()? onEnablePush,
    Future<void> Function()? onUnfollow,
    String? unfollowLabel,
  }) {
    return AppCompactBottomSheet.show<TraderNotifyPreference>(
      context,
      barrierLabel: 'Close trader alert settings',
      builder: (_) => AppTraderNotifySheet(
        initial: initial,
        onSave: onSave,
        pushDisabledHint: pushDisabledHint,
        onEnablePush: onEnablePush,
        onUnfollow: onUnfollow,
        unfollowLabel: unfollowLabel,
      ),
    );
  }

  @override
  State<AppTraderNotifySheet> createState() => _AppTraderNotifySheetState();
}

class _AppTraderNotifySheetState extends State<AppTraderNotifySheet> {
  late TraderNotifyPreference _pref;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pref = widget.initial;
  }

  Future<void> _save(TraderNotifyPreference next, {bool close = true}) async {
    if (_saving) return;
    setState(() {
      _pref = next;
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(next);
      if (!mounted) return;
      setState(() => _saving = false);
      if (close) {
        Navigator.of(context).pop(next);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not update trader alert settings. Try again.';
      });
    }
  }

  Future<void> _handleUnfollow() async {
    if (_saving || widget.onUnfollow == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onUnfollow!();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not update follow state. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    final handle = _pref.handle.isNotEmpty ? '@${_pref.handle}' : '';
    return AppCompactBottomSheet(
      tone: _pref.isActive
          ? AppCompactSheetTone.primary
          : AppCompactSheetTone.neutral,
      leading: UiAvatar(
        name: _pref.displayName.isNotEmpty ? _pref.displayName : 'Trader',
        imageUrl: _pref.avatarUrl,
        size: UiSize.sm,
      ),
      title: 'Alerts for ${_pref.displayName.isNotEmpty ? _pref.displayName : handle}',
      subtitle: handle.isNotEmpty ? handle : 'Customize follower notifications',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_pref.isSnoozed) ...[
            UiCallout(
              title: 'Alerts snoozed',
              message: 'Muted temporarily. Tap Save to resume or unmute below.',
              intent: UiIntent.warning,
            ),
            UiGap.v(spacing.sm),
          ],
          for (final option in TraderNotifyLevel.values) ...[
            _NotifyOptionTile(
              selected: _pref.level == option && !_pref.isSnoozed,
              title: option.label,
              subtitle: option.description,
              icon: switch (option) {
                TraderNotifyLevel.all => Icons.notifications_active_rounded,
                TraderNotifyLevel.highlights => Icons.auto_awesome_outlined,
                TraderNotifyLevel.off => Icons.notifications_off_outlined,
              },
              onTap: _saving
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      setState(
                        () => _pref = _pref.copyWith(
                          level: option,
                          clearMutedUntil: true,
                        ),
                      );
                    },
            ),
            UiGap.v(spacing.xs),
          ],
          UiGap.v(spacing.xs),
          const UiDivider(),
          UiGap.v(spacing.xs),
          _ToggleRow(
            title: 'Live rooms',
            subtitle: 'Notify when this trader goes live',
            value: _pref.notifyLive,
            onChanged: _saving
                ? null
                : (v) => setState(() => _pref = _pref.copyWith(notifyLive: v)),
          ),
          _ToggleRow(
            title: 'Shared notes & setups',
            subtitle: 'Public journal entries, notes & playbooks',
            value: _pref.notifyWorkspaceShares,
            onChanged: _saving
                ? null
                : (v) => setState(
                    () => _pref = _pref.copyWith(notifyWorkspaceShares: v),
                  ),
          ),
          if (widget.pushDisabledHint && widget.onEnablePush != null) ...[
            UiGap.v(spacing.xs),
            UiCallout(
              title: 'Device push is off',
              message:
                  'Turn on notifications on this device to get lock-screen alerts.',
              intent: UiIntent.info,
              action: UiButton(
                label: 'Enable',
                size: UiSize.xs,
                variant: UiVariant.soft,
                onPressed: () => widget.onEnablePush!(),
              ),
            ),
          ],
          if (_error != null) ...[
            UiGap.v(spacing.xs),
            Text(
              _error!,
              style: context.uiText.caption.copyWith(color: colors.bearish),
            ),
          ],
          UiGap.v(spacing.md),
          UiButton(
            label: 'Save alerts',
            variant: UiVariant.primary,
            expand: true,
            loading: _saving,
            onPressed: _saving ? null : () => _save(_pref),
          ),
          UiGap.v(spacing.xs),
          UiButton(
            label: _pref.isSnoozed ? 'Resume alerts now' : 'Snooze for 7 days',
            leadingIcon: _pref.isSnoozed
                ? Icons.notifications_active_outlined
                : Icons.snooze_rounded,
            variant: UiVariant.ghost,
            size: UiSize.sm,
            expand: true,
            onPressed: _saving
                ? null
                : () {
                    final next = _pref.isSnoozed
                        ? _pref.copyWith(clearMutedUntil: true)
                        : _pref.copyWith(
                            mutedUntil: DateTime.now()
                                .toUtc()
                                .add(const Duration(days: 7)),
                          );
                    _save(next);
                  },
          ),
          if (widget.onUnfollow != null) ...[
            UiGap.v(spacing.xs),
            const UiDivider(),
            UiGap.v(spacing.xs),
            UiButton(
              label: widget.unfollowLabel ??
                  (handle.isNotEmpty ? 'Unfollow $handle' : 'Unfollow trader'),
              leadingIcon: Icons.person_remove_outlined,
              variant: UiVariant.ghost,
              intent: UiIntent.danger,
              size: UiSize.sm,
              expand: true,
              onPressed: _saving ? null : _handleUnfollow,
            ),
          ],
        ],
      ),
    );
  }
}

class _NotifyOptionTile extends StatelessWidget {
  const _NotifyOptionTile({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: '$title. $subtitle',
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? colors.primary.withValues(alpha: 0.12)
                : colors.surfaceMuted.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? colors.primary : colors.border,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? colors.primary : colors.foregroundMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: context.uiText.bodyStrong.copyWith(
                        color: colors.foreground,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: context.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: selected ? colors.primary : colors.foregroundSubtle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: context.uiText.bodyStrong),
                Text(
                  subtitle,
                  style: context.uiText.caption.copyWith(
                    color: colors.foregroundMuted,
                  ),
                ),
              ],
            ),
          ),
          UiSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Compact bottom popup sheet for setting or deleting watchlist price alerts
/// for a ticker (`public.price_alerts`, Free = 3 active, Basic/Pro = 50).
class AppTickerAlertSheet extends StatefulWidget {
  const AppTickerAlertSheet({
    super.key,
    required this.symbol,
    required this.tier,
    this.currentPrice,
    this.onUpgradeTap,
  });

  final String symbol;
  final AppTier tier;
  final double? currentPrice;
  final VoidCallback? onUpgradeTap;

  static Future<void> show(
    BuildContext context, {
    required String symbol,
    required AppTier tier,
    double? currentPrice,
    VoidCallback? onUpgradeTap,
  }) {
    return AppCompactBottomSheet.show<void>(
      context,
      barrierLabel: 'Close price alert sheet',
      builder: (_) => AppTickerAlertSheet(
        symbol: symbol,
        tier: tier,
        currentPrice: currentPrice,
        onUpgradeTap: onUpgradeTap,
      ),
    );
  }

  @override
  State<AppTickerAlertSheet> createState() => _AppTickerAlertSheetState();
}

class _AppTickerAlertSheetState extends State<AppTickerAlertSheet> {
  late final TextEditingController _priceController;
  bool _repeat = false;
  PriceAlertDirection _direction = PriceAlertDirection.above;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _priceController = TextEditingController(
      text: widget.currentPrice != null && widget.currentPrice! > 0
          ? widget.currentPrice!.toStringAsFixed(2)
          : '',
    );
    WatchlistAlertsRepository.instance.fetchAll();
    WatchlistAlertsRepository.instance.addListener(_onRepoChange);
  }

  void _onRepoChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WatchlistAlertsRepository.instance.removeListener(_onRepoChange);
    _priceController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final parsed = double.tryParse(_priceController.text.trim());
    if (parsed == null || parsed <= 0 || !parsed.isFinite) {
      setState(() => _error = 'Enter a valid target price.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await WatchlistAlertsRepository.instance.createAlert(
        symbol: widget.symbol,
        direction: _direction,
        targetPrice: parsed,
        tier: widget.tier,
        repeat: _repeat,
      );
      if (!mounted) return;
      setState(() => _saving = false);
      UiToast.show(
        context,
        title: 'Price alert created',
        message:
            '${widget.symbol.toUpperCase()} ${_direction.wireValue} ${parsed.toStringAsFixed(2)}',
        intent: UiIntent.bullish,
      );
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = err.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = WatchlistAlertsRepository.instance;
    final colors = context.ui.colors;
    final spacing = context.ui.spacing;
    final activeCount = repo.activeAlerts.length;
    final cap = WatchlistAlertsRepository.quotaForTier(widget.tier);
    final atCap = activeCount >= cap;
    final existing = repo.alertsForSymbol(widget.symbol);
    final sym = widget.symbol.trim().toUpperCase();

    return AppCompactBottomSheet(
      tone: AppCompactSheetTone.info,
      leading: Icon(Icons.notifications_active_outlined, color: colors.info),
      title: 'Price alerts · $sym',
      subtitle: widget.currentPrice != null
          ? 'Last price: ${widget.currentPrice!.toStringAsFixed(2)}'
          : 'Notify when target price triggers',
      trailing: UiBadge(
        label: '$activeCount / $cap',
        size: UiSize.xs,
        intent: atCap ? UiIntent.warning : UiIntent.neutral,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: UiButton(
                  label: 'Rises above',
                  leadingIcon: Icons.trending_up_rounded,
                  size: UiSize.sm,
                  variant: _direction == PriceAlertDirection.above
                      ? UiVariant.primary
                      : UiVariant.outline,
                  intent: _direction == PriceAlertDirection.above
                      ? UiIntent.bullish
                      : null,
                  onPressed: () =>
                      setState(() => _direction = PriceAlertDirection.above),
                ),
              ),
              UiGap.h(spacing.xs),
              Expanded(
                child: UiButton(
                  label: 'Drops below',
                  leadingIcon: Icons.trending_down_rounded,
                  size: UiSize.sm,
                  variant: _direction == PriceAlertDirection.below
                      ? UiVariant.primary
                      : UiVariant.outline,
                  intent: _direction == PriceAlertDirection.below
                      ? UiIntent.bearish
                      : null,
                  onPressed: () =>
                      setState(() => _direction = PriceAlertDirection.below),
                ),
              ),
            ],
          ),
          UiGap.v(spacing.sm),
          UiInput(
            controller: _priceController,
            label: 'Target price',
            hintText: 'e.g. 2450.00',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            enabled: !_saving && !atCap,
          ),
          UiGap.v(spacing.xs),
          _ToggleRow(
            title: 'Repeat alert',
            subtitle: 'Keep re-arming after cooldown (4h)',
            value: _repeat,
            onChanged: _saving || atCap
                ? null
                : (v) => setState(() => _repeat = v),
          ),
          if (_error != null) ...[
            UiGap.v(spacing.xs),
            Text(
              _error!,
              style: context.uiText.caption.copyWith(color: colors.bearish),
            ),
          ],
          UiGap.v(spacing.md),
          if (atCap && widget.tier.index < AppTier.premium.index)
            UiButton(
              label: 'Upgrade for up to 50 alerts',
              variant: UiVariant.primary,
              expand: true,
              onPressed: () {
                Navigator.of(context).maybePop();
                widget.onUpgradeTap?.call();
              },
            )
          else
            UiButton(
              label: 'Create alert',
              variant: UiVariant.primary,
              expand: true,
              loading: _saving,
              onPressed: _saving || atCap ? null : _submit,
            ),
          if (existing.isNotEmpty) ...[
            UiGap.v(spacing.md),
            const UiDivider(),
            UiGap.v(spacing.xs),
            Text(
              'Active alerts for $sym',
              style: context.uiText.caption.copyWith(
                color: colors.foregroundMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            UiGap.v(spacing.xs),
            for (final alert in existing)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      alert.direction == PriceAlertDirection.above
                          ? Icons.north_east_rounded
                          : Icons.south_east_rounded,
                      size: 16,
                      color: alert.direction == PriceAlertDirection.above
                          ? colors.bullish
                          : colors.bearish,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${alert.direction.label} ${alert.targetPrice.toStringAsFixed(2)}'
                        '${alert.repeat ? ' · Repeat' : ''}',
                        style: context.uiText.body,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    UiIconButton(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Delete alert',
                      variant: UiVariant.ghost,
                      size: UiSize.xs,
                      onPressed: () => repo.deleteAlert(alert.id),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
