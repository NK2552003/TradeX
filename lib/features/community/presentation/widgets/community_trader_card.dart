import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Threads-grade trader follow card with clean handle/name stack, bio,
/// follower count, and crisp right-aligned Follow pill.
class CommunityTraderCard extends StatelessWidget {
  const CommunityTraderCard({
    super.key,
    required this.trader,
    this.knownAuthors = const <CommunityAuthor>[],
    this.onTap,
    this.onFollow,
    this.notifyPreference,
    this.onNotifyTap,
    this.showWinRate = false,
    this.borderless = false,
  });

  final CommunityAuthor trader;
  final List<CommunityAuthor> knownAuthors;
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
              knownAuthors: knownAuthors,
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
        knownAuthors: knownAuthors,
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
    this.knownAuthors = const <CommunityAuthor>[],
    this.rank,
    this.winRate,
    this.onTap,
    this.onFollow,
    this.notifyPreference,
    this.onNotifyTap,
    this.showBio = true,
    this.outlinedFollowButton = false,
    this.hideFollowButton = false,
    this.mutualBadgeText,
  });

  final CommunityAuthor trader;
  final List<CommunityAuthor> knownAuthors;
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

  /// When true, omits the trailing Follow/Bell split button (e.g. for own row).
  final bool hideFollowButton;

  /// Optional compact pill displayed next to the handle (e.g. "Mutual").
  final String? mutualBadgeText;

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
                            if (mutualBadgeText != null &&
                                mutualBadgeText!.trim().isNotEmpty) ...<Widget>[
                              SizedBox(width: context.sp(theme.spacing.xs)),
                              UiBadge(
                                label: mutualBadgeText!.trim(),
                                intent: UiIntent.primary,
                                variant: UiBadgeVariant.soft,
                                size: UiSize.xs,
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
                  if (!hideFollowButton && onFollow != null) ...<Widget>[
                    SizedBox(width: context.sp(theme.spacing.xs)),
                    AppFollowBellSplitButton(
                      isFollowing: trader.isFollowing,
                      handleLabel: trader.displayHandle,
                      outlinedFollow: outlinedFollowButton,
                      size: outlinedFollowButton ? UiSize.xs : UiSize.sm,
                      iconOnlyOnMobile: true,
                      preference:
                          notifyPreference ??
                          TraderNotifyPreference(
                            traderId: trader.id,
                            displayName: trader.displayName,
                            handle: trader.cleanHandle,
                            avatarUrl: trader.avatarUrl,
                          ),
                      onNotifyTap: onNotifyTap,
                      onFollowTap: onFollow,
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
              Text(
                followersLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundMuted,
                  fontSize: context.fs(12.5),
                ),
              ),
              if (trader.mutualFollowers.isNotEmpty) ...<Widget>[
                SizedBox(height: context.sp(theme.spacing.xxs)),
                CommunityMutualFollowersRow(
                  names: trader.mutualFollowers,
                  knownAuthors: knownAuthors,
                ),
              ],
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
        padding: EdgeInsets.symmetric(vertical: context.sp(theme.spacing.xxs)),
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

class CommunityMutualFollowersRow extends StatelessWidget {
  const CommunityMutualFollowersRow({
    super.key,
    required this.names,
    this.knownAuthors = const <CommunityAuthor>[],
    this.avatarSize = 24,
  });

  final List<String> names;
  final List<CommunityAuthor> knownAuthors;
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final List<String> people = <String>[];
    int additionalCount = 0;
    for (final String rawName in names) {
      final String name = rawName.trim();
      final RegExpMatch? moreMatch = RegExp(
        r'^(?:\+)?(\d+)\s+(?:others?|more)$',
        caseSensitive: false,
      ).firstMatch(name);
      if (moreMatch != null) {
        additionalCount += int.tryParse(moreMatch.group(1)!) ?? 0;
      } else if (name.isNotEmpty) {
        people.add(name);
      }
    }

    if (people.isEmpty) return const SizedBox.shrink();

    final List<String> visibleNames = people.take(2).toList(growable: false);
    additionalCount += people.length - visibleNames.length;
    final List<String> avatarNames = people.take(3).toList(growable: false);
    final double overlap = context.sp(theme.spacing.xs);
    final double totalAvatarWidth =
        context.sz(avatarSize) +
        (avatarNames.length - 1) * (context.sz(avatarSize) - overlap);

    CommunityAuthor? findAuthor(String name) {
      final String normalized = name.toLowerCase().replaceFirst(
        RegExp(r'^@'),
        '',
      );
      for (final CommunityAuthor author in knownAuthors) {
        if (author.displayName.toLowerCase() == normalized ||
            author.cleanHandle.toLowerCase() == normalized) {
          return author;
        }
      }
      return null;
    }

    final TextStyle baseStyle = context.uiText.caption.copyWith(
      color: theme.colors.foregroundMuted,
      fontSize: context.fs(12.5),
    );
    final TextStyle emphasizedStyle = baseStyle.copyWith(
      color: theme.colors.foreground,
      fontWeight: FontWeight.w700,
    );

    return Semantics(
      label: 'Followed by ${people.join(', ')}',
      child: Row(
        children: <Widget>[
          SizedBox(
            width: totalAvatarWidth,
            height: context.sz(avatarSize),
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                for (int index = 0; index < avatarNames.length; index++)
                  Positioned(
                    left: index * (context.sz(avatarSize) - overlap),
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colors.surface,
                          width: theme.borders.hairline * 2,
                        ),
                      ),
                      child: UiAvatar(
                        name:
                            findAuthor(avatarNames[index])?.displayName ??
                            avatarNames[index],
                        imageUrl: findAuthor(avatarNames[index])?.avatarUrl,
                        diameter: context.sz(avatarSize),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(width: context.sp(theme.spacing.xs)),
          Expanded(
            child: RichText(
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                style: baseStyle,
                children: <InlineSpan>[
                  const TextSpan(text: 'Followed by '),
                  for (int index = 0; index < visibleNames.length; index++) ...[
                    if (index > 0) const TextSpan(text: ', '),
                    TextSpan(text: visibleNames[index], style: emphasizedStyle),
                  ],
                  if (additionalCount > 0)
                    TextSpan(
                      text: ' +$additionalCount more',
                      style: emphasizedStyle,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
