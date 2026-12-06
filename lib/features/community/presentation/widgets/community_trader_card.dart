import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Shared pill button matching the Threads-style Follow / Following affordance.
class _FollowSuggestionPillButton extends StatelessWidget {
  const _FollowSuggestionPillButton({
    required this.isFollowing,
    required this.handleLabel,
    required this.onPressed,
    this.outlinedStyle = false,
  });

  final bool isFollowing;
  final String handleLabel;
  final VoidCallback onPressed;
  final bool outlinedStyle;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final bool useInvertedFill = !isFollowing && !outlinedStyle;
    final Color bgColor = useInvertedFill
        ? colors.foreground
        : Colors.transparent;
    final Color fgColor = useInvertedFill
        ? colors.background
        : (isFollowing ? colors.foregroundMuted : colors.foreground);
    final Color borderColor = useInvertedFill
        ? colors.foreground
        : colors.border.withValues(alpha: isFollowing ? 0.72 : 0.95);

    return Semantics(
      button: true,
      label: isFollowing ? 'Following $handleLabel' : 'Follow $handleLabel',
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: context.radius(theme.radii.md),
          side: BorderSide(color: borderColor, width: theme.borders.hairline),
        ),
        child: InkWell(
          borderRadius: context.radius(theme.radii.md),
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: context.sz(outlinedStyle ? 74 : 84),
              minHeight: 38,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: context.sp(outlinedStyle ? 12 : 16),
                vertical: context.sp(6),
              ),
              child: Center(
                child: Text(
                  isFollowing ? 'Following' : 'Follow',
                  style: context.uiText.caption.copyWith(
                    color: fgColor,
                    fontWeight: FontWeight.w700,
                    fontSize: context.fs(13),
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

/// Threads-grade trader follow card with clean handle/name stack, bio,
/// follower count, and crisp right-aligned Follow pill.
class CommunityTraderCard extends StatelessWidget {
  const CommunityTraderCard({
    super.key,
    required this.trader,
    this.onTap,
    this.onFollow,
    this.notifyPreference,
    this.onNotifyTap,
    this.showWinRate = false,
    this.borderless = false,
  });

  final CommunityAuthor trader;
  final VoidCallback? onTap;
  final VoidCallback? onFollow;
  final TraderNotifyPreference? notifyPreference;
  final VoidCallback? onNotifyTap;
  final bool showWinRate;
  final bool borderless;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    if (borderless) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.md),
              vertical: context.sp(theme.spacing.sm + 2),
            ),
            child: CommunityTraderRow(
              trader: trader,
              winRate: showWinRate ? trader.winRate : null,
              onTap: null,
              onFollow: onFollow,
              notifyPreference: notifyPreference,
              onNotifyTap: onNotifyTap,
              outlinedFollowButton: false,
            ),
          ),
        ),
      );
    }
    return UiCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(
        horizontal: context.sp(theme.spacing.md),
        vertical: context.sp(theme.spacing.sm + 2),
      ),
      child: CommunityTraderRow(
        trader: trader,
        winRate: showWinRate ? trader.winRate : null,
        onTap: null,
        onFollow: onFollow,
        notifyPreference: notifyPreference,
        onNotifyTap: onNotifyTap,
        outlinedFollowButton: false,
      ),
    );
  }
}

/// Threads-style trader row used in Follow Suggestions lists, right sidebar
/// suggestions, topic hubs, and leaderboard rankings.
class CommunityTraderRow extends StatelessWidget {
  const CommunityTraderRow({
    super.key,
    required this.trader,
    this.rank,
    this.winRate,
    this.onTap,
    this.onFollow,
    this.notifyPreference,
    this.onNotifyTap,
    this.showBio = true,
    this.outlinedFollowButton = false,
  });

  final CommunityAuthor trader;
  final int? rank;
  final double? winRate;
  final VoidCallback? onTap;
  final VoidCallback? onFollow;
  final TraderNotifyPreference? notifyPreference;
  final VoidCallback? onNotifyTap;
  final bool showBio;

  /// When true, renders the compact outlined "Follow" pill (used in the right
  /// sidebar). When false, renders the high-contrast filled "Follow" pill.
  final bool outlinedFollowButton;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final verifiedColor = trader.verifiedColor(theme);
    final String primaryLabel = trader.cleanHandle.isNotEmpty
        ? trader.cleanHandle
        : (trader.displayName.trim().isNotEmpty
              ? trader.displayName.trim()
              : 'trader');
    final String secondaryLabel =
        trader.displayName.trim().isNotEmpty &&
            trader.displayName.trim().toLowerCase() !=
                primaryLabel.toLowerCase()
        ? trader.displayName.trim()
        : (trader.tradingStyle?.trim().isNotEmpty == true
              ? trader.tradingStyle!.trim()
              : trader.displayHandle);
    final String? bio = trader.bio?.trim().isNotEmpty == true
        ? trader.bio!.trim()
        : null;
    final String followersLabel =
        '${uiCompactNumber(trader.followers)} ${trader.followers == 1 ? 'follower' : 'followers'}';

