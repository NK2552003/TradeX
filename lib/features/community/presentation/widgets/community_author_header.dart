import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_author_popover.dart';

/// Reusable author header atom for community posts, quotes, and comments.
///
/// Adapts responsively: renders an inline flow on desktop/wide views and a stacked
/// layout (author name over handle · time) on mobile compact screens.
class CommunityAuthorHeader extends StatelessWidget {
  const CommunityAuthorHeader({
    super.key,
    required this.author,
    required this.createdAt,
    this.topic,
    this.onTopicTap,
    this.showAvatar = true,
    this.avatarSize = UiSize.md,
    this.onAuthorTap,
    this.onShare,
    this.onBookmark,
    this.bookmarked = false,
    this.onMute,
    this.onReport,
    this.onExplainAi,
    this.onMoreTap,
    this.onEdit,
  });

  final CommunityAuthor author;
  final DateTime createdAt;
  final CommunityTopic? topic;
  final VoidCallback? onTopicTap;
  final bool showAvatar;
  final UiSize avatarSize;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final VoidCallback? onShare;
  final VoidCallback? onBookmark;
  final bool bookmarked;
  final VoidCallback? onMute;
  final VoidCallback? onReport;
  final VoidCallback? onExplainAi;
  final VoidCallback? onMoreTap;
  final VoidCallback? onEdit;