    final Widget body = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (rank != null) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SizedBox(
              width: context.sz(30),
              child: Text(
                '#$rank',
                style: context.uiText.bodyStrong.copyWith(
                  color: _rankColor(theme, rank!),
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          SizedBox(width: context.sp(theme.spacing.xs)),
        ],

        // Left circular avatar
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: UiAvatar(
            name: trader.displayName,
            imageUrl: trader.avatarUrl,
            size: UiSize.md,
            verified: false,
          ),
        ),
        SizedBox(width: context.sp(theme.spacing.sm)),

        // Right column: handle + verified + follow pill, subtitle, bio, followers
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                primaryLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.uiText.bodyStrong.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.foreground,
                                  fontSize: context.fs(14),
                                ),
                              ),
                            ),
                            if (trader.verified) ...<Widget>[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.verified_rounded,
                                color: verifiedColor,
                                size: context.sz(15),
                              ),
                            ],
                          ],
                        ),
                        if (secondaryLabel.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 1),
                          Text(
                            secondaryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.uiText.caption.copyWith(
                              color: colors.foregroundMuted,
                              fontSize: context.fs(13),
                            ),
                          ),
                        ],
                        if (!outlinedFollowButton &&
                            trader.userRole != UserRole.customer) ...<Widget>[
                          const SizedBox(height: 4),
                          UiBadge(
                            label: trader.roleBadgeText,
                            intent: trader.userRole == UserRole.userAdmin
                                ? UiIntent.danger
                                : UiIntent.warning,
                            variant: UiBadgeVariant.solid,
                            size: UiSize.xs,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (winRate != null) ...<Widget>[
                    SizedBox(width: context.sp(theme.spacing.xs)),
                    UiBadge(
                      label: '${winRate!.toStringAsFixed(1)}% Win',
                      intent: (rank != null && rank! <= 3)
                          ? UiIntent.success
                          : UiIntent.primary,
                      variant: UiBadgeVariant.soft,
                      size: UiSize.xs,
                    ),
                  ],
                  if (onFollow != null) ...<Widget>[
                    SizedBox(width: context.sp(theme.spacing.xs)),
                    if (trader.isFollowing && onNotifyTap != null)
                      AppTraderNotifyBellButton(
                        preference: notifyPreference ??
                            TraderNotifyPreference(
                              traderId: trader.id,
                              displayName: trader.displayName,
                              handle: trader.cleanHandle,
                              avatarUrl: trader.avatarUrl,
                            ),
                        size: UiSize.xs,
                        onPressed: onNotifyTap,
                      ),
                    _FollowSuggestionPillButton(
                      isFollowing: trader.isFollowing,
                      handleLabel: trader.displayHandle,
                      outlinedStyle: outlinedFollowButton,
                      onPressed: onFollow!,
                    ),
                  ],
                ],
              ),

              if (showBio && bio != null) ...<Widget>[
                SizedBox(height: context.sp(theme.spacing.xs)),
                Text(
                  bio,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.uiText.body.copyWith(
                    color: colors.foreground.withValues(alpha: 0.92),
                    fontSize: context.fs(13),
                    height: 1.38,
                  ),
                ),
              ],

              SizedBox(height: context.sp(theme.spacing.xs)),
              Row(
                children: <Widget>[
                  if (trader.mutualFollowers.isNotEmpty) ...<Widget>[
                    Container(
                      width: context.sz(16),
                      height: context.sz(16),
                      decoration: BoxDecoration(
                        color: colors.surfaceMuted,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.border.withValues(alpha: 0.7),
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: Icon(
                        Icons.people_alt_rounded,
                        size: context.sz(10),
                        color: colors.foregroundMuted,
                      ),
                    ),
                    SizedBox(width: context.sp(theme.spacing.xxs) + 2),
                  ],
                  Expanded(
                    child: Text(
                      trader.mutualFollowers.isNotEmpty
                          ? '$followersLabel · followed by ${trader.mutualFollowers.first}'
                          : followersLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.uiText.caption.copyWith(
                        color: colors.foregroundMuted,
                        fontSize: context.fs(12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );

    if (onTap == null) return body;
    return InkWell(
      onTap: onTap,
      hoverColor: Colors.transparent,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      borderRadius: context.radius(theme.radii.md),
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: context.sp(theme.spacing.xxs),
        ),
        child: body,
      ),
    );
  }

  static Color _rankColor(UiTheme theme, int rank) {
    return rank == 1
        ? const Color(0xFFFFD700)
        : (rank == 2
              ? const Color(0xFFC0C0C0)
              : (rank == 3
                    ? const Color(0xFFCD7F32)
                    : theme.colors.foregroundMuted));
  }
}