  String get _displayName => author.displayName.trim().isNotEmpty
      ? author.displayName
      : author.handle.trim().isNotEmpty
      ? author.handle
      : 'Trader';

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final Color verifiedColor = author.verifiedColor(theme);
    final String timeAgo = AppTokens.relativeTime(createdAt);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (showAvatar) ...<Widget>[
          GestureDetector(
            onLongPress: () {
              CommunityAuthorPopover.show(
                context,
                author: author,
                onViewProfile: onAuthorTap == null
                    ? null
                    : () => onAuthorTap!(author),
              );
            },
            child: UiAvatar(
              name: _displayName,
              imageUrl: author.avatarUrl,
              size: avatarSize,
              verified: author.verified,
              verifiedColor: verifiedColor,
              onTap: onAuthorTap == null ? null : () => onAuthorTap!(author),
            ),
          ),
          SizedBox(width: context.sp(theme.spacing.sm)),
        ],
        Expanded(
          child: isMobile
              ? _buildStackedMeta(context, theme, verifiedColor, timeAgo)
              : _buildInlineMeta(context, theme, verifiedColor, timeAgo),
        ),
        if (onEdit != null) ...[
          UiButton(
            label: 'Edit',
            icon: Icons.edit_outlined,
            size: UiSize.xs,
            variant: UiVariant.soft,
            intent: UiIntent.primary,
            onPressed: onEdit,
          ),
          SizedBox(width: context.sp(theme.spacing.xs)),
        ],
        if (onExplainAi != null)
          UiIconButton(
            icon: Icons.auto_awesome_outlined,
            size: context.uiRes.isMobile ? UiSize.md : UiSize.xs,
            tooltip: 'Explain post with AI',
            onPressed: onExplainAi,
          ),
        if (onMoreTap != null)
          UiIconButton(
            icon: Icons.more_horiz_rounded,
            size: context.uiRes.isMobile ? UiSize.md : UiSize.xs,
            tooltip: 'More options',
            onPressed: onMoreTap,
          )
        else
          _buildOverflowMenu(context),
      ],
    );
  }

  Widget _buildTopicBreadcrumb(BuildContext context, UiTheme theme) {
    final activeTopic = topic;
    if (activeTopic == null) return const SizedBox.shrink();
    final label = '${activeTopic.emoji} ${activeTopic.name}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(
          Icons.chevron_right_rounded,
          size: context.sz(14),
          color: theme.colors.foregroundSubtle,
        ),
        Semantics(
          button: true,
          label: 'Topic ${activeTopic.name}',
          child: InkWell(
            borderRadius: context.radius(theme.radii.sm),
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: onTopicTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.uiText.bodyStrong.copyWith(
                  color: theme.colors.primary,
                  fontWeight: FontWeight.w600,
                  fontSize: context.fs(13),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInlineMeta(
    BuildContext context,
    UiTheme theme,
    Color verifiedColor,
    String timeAgo,
  ) {
    final cleanHandle = author.cleanHandle;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 2,
      children: <Widget>[
        GestureDetector(
          onTap: onAuthorTap == null ? null : () => onAuthorTap!(author),
          child: Text(
            _displayName,
            style: context.uiText.bodyStrong.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colors.foreground,
            ),
          ),
        ),
        if (author.verified)
          Icon(
            Icons.verified_rounded,
            color: verifiedColor,
            size: context.sz(15),
          ),
        if (topic != null) _buildTopicBreadcrumb(context, theme),
        if (author.userRole != UserRole.customer)
          UiBadge(
            label: author.roleBadgeText,
            intent: author.userRole == UserRole.userAdmin
                ? UiIntent.danger
                : UiIntent.warning,
            variant: UiBadgeVariant.solid,
            size: UiSize.xs,
          ),
        if (author.winRate != null)
          UiBadge(
            label: '${author.winRate!.toStringAsFixed(0)}% Win',
            intent: author.winRate! >= 60 ? UiIntent.success : UiIntent.neutral,
            variant: UiBadgeVariant.soft,
            size: UiSize.xs,
          ),
        if (topic == null && cleanHandle.isNotEmpty)
          Text(
            author.displayHandle,
            style: context.uiText.caption.copyWith(
              color: theme.colors.foregroundMuted,
            ),
          ),
        Text(
          topic != null ? timeAgo : '· $timeAgo',
          style: context.uiText.caption.copyWith(
            color: theme.colors.foregroundMuted,
          ),
        ),
      ],
    );
  }

  Widget _buildStackedMeta(
    BuildContext context,
    UiTheme theme,
    Color verifiedColor,
    String timeAgo,
  ) {
    final cleanHandle = author.cleanHandle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          runSpacing: 2,
          children: <Widget>[
            GestureDetector(
              onTap: onAuthorTap == null ? null : () => onAuthorTap!(author),
              child: Text(
                _displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.uiText.bodyStrong.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colors.foreground,
                ),
              ),
            ),
            if (author.verified)
              Icon(
                Icons.verified_rounded,
                color: verifiedColor,
                size: context.sz(14),
              ),
            if (topic != null) _buildTopicBreadcrumb(context, theme),
            if (author.userRole != UserRole.customer)
              UiBadge(
                label: author.roleBadgeText,
                intent: author.userRole == UserRole.userAdmin
                    ? UiIntent.danger
                    : UiIntent.warning,
                variant: UiBadgeVariant.solid,
                size: UiSize.xs,
              ),
            if (author.winRate != null)
              UiBadge(
                label: '${author.winRate!.toStringAsFixed(0)}% Win',
                intent: author.winRate! >= 60
                    ? UiIntent.success
                    : UiIntent.neutral,
                variant: UiBadgeVariant.soft,
                size: UiSize.xs,
              ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          cleanHandle.isEmpty ? timeAgo : '${author.displayHandle} · $timeAgo',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.uiText.caption.copyWith(
            color: theme.colors.foregroundMuted,
            fontSize: context.fs(11),
          ),
        ),
      ],
    );
  }

  Widget _buildOverflowMenu(BuildContext context) {
    final cleanHandle = author.handle.replaceFirst(RegExp(r'^@'), '');
    return UiDropdownMenu(
      actions: <UiMenuItem>[
        if (onEdit != null)
          UiMenuItem(
            label: 'Edit post',
            icon: Icons.edit_outlined,
            onPressed: onEdit!,
          ),
        if (onShare != null)
          UiMenuItem(
            label: 'Copy link to post',
            icon: Icons.link_rounded,
            onPressed: onShare!,
          ),
        if (onBookmark != null)
          UiMenuItem(
            label: bookmarked ? 'Remove bookmark' : 'Bookmark post',
            icon: bookmarked
                ? Icons.bookmark_remove_rounded
                : Icons.bookmark_add_rounded,
            onPressed: onBookmark!,
          ),
        UiMenuItem(
          label: 'Mute @$cleanHandle',
          icon: Icons.volume_off_outlined,
          onPressed: onMute,
          enabled: onMute != null,
        ),
        UiMenuItem(
          label: 'Report post',
          icon: Icons.flag_outlined,
          onPressed: onReport,
          enabled: onReport != null,
        ),
      ],
      child: UiIconButton(
        icon: Icons.more_horiz_rounded,
        size: context.uiRes.isMobile ? UiSize.lg : UiSize.xs,
        tooltip: 'More options',
        onPressed: null,
      ),
    );
  }
}
